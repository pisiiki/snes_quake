"""Prove clear Q4 point cells from the exact authored walking hull."""

from collections import defaultdict
from concurrent.futures import ProcessPoolExecutor
from functools import cache
from hashlib import sha256
from itertools import product
import json
from pathlib import Path
from struct import iter_unpack, pack_into
from sys import platform, version_info
from tempfile import TemporaryDirectory

from snes_tooling.quake.quake_capture_cache import CaptureCache, code_identity
from snes_tooling.quake.quake_footing_band import _ceil
from snes_tooling.quake.quake_playable_footing import _plane_bounds
from snes_tooling.quake.quake_playable_relocation import integer_definitions
from snes_tooling.quake.quake_playable_walk_hull import (
    derive_inline_walk_hull, inline_e1m1_moving_ranks, order_e1m1_walk_axes,
)
from snes_tooling.shared.host_resources import physical_core_count
from snes_tooling.workspace import Workspace, primary_checkout


XY, Z = 128, 32
CODE_BYTES = 256
SLOTS = (
    ("BSP_CPU_WALK_EMPTY_INDEX", "PlayableWalkEmptyDirectory.bin", 0x300000, 0x8B30),
    ("BSP_CPU_WALK_EMPTY_0", "PlayableWalkEmptyRows0.bin", 0x340000, 0xD840),
    ("BSP_CPU_WALK_EMPTY_1", "PlayableWalkEmptyRows1.bin", 0x330000, 0xAA10),
    ("BSP_CPU_WALK_EMPTY_2", "PlayableWalkEmptyRows2.bin", 0x320000, 0xA970),
)
INCLUDE = "PlayableWalkEmpty.i"
INPUTS = (
    "QuakeBSPWalkHull.bin", "QuakeBSPWalkHull.json", "QuakeBSPBrushAssets.i", "QuakeBSPQuakeCGameplay.json",
    "PlayableWalkHull.bin",
)


def _load_hull(data):
    payload = (data / "QuakeBSPWalkHull.bin").read_bytes()
    meta = json.loads((data / "QuakeBSPWalkHull.json").read_bytes())
    if meta["schema"] != "quake-e1m1-walk-hull-v1" or meta["positionFractionBits"] != 4:
        raise ValueError("empty point certificates require the stock E1M1 Q4 hull")
    gameplay = json.loads((data / "QuakeBSPQuakeCGameplay.json").read_bytes())
    secrets = gameplay["stockExitMachinery"]["secretDoors"]
    packed, constants = derive_inline_walk_hull(payload, meta, secret_doors=secrets)
    packed, constants = order_e1m1_walk_axes(packed, constants, meta)
    rebuilt, _ = inline_e1m1_moving_ranks(packed, constants, fraction_bits=4)
    if rebuilt != (data / "PlayableWalkHull.bin").read_bytes():
        raise ValueError("empty point proof does not bind the exact linked hull input")
    nodes = tuple(iter_unpack("<3H", payload[:meta["nodes"] * 6]))
    fields = integer_definitions((data / "QuakeBSPBrushAssets.i").read_text(encoding="ascii"))
    roots = meta["roots"][0], meta["exploboxRoot"]
    return nodes, _plane_bounds(payload, nodes, meta, fields, gameplay), roots


def _initialize(nodes, planes, roots, heights):
    global _NODES, _PLANES, _ROOTS, _BASE, _HEIGHTS, _DOMAIN
    _NODES, _PLANES, _ROOTS = nodes, planes, roots
    _BASE = min(heights)
    _HEIGHTS = max(heights) - _BASE + 1
    _DOMAIN = sum(1 << (z - _BASE) for z in heights)


