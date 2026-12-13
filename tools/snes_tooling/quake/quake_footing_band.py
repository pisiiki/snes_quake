"""Build the E1M1 half-drop support lookup from BSP geometry and mover sweeps."""

from collections import defaultdict
from concurrent.futures import ProcessPoolExecutor
from functools import cache
from hashlib import sha256
from itertools import product
from pathlib import Path
from struct import pack_into
from sys import platform, version_info
from tempfile import TemporaryDirectory

from snes_tooling.quake.quake_capture_cache import CaptureCache, code_identity
from snes_tooling.quake.quake_playable_footing import CELL, _load_footing_proof, _roster_cells, _support_trace_budget
from snes_tooling.quake.quake_playable_relocation import integer_definitions
from snes_tooling.shared.host_resources import physical_core_count
from snes_tooling.workspace import Workspace, primary_checkout


SEGMENT = "BSP_CPU_FOOTING_BAND"
ROM_START, ROM_END = 0x310000, 0x31FEAA
CODE_BYTES = 256
PAYLOAD = "PlayableFootingBand.bin"
INCLUDE = "PlayableFootingBand.i"
INPUTS = (
    "QuakeBSPShotHull.bin", "QuakeBSPShotHull.json", "QuakeBSPBrushAssets.i",
    "QuakeBSPQuakeCGameplay.json", "QuakeBSPQuakeCEdicts.bin", "QuakeBSPQuakeCGruntFields.bin",
)
MIDPOINT = 18 * 8
XY_WIDTH, Z_HEIGHT = 64, 32


def _initialize(data):
    global _NODES, _PLANES, _STACK_LIMIT
    _NODES, _PLANES, _STACK_LIMIT = _load_footing_proof(data)


