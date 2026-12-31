"""Derive whole-mover-tail bounds for the stock E1M1 and E1M2 collision hulls."""

from collections import Counter
from functools import cache
from hashlib import sha256
from itertools import product
from struct import iter_unpack, unpack_from

from snes_tooling.quake.quake_playable_footing import AXES, _plane_bounds
from snes_tooling.quake.quake_hull_format import E1M1_EXIT_MOVER_SWEEPS
from snes_tooling.quake.quake_mover_lanes import collision_lanes


EMPTY = 0xFFFF
VISIT_LIMIT = 4096


def pack_column_masks(masks):
    """Use one nibble per column when the full set fits a small dictionary."""
    values = bytes(sorted(set(masks)))
    if len(values) > 16 or len(masks) % 2:
        return masks, b""
    codes = {mask: code for code, mask in enumerate(values)}
    packed = bytes(codes[low] | (codes[high] << 4)
                   for low, high in zip(masks[::2], masks[1::2], strict=True))
    return packed, values


def side_bounds(plane, low, high):
    coefficients, plane_low, plane_high = plane
    dot_low = dot_high = 0
    for coefficient, begin, end in zip(coefficients, low, high, strict=True):
        a, b = begin * coefficient, end * coefficient
        dot_low += min(a, b)
        dot_high += max(a, b)
    if min(dot_low, dot_low - plane_high) < -(1 << 31) or max(dot_high, dot_high - plane_low) >= 1 << 31:
        raise ValueError("point-tail proof would overflow the native distance")
    return dot_low >= plane_high, dot_high < plane_low


