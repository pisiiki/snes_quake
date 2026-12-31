"""Certify START clearance and footing for live point traces before linking."""

from functools import cache
from hashlib import sha256
import json
from pathlib import Path
from struct import iter_unpack, pack, unpack_from
from sys import version_info

from snes_tooling.quake.quake_capture_cache import CaptureCache, code_identity
from snes_tooling.quake.quake_playable_footing import (
    AXES, EDGE_DEPTH, _coverage_rectangles, _depth_slab, _vertical_trace_budget,
)
from snes_tooling.quake.quake_point_tail_certificate import EMPTY, VISIT_LIMIT, side_bounds
from snes_tooling.workspace import Workspace, primary_checkout


def _static_hull(raw, meta):
    end = meta["nodes"] * 6
    third = end + meta["planes"] * 8
    if (meta["schema"] != "quake-basic-shot-hull-v1" or meta["moverPolicy"] != "authored-static"
            or meta["positionFractionBits"] != 3 or meta["threeAxisPlanes"] != 0
            or meta["thirdCoefficientOffset"] != third or meta["roots"][0] != 0
            or len(raw) != third + 2 * meta["planes"] or any(raw[third:])
            or sha256(raw).hexdigest() != meta["sha256"]):
        raise ValueError("expected a checked static Q3 point hull")
    nodes = tuple(iter_unpack("<3H", raw[:end]))
    planes = {}
    for reference, front, back in nodes:
        if any(child < 0x8000 and (child >= end or child % 6) for child in (front, back)):
            raise ValueError("invalid static point hull child")
        tag, offset = reference >> 13, reference & 0x1ff8
        if tag > 5 or reference & 7 or end + offset >= third:
            raise ValueError("unsupported static point hull plane")
        a, b, distance = unpack_from("<hhi", raw, end + offset)
        normal = [0, 0, 0]
        for axis, value in zip(AXES[tag], (a, b) if tag < 3 else (1,), strict=True):
            normal[axis] = value
        planes[reference] = (normal, distance, distance)
    return nodes, planes