def _ceil(a, b):
    return -(-a // b)


def _solid_column(x, y, cells):
    """Return a four-bit mask per coarse Z cell over the complete XY subcell."""
    zbase = cells[0] * CELL - MIDPOINT - 1
    height = (cells[-1] + 1) * CELL - zbase
    domain = 0
    for cell in cells:
        width = CELL + MIDPOINT + 1
        domain |= ((1 << width) - 1) << (cell * CELL - MIDPOINT - 1 - zbase)

    def prefix(stop):
        return (1 << max(0, min(height, stop - zbase))) - 1

    @cache
    def sides(reference):
        (a, b, c), dist_low, dist_high = _PLANES[reference]
        last_x, last_y = x + XY_WIDTH - 1, y + XY_WIDTH - 1
        low = min(a * x, a * last_x) + min(b * y, b * last_y)
        high = max(a * x, a * last_x) + max(b * y, b * last_y)
        if c == 0:
            return domain if low >= dist_high else 0, domain if high < dist_low else 0
        if c > 0:
            return domain & ~prefix(_ceil(dist_high - low, c)), domain & prefix(_ceil(dist_low - high, c))
        return domain & prefix((low - dist_high) // -c + 1), domain & ~prefix((high - dist_low) // -c + 1)

    @cache
    def visit(node, mask):
        if not mask or node == 0xFFFF:
            return 0
        if node >= 0x8000:
            return mask
        reference, front, back = _NODES[node // 6]
        only_front, only_back = sides(reference)
        front_solid = visit(front, mask & ~only_back)
        back_solid = visit(back, mask & ~only_front)
        # Where either side is attainable, both subtrees must guarantee solid.
        return (front_solid & (only_front | back_solid)) | (back_solid & only_back)

    solid = visit(0, domain)
    result = {}
    required = (1 << (Z_HEIGHT + 1)) - 1
    for cell in cells:
        bits = 0
        for index in range(CELL // Z_HEIGHT):
            start = cell * CELL + Z_HEIGHT * index
            # Reuse the stock proof's one-coordinate Q12 rounding padding.
            if any((solid >> (start - depth - 1 - zbase)) & required == required
                   for depth in range(MIDPOINT, -1, -MIDPOINT // 4)):
                bits |= 1 << index
        if bits:
            result[cell] = bits
    return result


def _bounded_subcell(x, y, feet, height):
    """Split an inconclusive height range without changing the runtime bit grid."""
    if _support_trace_budget(_NODES, _PLANES, x, y, feet, height, _STACK_LIMIT, xy_size=XY_WIDTH) is not None:
        return True
    if height == 1:
        return False
    lower = height // 2
    return (_bounded_subcell(x, y, feet, lower)
            and _bounded_subcell(x, y, feet + lower, height - lower))


def _prove_column(row):
    x, y, heights = row
    px, py = x * CELL, y * CELL
    masks = defaultdict(int)
    for sx, sy in product(range(2), repeat=2):
        column = _solid_column(px + sx * XY_WIDTH, py + sy * XY_WIDTH, heights)
        for z, bits in column.items():
            for index in range(CELL // Z_HEIGHT):
                if bits & (1 << index):
                    masks[z] |= 1 << (4 * index + 2 * sy + sx)
    # The unrounded geometry proof also needs the native signed-distance,
    # traversal-stack and visit bounds for the stock segment's full endpoints.
    proved = []
    for z, mask in masks.items():
        feet = z * CELL
        if _support_trace_budget(_NODES, _PLANES, px, py, feet, CELL, _STACK_LIMIT) is not None:
            proved.append((x, y, z, mask))
            continue
        # A coarse cell may intersect many unrelated BSP branches. In that
        # case admit only the solid subcells that meet their own native bound.
        certified = 0
        for sz, sy, sx in product(range(CELL // Z_HEIGHT), range(2), range(2)):
            bit = 1 << (4 * sz + 2 * sy + sx)
            if mask & bit and _bounded_subcell(px + sx * XY_WIDTH, py + sy * XY_WIDTH,
                                               feet + sz * Z_HEIGHT, Z_HEIGHT):
                certified |= bit
        if certified:
            proved.append((x, y, z, certified))
    return proved


def _authored_columns(data):
    fields = integer_definitions((data / "QuakeBSPBrushAssets.i").read_text(encoding="ascii"))
    columns = defaultdict(set)
    # Sixteen Quake units per coarse cell. Neighborhoods cover monster
    # movement around authored origins independent of the inputs played.
    for x, y, z, _ in _roster_cells(data, fields):
        heights = range(z - 2, z + 3)
        for dx, dy in product(range(-12, 13), repeat=2):
            columns[x + dx, y + dy].update(heights)
    return [(x, y, tuple(sorted(z))) for (x, y), z in sorted(columns.items())]


def _encode(cells):
    x0, y0, z0 = (min(point[axis] for point in cells) for axis in range(3))
    nx, ny, nz = (max(point[axis] for point in cells) - origin + 1
                  for axis, origin in enumerate((x0, y0, z0)))
    if max(nx, ny, nz) > 256:
        raise ValueError("footing band coordinates exceed byte offsets")

    entries = defaultdict(list)
    for (x, y, z), mask in sorted(cells.items()):
        runs = entries[z, y]
        x -= x0
        if runs and runs[-1][1] + 1 == x and runs[-1][2] == mask:
            first, _, _ = runs[-1]
            runs[-1] = first, x, mask
        else:
            runs.append((x, x, mask))

    # Identical rows and Z slices share offsets. Offsets are relative to the
    # first byte of the lookup data, with zero denoting an empty row or slice.
    rows, planes = {(): 0}, {(): 0}
    slices = []
    for z in range(z0, z0 + nz):
        keys = tuple(tuple(entries[z, y]) for y in range(y0, y0 + ny))
        plane = tuple(rows.setdefault(key, len(rows)) for key in keys)
        slices.append(planes.setdefault(plane if any(plane) else (), len(planes)))

    directory_bytes = 2 * nz
    plane_bytes = 2 * ny
    at = directory_bytes + plane_bytes * (len(planes) - 1)
    total_bytes = at + sum(1 + 4 * len(row) for row in rows if row)
    if total_bytes + CODE_BYTES > ROM_END - ROM_START:
        raise ValueError("footing band exceeds its bank-local ROM reservation")
    payload = bytearray(total_bytes)
    offsets = {0: 0}
    for row, index in rows.items():
        if not row:
            continue
        offsets[index] = at
        payload[at] = len(row)
        at += 1
        for first, last, mask in row:
            pack_into("<BBH", payload, at, first, last, mask)
            at += 4
    for plane, index in planes.items():
        if index:
            at = directory_bytes + (index - 1) * plane_bytes
            pack_into(f"<{ny}H", payload, at, *(offsets[row] for row in plane))
    for index, plane in enumerate(slices):
        pack_into("<H", payload, 2 * index, directory_bytes + (plane - 1) * plane_bytes if plane else 0)

    fields = dict(MIN_X=x0, MIN_Y=y0, MIN_Z=z0, Y_CELLS=ny, Z_CELLS=nz,
                  CODE_BYTES=CODE_BYTES, DATA_BYTES=len(payload))
    include = "".join(f"FOOTING_BAND_{name} = {value}\n" for name, value in fields.items())
    return payload, include.encode("ascii")


def _produce(data, folder):
    columns = _authored_columns(data)
    workers = min(physical_core_count(), len(columns))
    if platform == "win32":
        workers = min(workers, 61)
    with ProcessPoolExecutor(max_workers=workers, initializer=_initialize, initargs=(data,)) as pool:
        cells = {(x, y, z): mask for row in pool.map(_prove_column, columns, chunksize=32) for x, y, z, mask in row}
    if not cells:
        raise ValueError("no E1M1 footing band cells admitted")
    payload, include = _encode(cells)
    (folder / PAYLOAD).write_bytes(payload)
    (folder / INCLUDE).write_bytes(include)


def build_footing_band(data):
    """Reuse the geometry proof only when all source bytes still match."""
    root = primary_checkout(Workspace.discover().root)
    inputs = {name: (data / name).read_bytes() for name in INPUTS}
    source = Path(__file__).resolve()
    identity = dict(schema="quake-e1m1-footing-band-v1", python=list(version_info[:3]),
                    inputs={name: sha256(payload).hexdigest() for name, payload in inputs.items()},
                    generator=code_identity([source], source.parents[2]))

    def produce(folder):
        with TemporaryDirectory(prefix="quake-footing-band-") as temporary:
            snapshot = Path(temporary)
            for name, payload in inputs.items():
                (snapshot / name).write_bytes(payload)
            _produce(snapshot, folder)

    folder = CaptureCache(root / "tmp/cache/quake-playable-footing-band").get_or_create(identity, produce)["directory"]
    return (folder / PAYLOAD).read_bytes(), (folder / INCLUDE).read_bytes()
