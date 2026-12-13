"""Certify horizontal actor sweeps ending on a fixed, level floor."""

from hashlib import sha256
from struct import Struct, iter_unpack

from snes_tooling.quake.quake_playable_footing import _plane_bounds
from snes_tooling.quake.quake_point_tail_certificate import cell_debts, side_bounds


FLOOR = Struct("<hhHhH")
SOLID = 0xFFFE
STEP = 18 * 16
COLUMN = 8 * 16
MAX_FLOORS = 4


def _rectangles(low, high, bevels):
    """Find a large inscribed rectangle. Each bevel is a*x + b*y >= distance."""
    columns = []
    for left in range(low[0], high[0] + 1, COLUMN):
        right = min(left + COLUMN - 1, high[0])
        bottom, top = low[1], high[1]
        for a, b, distance in bevels:
            threshold = distance - min(a * left, a * right)
            if b > 0:
                bottom = max(bottom, -(-threshold // b))
            else:
                top = min(top, threshold // b)
        if bottom <= top:
            columns.append((left, right, bottom, top))
    # Every corner satisfies all the halfspaces. Convexity covers the interior.
    for i, (left, _, bottom, top) in enumerate(columns):
        for _, right, b, t in columns[i:]:
            y0, y1 = max(bottom, b), min(top, t)
            if y0 <= y1:
                area = (right - left + 1) * (y1 - y0 + 1)
                yield area, left, right, y0, y1


def _world_floors(nodes, planes, world, continuation):
    def visit(node, low, high, bevels, floor, depth):
        if node == continuation:
            if floor is not None and low[2] == floor and floor >= -32768 + STEP:
                for rect in _rectangles(low, high, bevels):
                    yield (*rect, floor, depth)
            return
        if node >= 0x8000:
            return
        if node % 6 or not world["nodeBegin"] <= node < world["nodeEnd"]:
            raise ValueError("walk floor path leaves the static world")
        ref, front, back = nodes[node // 6]
        normal, d, upper = planes[ref]
        if d != upper:
            return
        if normal.count(0) == 2 and 1 in normal:
            axis = normal.index(1)
            if d <= high[axis]:
                lower = list(low)
                lower[axis] = max(lower[axis], d)
                # The first split at this height owns contact at fraction
                # zero. An equal-height descendant cannot establish a floor.
                level = d if axis == 2 and back == SOLID and d > low[2] else floor
                yield from visit(front, lower, high, bevels, level, depth + 1)
            if d > low[axis]:
                limit = list(high)
                limit[axis] = min(limit[axis], d - 1)
                yield from visit(back, low, limit, bevels, floor, depth + 1)
        elif normal[2] == 0 and normal[0] and normal[1]:
            side_bounds(planes[ref], low, high)  # Reject native distance overflow.
            a, b, _ = normal
            yield from visit(front, low, high, bevels + [(a, b, d + 2)], floor, depth + 1)
            yield from visit(back, low, high, bevels + [(-a, -b, 3 - d)], floor, depth + 1)

    yield from visit(world["root"], [-32768] * 3, [32767] * 3, [], None, 0)


def _clear_prefix(nodes, planes, node, root, low, high):
    # Both box states must reach the world, even throughout the step down.
    for visits in range(7):
        if node == root:
            return visits
        if node >= 0x8000:
            break
        ref, front, back = nodes[node // 6]
        positive, negative = side_bounds(planes[ref], low, high)
        if not (positive or negative):
            break
        node = front if positive else back
    return None


def build_floor_table(raw, meta, constants, gameplay):
    if (meta["positionFractionBits"] != 4 or meta["roots"][0] != 0
            or sha256(raw).hexdigest() != meta["sha256"]):
        raise ValueError("walk floors require the checked Q4 hull")
    world, *movers = meta["modelRanges"]
    nodes = tuple(iter_unpack("<3H", raw[:meta["nodes"] * 6]))
    planes = _plane_bounds(raw, nodes, meta, constants, gameplay)
    bounds = {key: (n, lo - 2, hi + 2) for key, (n, lo, hi) in planes.items()}
    candidates = _world_floors(nodes, planes, world, movers[0]["root"])
    rows = bytearray()
    covered = []
    for _, x0, x1, y0, y1, z, depth in sorted(candidates, reverse=True):
        if any(z == level and x0 <= right and left <= x1 and y0 <= top and bottom <= y1
               for left, right, bottom, top, level in covered):
            continue
        low, high = (x0, y0, z), (x1, y1, z)
        prefix = _clear_prefix(nodes, planes, meta["exploboxRoot"], world["root"], (x0, y0, z - STEP), high)
        if prefix is None:
            continue
        debt = cell_debts(nodes, bounds, movers, low, high, moving_axes=(0, 1))
        # Reserve the walk-tail guard, original empty leaf and full world path.
        if (not debt or prefix + depth + debt[0] + 256 + 1 >= 512
                or max(depth, debt[2]) > meta["stackEntries"]):
            continue
        covered.append((x0, x1, y0, y1, z))
        rows.extend(FLOOR.pack(z, x0, x1 - x0 + 1, y0, y1 - y0 + 1))
        if len(rows) == MAX_FLOORS * FLOOR.size:
            return bytes(rows)
    raise ValueError("too few certified walk floors")