def _box_cost(nodes, planes, low, high):
    """Charge both subtrees for a possible split, including repeated visits."""
    @cache
    def visit(node):
        if node == EMPTY:
            return 1, 0
        if node >= 0x8000:
            return VISIT_LIMIT, 0
        ref, front, back = nodes[node // 6]
        front_only, back_only = side_bounds(planes[ref], low, high)
        if front_only or back_only:
            cost, depth = visit(front if front_only else back)
            return 1 + cost, depth
        left, a = visit(front)
        right, b = visit(back)
        return 1 + left + right, 1 + max(a, b)

    return visit(0)


# Inclusive map-unit boxes checked against the complete linked hull. The ROM
# scans backwards, testing the narrow launch channels before the wider areas.
CLEAR_VOLUMES = (
    # Lava basin and the two upper galleries.
    ((-32, -824, -67), (271, -601, 36)),
    ((224, 488, 205), (448, 567, 396)),
    ((224, 664, 205), (448, 743, 396)),
    # Lower and upper shaft, then the northern launch channels.
    ((108, -756, -64), (147, -669, 188)),
    ((75, -771, 77), (179, -659, 339)),
    ((224, 488, 64), (448, 519, 352)),
    ((224, 712, 77), (448, 743, 332)),
)


def start_clear_boxes(data):
    meta = json.loads((data / "QuakeBSPShotHull.json").read_bytes())
    raw = (data / "QuakeBSPShotHull.bin").read_bytes()
    nodes, planes = _static_hull(raw, meta)
    boxes = bytearray()
    for lower, upper in CLEAR_VOLUMES:
        low = tuple(value * 8 for value in lower)
        high = tuple(value * 8 for value in upper)
        visits, stack = _box_cost(nodes, planes, low, high)
        if visits >= VISIT_LIMIT or stack > meta["stackEntries"]:
            continue
        for lo, hi in zip(low, high, strict=True):
            if not -32768 <= lo <= hi <= 32767 or hi - lo >= 32768:
                raise ValueError("clear volume exceeds signed Q3 trace limits")
            boxes.extend(pack("<hH", lo, hi - lo + 1))
    return bytes(boxes)


def _column_floors(nodes, planes, x, y):
    """Return possible floors at the lower edges of empty intervals."""
    starts, ends = set(), set()
    pending = [(0, -32768, 32767)]
    visits = 0
    while pending:
        node, lo, hi = pending.pop()
        if lo > hi:
            continue
        if node >= 0x8000:
            if node == EMPTY:
                starts.add(lo)
                ends.add(hi + 1)
            continue
        visits += 1
        if visits >= VISIT_LIMIT:
            raise ValueError("invalid START point hull column")
        ref, front, back = nodes[node // 6]
        (nx, ny, nz), dist, _ = planes[ref]
        cut = dist - nx*x - ny*y
        if nz == 0:
            pending.append((front if cut <= 0 else back, lo, hi))
        elif nz > 0:
            first = -(-cut // nz)
            pending.extend(((front, max(lo, first), hi), (back, lo, min(hi, first - 1))))
        else:
            last = cut // nz
            pending.extend(((front, lo, min(hi, last)), (back, max(lo, last + 1), hi)))
    return starts - ends


def _start_cells(nodes, planes, stack):
    """Prove the 34-unit friction ray intersects solid anywhere in each cell."""
    axial = [{d for ref, (_, d, _) in planes.items() if ref >> 13 == tag} for tag in (3, 4, 5)]
    if not all(axial):
        raise ValueError("missing axial bounds in START point hull")

    def cells(bounds):
        return range(min(bounds) // 256, max(bounds) // 256 + 1)

    for i in cells(axial[0]):
        for j in cells(axial[1]):
            x, y = 256*i, 256*j
            # The center only suggests heights. Check the full cell, all four
            # Q3 heights, native split rounding and stack size before accepting.
            for z in _column_floors(nodes, planes, x + 128, y + 128) & axial[2]:
                ray = nodes, planes, x, y, z, 4
                if not any(_depth_slab(*ray, d, d, solid=True, xy_size=256)
                           for d in (4, 32, 64, 96, 120, 176, 232, 264)):
                    continue
                if _vertical_trace_budget(*ray, stack, xy_size=256, drop=EDGE_DEPTH):
                    yield i, j, z, 0


def _pack_start_footing(cells):
    boxes = sorted(_coverage_rectangles(cells, [], 255))
    if not boxes:
        raise ValueError("no certified START footing cells")
    first, last = boxes[0][0], boxes[-1][0]
    if any((z - first) % 32 for z, *_ in boxes):
        raise ValueError("off-grid START footing altitude")
    directory, rows = bytearray(), bytearray()
    for z in range(first, last + 1, 32):
        directory.append(len(rows) // 4)
        for floor, _, left, right, top, bottom in boxes:
            if floor == z:
                rows.extend(pack("<bBbB", left, right - left + 1, top, bottom - top + 1))
    directory.append(len(rows) // 4)
    payload = bytes(directory + rows)
    return payload, dict(PLAYABLE_START_FOOTING_Z_MIN=first & 0xffff,
                         PLAYABLE_START_FOOTING_Z_SPAN=last - first + 4,
                         PLAYABLE_START_FOOTING_DIRECTORY=len(directory),
                         PLAYABLE_START_FOOTING_BYTES=len(payload))


def start_footing(data):
    raw = (data / "QuakeBSPShotHull.bin").read_bytes()
    document = (data / "QuakeBSPShotHull.json").read_bytes()
    meta = json.loads(document)
    nodes, planes = _static_hull(raw, meta)
    source = Path(__file__).resolve()
    identity = dict(schema="quake-start-footing-v1", python=list(version_info[:3]),
                    hull=sha256(raw).hexdigest(), metadata=sha256(document).hexdigest(),
                    generator=code_identity([source], source.parents[2]))

    def produce(folder):
        payload, info = _pack_start_footing(set(_start_cells(nodes, planes, meta["stackEntries"])))
        (folder / "footing.bin").write_bytes(payload)
        (folder / "layout.json").write_text(json.dumps(info, sort_keys=True), encoding="ascii")

    root = primary_checkout(Workspace.discover().root)
    folder = CaptureCache(root / "tmp/cache/quake-start-footing").get_or_create(identity, produce)["directory"]
    info = json.loads((folder / "layout.json").read_bytes())
    info.update(SHOT_HULL_PLANES=meta["nodes"] * 6, SHOT_HULL_STACK_ENTRIES=meta["stackEntries"],
                SHOT_HULL_THIRD_COEFFICIENTS=meta["thirdCoefficientOffset"])
    return (folder / "footing.bin").read_bytes(), info