def _clip_branch(plane, bounds, radius, front):
    """Enclose every point on a Q12 interval reaching one child.

    The native trace splits the original ray at floor(4096 * t). Both
    children can see that rounded boundary, at most one step off the
    plane. Include that error even for a zero-length contact interval.
    """
    normal, lower, upper = plane
    if not front:
        normal, lower = tuple(-c for c in normal), -upper
    low, high = map(list, bounds)
    limit = lower - sum(abs(c) * r for c, r in zip(normal, radius, strict=True))
    maxima = [max(c*a, c*b) for c, a, b in zip(normal, low, high, strict=True)]
    slack = sum(maxima) - limit
    if slack < 0:
        return None
    # Keep every position that could satisfy dot >= limit, even with
    # all other axes at their most favorable extreme. Round outwards.
    for i, c in enumerate(normal):
        if c > 0:
            low[i] = max(low[i], (maxima[i] - slack) // c)
        elif c < 0:
            high[i] = min(high[i], -((slack - maxima[i]) // c))
    return tuple(low), tuple(high)


def cell_debts(nodes, planes, models, low, high, *, moving_axes=(2,), clip_paths=False, second_box=None):
    """Bound visits for one box, or the convex hull of two padded boxes."""
    if clip_paths and second_box is not None:
        raise ValueError("path clipping requires a single box")
    first = repeated = stack = cumulative_splits = 0
    bounds = None
    if clip_paths:
        spans = [b - a for a, b in zip(low, high, strict=True)]
        if min(spans) < 0 or max(spans) > 32767 or min(low) < -32768 or max(high) > 32767:
            raise ValueError("invalid signed trace bounds")
        radius = tuple((span + 4095) // 4096 for span in spans)
        bounds = tuple(low), tuple(high)
    for model, next_model in zip(models, (*models[1:], {"root": EMPTY}), strict=True):
        continuation = next_model["root"]
        split_paths = {}

        @cache
        def depth(node, window):
            if node == continuation:
                return 0, 0
            if node >= 0x8000:
                return None
            if node % 6 or not model["nodeBegin"] <= node < model["nodeEnd"]:
                raise ValueError("point-tail child escapes its authored model")
            reference, front, back = nodes[node // 6]
            front_only, back_only = side_bounds(planes[reference], low, high)
            if second_box is not None:
                # A plane distance is affine along the entire shot. Its
                # extrema on the convex hull occur at corners of the boxes.
                other_front, other_back = side_bounds(planes[reference], *second_box)
                front_only &= other_front
                back_only &= other_back
            if front_only or back_only:
                result = depth(front if front_only else back, window)
                return (result[0] + 1, result[1]) if result is not None else None
            front_box = back_box = window
            if window is not None:
                front_box = _clip_branch(planes[reference], window, radius, True)
                back_box = _clip_branch(planes[reference], window, radius, False)
                if front_box is None or back_box is None:
                    # A split would visit both children at the shared boundary.
                    result = depth(front, front_box) if front_box else depth(back, back_box)
                    return (result[0] + 1, result[1]) if result is not None else None
            front_result, back_result = depth(front, front_box), depth(back, back_box)
            if front_result is None or back_result is None:
                return None
            # A plane can split only if the ray changes along its normal.
            split = any(planes[reference][0][axis] for axis in moving_axes)
            if split:
                split_paths[reference] = max(split_paths.get(reference, 0), front_result[0], back_result[0])
            return 1 + max(front_result[0], back_result[0]), split + max(front_result[1], back_result[1])

        result = depth(model["root"], bounds)
        if result is None:
            return None
        visits, extra_stack = result
        # Split points are fixed for one ray and the live intervals (lo, hi]
        # are disjoint. Therefore a plane can push only once, across all
        # entries to this model. Its saved interval resumes at a child, not
        # the root. Later models still inherit every potential interval.
        first += visits * (1 + cumulative_splits) + sum(split_paths.values())
        cumulative_splits += len(split_paths)
        repeated += visits
        stack += extra_stack
    # Reserve the additional EMPTY visits created by internal splits. Each
    # outer entry retains its original single EMPTY visit in the runtime path.
    return first + cumulative_splits, repeated, stack


def _inline_tail(raw, meta, movers, fraction, *, include_world=False):
    """Bound each plane in the chain, including translations of moving bevels."""
    movers = collision_lanes(movers)
    end = meta["nodes"] * 6
    roots = meta["roots"][1:]
    if (meta["threeAxisPlanes"] or not roots or roots != sorted(set(roots))
            or roots[0] <= 0 or roots[-1] >= end or any(root % 6 for root in roots)):
        raise ValueError("invalid E1M2 inline hull layout")
    if include_world:
        if meta["roots"][0] != 0:
            raise ValueError("invalid E1M2 world hull root")
        roots = [0, *roots]
    models = tuple(dict(root=root, nodeBegin=root, nodeEnd=stop)
                   for root, stop in zip(roots, roots[1:] + [end], strict=True))
    nodes = tuple(iter_unpack("<3H", raw[:end]))
    bevels = {offset: (owner, scale) for offset, owner, scale in meta["movingBevelPlanes"]}
    # A split can revisit a child on mid == hi. The per-plane visit
    # bound needs distinct ancestors along each root-to-leaf path.
    for model in models:
        pending = [(model["root"], frozenset())]
        while pending:
            node, ancestors = pending.pop()
            if node >= 0x8000 or node == model["nodeEnd"]:
                continue
            if node % 6 or not model["nodeBegin"] <= node < model["nodeEnd"]:
                raise ValueError("invalid E1M2 inline continuation")
            ref, front, back = nodes[node // 6]
            if ref in ancestors:
                raise ValueError("repeated E1M2 inline split")
            path = ancestors | {ref}
            pending.extend(((front, path), (back, path)))
    planes = {}
    for ref, _, _ in nodes[roots[0] // 6:]:
        if ref in planes:
            continue
        tag, offset = ref >> 13, ref & 0x1FF8
        if tag > 5 or ref & 3 or offset >= meta["planes"] * 8:
            raise ValueError("unsupported E1M2 inline plane")
        a, b, distance = unpack_from("<hhi", raw, end + offset)
        normal = [0, 0, 0]
        for axis, value in zip(AXES[tag], (a, b) if tag < 3 else (1,), strict=True):
            normal[axis] = value
        low = high = distance
        if ref & 4:
            owner, scale = bevels[offset] if tag < 3 else (a - 1, 1)
            if not 0 <= owner < len(movers) or scale != normal[movers[owner]["axis"]]:
                raise ValueError("unbound E1M2 inline translation")
            deltas = [scale * delta for delta in movers[owner][f"positionsQ{fraction}"]]
            low += min(deltas)
            high += max(deltas)
        margin = 2 * sum(map(abs, normal))
        planes[ref] = normal, low - margin, high + margin
    return nodes, planes, models


# Inclusive Q3 clear volumes, including the plane margin. The first
# room ends three Q3 units before its eastern wall at -5088.
_ACTOR_ROOMS = (
    ((-8344, -1464, -1192), (-5091, 631, -57)),
    ((-4696, -5944, -1256), (-1577, -3913, 7)),
    ((2658, -7934, -1070), (7453, -6979, -466)),
    ((2722, -5438, -1326), (11357, -4419, -371)),
)


# The oblique wall by the west entrance cuts across the southeast
# corner of the bounding rectangle. Keep the two clear arms separate.
_WEST_ENTRY = ((-8344, -1624, -1192), (-7512, 631, -57))
_WEST_HALL = ((-8344, -1320, -1192), (-6408, 631, -57))
_ACTOR_INSET = 9  # Eight Q3 for a Q12 split and one for the rounded hit.

# Inclusive Q3 clear combat volumes for E1M1 (whole hull: world + all movers).
_E1M1_ACTOR_ROOMS = (
    ((1730, 5480, 260), (7485, 6409, 2093)),        # bridge / main combat hall
    ((-5950, 10800, 818), (299, 13265, 2030)),      # upper computer hall
    ((-4843, 1400, -334), (-271, 2749, 1325)),      # entrance hall
    ((5508, -3262, -593), (7869, -1793, 177)),      # southeast room
    ((2404, 3394, -1809), (7613, 4031, -1167)),     # lower east hall
    ((-5312, 4500, -78), (-579, 5949, 1151)),       # mid hub room
    ((-7614, 8587, 621), (-5059, 11325, 1453)),     # west corridor
    ((-7614, 5619, 178), (-4675, 8125, 1325)),      # west mid hall
    ((-4606, -3500, -334), (-1497, -2755, 1453)),   # start courtyard
    ((-8382, 7874, 1714), (-4675, 11965, 2221)),    # upper west ledge
)


def _e1m1_actor_limits(prefix, low, high):
    values = {}
    for axis, lo_raw, hi_raw in zip("XYZ", low, high, strict=True):
        lo = lo_raw + _ACTOR_INSET
        hi = hi_raw - _ACTOR_INSET
        if not (-32768 <= lo <= hi <= 32767):
            raise ValueError(f"E1M1 actor room {prefix} axis {axis} out of signed 16-bit range")
        span = hi - lo + 1
        if span >= 65536:
            raise ValueError(f"E1M1 actor room {prefix} axis {axis} span overflows 16 bits")
        values[f"{prefix}_{axis}_LO"] = lo & 0xFFFF
        values[f"{prefix}_{axis}_SPAN"] = span & 0xFFFF
    return values


def e1m1_actor_rooms(raw_hull, meta, constants, gameplay):
    """Prove clear E1M1 combat volumes over the full world+mover Q3 shot hull."""
    if (sha256(raw_hull).hexdigest() != meta["sha256"]
            or meta["positionFractionBits"] != 3 or meta["roots"][0] != 0
            or meta.get("threeAxisPlanes")):
        raise ValueError("expected the checked E1M1 shot hull")
    nodes = tuple(iter_unpack("<3H", raw_hull[:meta["nodes"] * 6]))
    models = tuple(meta["modelRanges"])
    for model in models:
        pending = [(model["root"], frozenset())]
        while pending:
            node, ancestors = pending.pop()
            if node >= 0x8000 or node == model["nodeEnd"]:
                continue
            if node % 6 or not model["nodeBegin"] <= node < model["nodeEnd"]:
                raise ValueError("invalid E1M1 shot hull continuation")
            ref, front, back = nodes[node // 6]
            if ref in ancestors:
                raise ValueError("repeated E1M1 shot hull ancestor split")
            path = ancestors | {ref}
            pending.extend(((front, path), (back, path)))
    planes = _plane_bounds(raw_hull, nodes, meta, constants, gameplay)
    planes_padded = {}
    for ref, (normal, lo, hi) in planes.items():
        if sum(map(abs, normal)) * 65535 >= (1 << 31):
            raise ValueError("E1M1 shot hull plane distance can overflow native denominator")
        margin = 2 * sum(map(abs, normal))
        planes_padded[ref] = (normal, lo - margin, hi + margin)

    limits = {}
    count = 0
    for box in _E1M1_ACTOR_ROOMS:
        debt = cell_debts(nodes, planes_padded, models, *box, moving_axes=(0, 1, 2))
        if debt is None or debt[0] + 1 >= VISIT_LIMIT or debt[2] > meta["stackEntries"]:
            continue
        limits.update(_e1m1_actor_limits(f"E1M1_ACTOR_ROOM_{count}", *box))
        count += 1
    if count:
        limits["E1M1_ACTOR_ROOM_COUNT"] = count
    return limits


def _actor_limits(prefix, low, high):
    values = {}
    for axis, lo, hi in zip("XYZ", low, high, strict=True):
        values[f"{prefix}_{axis}_LO"] = (lo + _ACTOR_INSET) & 0xFFFF
        values[f"{prefix}_{axis}_END"] = (hi + 1 - _ACTOR_INSET) & 0xFFFF
    return values


def e1m2_sight_boxes(raw, meta):
    """Prove the two E1M2 sight shortcuts against every static BSP branch."""
    data = meta["nodes"] * 6
    end = meta["roots"][1]
    if (meta["positionFractionBits"] != 3 or meta["roots"][0] != 0
            or sha256(raw).hexdigest() != meta["sha256"]):
        raise ValueError("unexpected E1M2 shot hull format")

    def bounds(i, low, high):
        ref, front, back = unpack_from("<3H", raw, i)
        if ref & 7 or ref >> 13 >= 6:
            raise ValueError("unsupported sight plane")
        a, b, d = unpack_from("<hhi", raw, data + (ref & 0x1FF8))
        tag = ref >> 13
        normal = [0, 0, 0]
        for j, v in zip(AXES[tag], (a, b) if tag < 3 else (1,), strict=True):
            normal[j] = v
        dots = [(v * lo, v * hi) for v, lo, hi in zip(normal, low, high, strict=True)]
        return ref, front, back, tag, d, sum(map(min, dots)), sum(map(max, dots))

    def check(i, low, high, plane, contact=False, target=None):
        if i >= end:
            if contact or i != (end if target is None else target):
                raise ValueError(f"unproven sight box {low}, {high} at leaf {i}")
            return
        ref, front, back, tag, d, mn, mx = bounds(i, low, high)
        if plane == (tag, d):
            near, far = (front, back) if tag == 5 else (back, front)
            if contact:
                if ref != (floor_ref if tag == 5 else wall_ref):
                    raise ValueError("unexpected sight contact plane")
                check(far, low, high, None, target=0xFFFE)
            check(near, low, high, None)
            return
        if (contact or target is not None) and mn <= d <= mx:
            raise ValueError(f"non-unique sight contact on {i}")
        if mx >= d:
            check(front, low, high, plane, contact, target)
        if mn <= d:
            check(back, low, high, plane, contact, target)

    # The upper gallery has two clear openings separated by a post.
    # An observer in either opening sees the lower hall across the lip.
    west, east = (2880, 3327), (4736, 5119)
    upper_y, upper_z = (-11008, -10624), (0, 128)
    side = ((7360, 7679), (-7552, -7168), (-832, -384))
    hall = ((7680, 8703), (-5376, -4865), (-1024, -896))
    floor_ref, wall_ref = 0xA328, 0x8DF0
    floor, wall = -304, -6976
    last = 1664

    def swept(box, t, u):
        # Linear coordinates take their extrema on the box corners at
        # the two endpoints. Pad the varying axes by two Q3 units.
        low, high = [], []
        for (a, b), (c, d) in zip(box, hall, strict=True):
            low.append(min((4096-s)*a + s*c for s in (t, u)) // 4096 - 2)
            high.append(max((4096-s)*b + s*d + 4095 for s in (t, u)) // 4096 + 2)
        return low, high

    # Even a complete descent through both children at every possible
    # split must fit the native trace budget. Count leaves and repeated
    # paths, and reserve four entries for the existing stack guard.
    for box in ((west, upper_y, upper_z), (east, upper_y, upper_z), side):
        low, high = swept(box, 0, 4096)
        pending = [(0, 0)]
        visits = 0
        while pending:
            i, depth = pending.pop()
            visits += 1
            if visits >= VISIT_LIMIT or depth + 4 > meta["stackEntries"]:
                raise ValueError("sight trace would exceed native traversal limits")
            if i < end:
                _, front, back, _, d, mn, mx = bounds(i, low, high)
                if mx >= d:
                    pending.append((front, depth + 1))
                if mn <= d:
                    pending.append((back, depth + 1))

    # The floor contact is bounded below by the lowest start and target.
    # The runtime rejects any crossing after 'last'. Include the following
    # tick since the divider rounds the split down.
    first = (upper_z[0] - floor) * 4096 // (upper_z[0] - hall[2][0])
    for x in (west, east):
        box = (x, upper_y, upper_z)
        for t in range(0, last + 1, 16):
            low, high = swept(box, t, min(t + 16, last + 1))
            low[2] = max(floor, low[2])
            check(0, low, high, (5, floor))
        low, high = swept(box, first, last + 1)
        low[2], high[2] = floor - 1, floor + 1
        check(0, low, high, (5, floor), True)

    # In the side passage both ends stay on opposite sides of the wall.
    end_tick = (wall - side[1][0]) * 4096 // (hall[1][0] - side[1][0])
    low, high = swept(side, 0, end_tick + 1)
    high[1] = wall
    check(0, low, high, (4, wall))
    low[1], high[1] = wall - 1, wall + 1
    check(0, low, high, (4, wall), True)

    values = dict(FLOOR=-floor, WALL=wall, FLOOR_REF=floor_ref, WALL_REF=wall_ref | 1, LIMIT=last + 1)
    for name, (lo, hi) in [
        ("WEST", west), ("EAST", east), ("UPPER_Y", upper_y), ("UPPER_Z", upper_z),
        *zip(("SIDE_X", "SIDE_Y", "SIDE_Z"), side, strict=True),
        *zip(("HALL_X", "HALL_Y", "HALL_Z"), hall, strict=True),
    ]:
        values[name] = lo
        values[name + "_SIZE"] = hi - lo + 1
    return {"E1M2_SIGHT_" + k: v & 0xFFFF for k, v in values.items()}


def e1m2_actor_rooms(raw, meta, movers):
    """Prove each clear room independently for Q3 shots ending at the nearest actor."""
    if meta["positionFractionBits"] != 3 or sha256(raw).hexdigest() != meta["sha256"]:
        raise ValueError("expected the checked E1M2 shot hull")
    hull = _inline_tail(raw, meta, movers, 3, include_world=True)

    def clear(box, second_box=None):
        debt = cell_debts(*hull, *box, moving_axes=(0, 1, 2), second_box=second_box)
        # A complete trace starts with one entry and also visits the final EMPTY.
        return debt is not None and debt[0] + 1 < VISIT_LIMIT and debt[2] <= meta["stackEntries"]

    limits = {}
    count = 0
    for box in _ACTOR_ROOMS:
        if not clear(box):
            continue
        limits.update(_actor_limits(f"E1M2_ACTOR_ROOM_{count}", *box))
        count += 1
    if count:
        limits["E1M2_ACTOR_ROOM_COUNT"] = count
        if clear(_WEST_ENTRY, _WEST_HALL):
            limits.update(_actor_limits("E1M2_ACTOR_ENTRY", *_WEST_ENTRY))
            limits.update(_actor_limits("E1M2_ACTOR_HALL", *_WEST_HALL))
    return limits


def build_e1m2_tail(hulls, movers):
    """Intersect the verified Q3 and Q4 hulls over 16x16 columns of eight cells."""
    columns = bytearray([0xFF] * 256)
    if hulls.keys() != {3, 4}:
        raise ValueError("both E1M2 collision hulls are required")
    for fraction, (raw, meta) in hulls.items():
        tail = _inline_tail(raw, meta, movers, fraction)
        sizes = (256 << fraction, 256 << fraction, 128 << fraction)
        for y, x in product(range(-8, 8), repeat=2):
            index = (y & 15) * 16 + (x & 15)
            for bit, z in enumerate(range(-4, 4)):
                if not columns[index] & (1 << bit):
                    continue
                low = tuple(i * d for i, d in zip((x, y, z), sizes, strict=True))
                high = tuple(a + d - 1 for a, d in zip(low, sizes, strict=True))
                debt = cell_debts(*tail, low, high, moving_axes=(0, 1, 2))
                # The first skipped entry reserves every possible inline split.
                # All later entries have disjoint (lo, hi] windows, so only
                # their ordinary paths are additional. Each root already
                # paid for one terminal EMPTY visit.
                if debt is None or debt[0] > 2048 or debt[1] > 128 or debt[2] > 64:
                    columns[index] &= ~(1 << bit)
    return bytes(columns)


def checked_mover_hull(raw_hull, meta, constants, gameplay):
    if (sha256(raw_hull).hexdigest() != meta["sha256"]
            or meta["positionFractionBits"] != 3 or meta["roots"][0] != 0):
        raise ValueError("point-tail certification requires the checked Q3 E1M1 hull")
    models = tuple(meta["modelRanges"][1:])
    if tuple(model["model"] for model in models[:5]) != (3, 4, 1, 2, 5):
        raise ValueError("point-tail model order changed")
    nodes = tuple(iter_unpack("<3H", raw_hull[:meta["nodes"] * 6]))
    planes = _plane_bounds(raw_hull, nodes, meta, constants, gameplay)
    return nodes, planes, models


def build_table(raw_hull, meta, constants, gameplay, minimum, maximum, cell_size, depth):
    nodes, planes, models = checked_mover_hull(raw_hull, meta, constants, gameplay)
    x_range, y_range, z_range = [range(a, b + 1) for a, b in zip(minimum, maximum, strict=True)]
    if len(z_range) != 8:
        raise ValueError("point-tail column requires eight height cells")
    table = bytearray()
    maximum_debts = [0, 0, 0]
    certified = 0
    for y, x in product(y_range, x_range):
        mask = 0
        for bit, z in enumerate(z_range):
            low = (x * cell_size, y * cell_size, z * cell_size - depth)
            high = ((x + 1) * cell_size - 1, (y + 1) * cell_size - 1, (z + 1) * cell_size - 1)
            if min(low) < -32768 or max(high) > 32767:
                raise ValueError("point-tail grid crosses a signed coordinate boundary")
            debts = cell_debts(nodes, planes, models, low, high)
            if debts is None or debts[0] >= VISIT_LIMIT or debts[2] > meta["stackEntries"]:
                continue
            mask |= 1 << bit
            certified += 1
            maximum_debts = [max(a, b) for a, b in zip(maximum_debts, debts, strict=True)]
        table.append(mask)
    if not certified:
        raise ValueError("point-tail grid did not certify any cells")
    return bytes(table), tuple(maximum_debts), certified


def build_walk_tail(raw_hull, meta, constants, gameplay):
    """Certify horizontal Q4 sweeps after E1M1's first exit mover guard."""
    if (sha256(raw_hull).hexdigest() != meta["sha256"]
            or meta["positionFractionBits"] != 4 or meta["roots"][0] != 0):
        raise ValueError("walk-tail certification requires the checked Q4 E1M1 hull")
    models = tuple(meta["modelRanges"])
    first_mover = next(iter(E1M1_EXIT_MOVER_SWEEPS))
    first = tuple(model["model"] for model in models).index(first_mover)
    nodes = tuple(iter_unpack("<3H", raw_hull[:meta["nodes"] * 6]))
    planes = _plane_bounds(raw_hull, nodes, meta, constants, gameplay)
    # Include two raw Q4 units for endpoint rounding at each cell boundary.
    planes = {key: (normal, low - 2, high + 2) for key, (normal, low, high) in planes.items()}
    cell = 128 * 16
    budget = 256
    rows = bytearray()
    stack = 0
    for y, x in product(range(-14, 14), range(-10, 10)):
        mask = 0
        for bit, z in enumerate(range(-4, 4)):
            low = (x * cell, y * cell, z * cell)
            high = tuple(value + cell - 1 for value in low)
            debts = cell_debts(nodes, planes, models[first:], low, high, moving_axes=(0, 1))
            if debts and debts[0] <= budget and debts[2] <= meta["stackEntries"]:
                mask |= 1 << bit
                stack = max(stack, debts[2])
        rows.append(mask)
    if not any(rows):
        raise ValueError("walk-tail grid did not certify any cells")

    # A nibble table fits the walk bank. Less frequent masks can safely use a
    # subset because a clear bit always returns to the ordinary hull path.
    selected = [0, *(mask for mask, _ in Counter(rows).most_common() if mask)][:16]
    selected.sort(key=lambda mask: (mask.bit_count(), mask), reverse=True)
    retained = bytes(next(mask for mask in selected if mask & row == mask) for row in rows)
    packed, dictionary = pack_column_masks(retained)
    if len(packed) != 280 or len(dictionary) > 16 or not dictionary:
        raise ValueError("walk-tail grid escaped its packed cartridge slot")
    return packed + dictionary, budget, stack