def _column(cell):
    x, y = (coordinate * XY for coordinate in cell)

    def prefix(stop):
        return (1 << max(0, min(_HEIGHTS, stop - _BASE))) - 1

    @cache
    def sides(reference):
        (a, b, c), dist_low, dist_high = _PLANES[reference]
        lower = min(x * a, (x + XY - 1) * a) + min(y * b, (y + XY - 1) * b)
        upper = max(x * a, (x + XY - 1) * a) + max(y * b, (y + XY - 1) * b)
        ends = c * _BASE * Z, c * ((_BASE + _HEIGHTS) * Z - 1)
        lo, hi = lower + min(ends), upper + max(ends)
        if min(lo, lo - dist_high) < -(1 << 31) or max(hi, hi - dist_low) >= 1 << 31:
            return 0, 0  # A wrapping plane must admit either branch.
        if not c:
            return _DOMAIN if lower >= dist_high else 0, _DOMAIN if upper < dist_low else 0
        if c > 0:
            return (_DOMAIN & ~prefix(_ceil(dist_high - lower, c * Z)),
                    _DOMAIN & prefix(_ceil(dist_low - upper - c * (Z - 1), c * Z)))
        return (_DOMAIN & prefix((lower - dist_high + c * (Z - 1)) // (-c * Z) + 1),
                _DOMAIN & ~prefix((upper - dist_low) // (-c * Z) + 1))

    @cache
    def visit(node, mask):
        if not mask or node == 0xFFFE:
            return 0
        if node == 0xFFFF:
            return mask
        if node >= 0x8000 or node % 6:
            raise ValueError("invalid point leaf or child in the raw Q4 hull")
        reference, front, back = _NODES[node // 6]
        only_front, only_back = sides(reference)
        front_empty = visit(front, mask & ~only_back)
        back_empty = visit(back, mask & ~only_front)
        # If both sides are possible, both descendants must prove clear.
        return (front_empty & (only_front | back_empty)) | (back_empty & only_back)

    result = _DOMAIN
    for root in _ROOTS:
        result = visit(root, result)
    return cell, result


def _axial_coordinates(planes, axis):
    return {low for coefficients, low, high in planes.values()
            if coefficients[axis] == 1 and coefficients.count(0) == 2 and low == high}


def _row_runs(points):
    runs = []
    for x in points:
        if runs and runs[-1][1] + 1 == x:
            runs[-1] = runs[-1][0], x
        else:
            runs.append((x, x))
    return tuple(runs)


def _planes(cells, base):
    rows = defaultdict(list)
    for (x, y), mask in sorted(cells.items()):
        while mask:
            bit = mask & -mask
            mask ^= bit
            rows[bit.bit_length() - 1 + base, y].append(x)
    minimum = min(x for x, _ in cells), min(y for _, y in cells), min(z for z, _ in rows)
    maximum = max(x for x, _ in cells), max(y for _, y in cells), max(z for z, _ in rows)
    counts = tuple(hi - lo + 1 for lo, hi in zip(minimum, maximum, strict=True))
    if any(count * width > 0xFFFF for count, width in zip(counts, (XY, XY, Z), strict=True)):
        raise ValueError("clear point extent exceeds its unsigned native coordinate guard")
    planes = defaultdict(dict)
    for (z, y), points in rows.items():
        planes[z][y - minimum[1]] = _row_runs(x - minimum[0] for x in points)
    return planes, minimum, counts


def _encode(planes, heights):
    row_codes = {(): 0}
    entries = {}
    plane_codes = {}
    for z in heights:
        plane = planes[z]
        start, end = min(plane), max(plane) + 1
        rows = tuple(plane.get(y, ()) for y in range(start, end))
        shape = start, rows
        entries[z] = shape
        if shape in plane_codes:
            continue
        local = {(): 0}
        for row in rows:
            local.setdefault(row, len(local))
            row_codes.setdefault(row, len(row_codes))
        if len(local) > 256:
            raise ValueError("clear point plane exceeds its byte row indices")
        plane_codes[shape] = bytes(local[row] for row in rows), tuple(local)
    plane_bytes = sum(4 + len(ids) + 2 * len(rows) for ids, rows in plane_codes.values())
    size = plane_bytes + sum(2 + 4 * len(row) for row in row_codes if row)
    if size > 0xFFFF:
        return None, size
    result = bytearray(size)
    row_at = {(): 0}
    at = plane_bytes
    for row in row_codes:
        if not row:
            continue
        row_at[row] = at
        pack_into("<H", result, at, len(row))
        at += 2
        for first, last in row:
            pack_into("<HH", result, at, first, last)
            at += 4
    at = 0
    offsets = {}
    for shape, (ids, rows) in plane_codes.items():
        offsets[shape] = at
        pack_into("<HH", result, at, shape[0], len(ids))
        at += 4
        result[at:at + len(ids)] = ids
        at += len(ids)
        for row in rows:
            pack_into("<H", result, at, row_at[row])
            at += 2
    return (bytes(result), {z: offsets[shape] for z, shape in entries.items()}), size


def _partitions(planes, heights):
    budgets = tuple(budget for _, _, _, budget in SLOTS[1:])
    total = _encode(planes, heights)[1]
    start = 0
    for index, budget in enumerate(budgets):
        if index == len(budgets) - 1:
            end = len(heights)
        else:
            # Balance geometry bytes between bank sizes, independently of use.
            target = min(budget, total * budget // sum(budgets))
            lo, hi = start + 1, len(heights) - (len(budgets) - index - 1)
            while lo < hi:
                middle = (lo + hi + 1) // 2
                if _encode(planes, heights[start:middle])[1] <= target:
                    lo = middle
                else:
                    hi = middle - 1
            end = lo
        packed, size = _encode(planes, heights[start:end])
        if packed is None or size > budget:
            raise ValueError("clear point shard exceeds its bank-local ROM budget")
        yield packed
        start = end


def _produce(data, folder):
    nodes, planes, roots = _load_hull(data)
    x_planes, y_planes, z_planes = (_axial_coordinates(planes, axis) for axis in range(3))
    # Prove each axial height slab and its neighbors to cover ordinary skin
    # corrections near authored floor, ceiling and mover boundaries.
    heights = sorted({height // Z + neighbor for height in z_planes for neighbor in (-1, 0, 1)})
    xs, ys = (range(min(axes) // XY - 1, max(axes) // XY + 2) for axes in (x_planes, y_planes))
    workers = min(physical_core_count(), len(xs) * len(ys))
    if platform == "win32":
        workers = min(61, workers)
    with ProcessPoolExecutor(max_workers=workers, initializer=_initialize,
                             initargs=(nodes, planes, roots, heights)) as pool:
        cells = {cell: mask for cell, mask in pool.map(_column, product(xs, ys), chunksize=64) if mask}
    if not cells:
        raise ValueError("empty Q4 point geometry contains no certified cells")
    planes, minimum, counts = _planes(cells, min(heights))
    directory = bytearray(4 * counts[2])
    for slot, (payload, offsets) in zip(SLOTS[1:], _partitions(planes, sorted(planes)), strict=True):
        _, filename, offset, _ = slot
        (folder / filename).write_bytes(payload)
        for z, at in offsets.items():
            pack_into("<HBB", directory, (z - minimum[2]) * 4, at, 0xC0 + (offset >> 16), 0)
    if len(directory) + CODE_BYTES > SLOTS[0][3]:
        raise ValueError("clear point directory exceeds its bank-local ROM budget")
    (folder / SLOTS[0][1]).write_bytes(directory)
    lines = [f"WALK_EMPTY_CODE_BYTES = {CODE_BYTES}", f"WALK_EMPTY_DIRECTORY_BYTES = {len(directory)}"]
    for axis, origin, count in zip("XYZ", minimum, counts, strict=True):
        lines.extend((f"WALK_EMPTY_MIN_{axis} = {origin}", f"WALK_EMPTY_{axis}_CELLS = {count}"))
    (folder / INCLUDE).write_text("\n".join(lines) + "\n", encoding="ascii", newline="\n")


def build_walk_empty_atlas(data):
    """Reuse only an atlas whose geometry and proof implementation still bind."""
    workspace = primary_checkout(Workspace.discover().root)
    objects = {name: (data / name).read_bytes() for name in INPUTS}
    source = Path(__file__).resolve()
    identity = dict(schema="quake-e1m1-walk-empty-v1", python=list(version_info[:3]),
                    inputs={name: sha256(payload).hexdigest() for name, payload in objects.items()},
                    generator=code_identity([source], source.parents[2]))

    def produce(folder):
        with TemporaryDirectory(prefix="walk-empty-proof-") as temporary:
            snapshot = Path(temporary)
            for name, payload in objects.items():
                (snapshot / name).write_bytes(payload)
            _produce(snapshot, folder)

    folder = CaptureCache(workspace / "tmp/cache/quake-playable-walk-empty").get_or_create(identity, produce)["directory"]
    return (folder / INCLUDE).read_bytes(), tuple((folder / slot[1]).read_bytes() for slot in SLOTS)
