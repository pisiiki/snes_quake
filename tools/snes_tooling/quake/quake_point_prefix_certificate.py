"""Find authored E1M1 volumes with a provably empty point-hull mover tail."""

from functools import cache
from itertools import product
from math import floor
from struct import Struct

from snes_tooling.quake.quake_point_tail_certificate import (
    VISIT_LIMIT, cell_debts, checked_mover_hull, side_bounds,
)


CELL = 128
MARGIN = 10  # <2 Q3 from rounding, and <=8 Q3 for the extra Q12 contact tick.
BOX_LIMIT = 16
RUNTIME_RESERVE = 1024
# Leave room for 256 ordinary visits before the runtime reserve gate.
MAX_FIRST_CHARGE = VISIT_LIMIT - RUNTIME_RESERVE - 256
RECORD = Struct("<3h3HHBB")
EXPANSION_ORDERS = (
    ((0, -1), (1, 1), (1, -1), (0, 1), (2, -1), (2, 1)),
    ((1, 1), (0, -1), (0, 1), (1, -1), (2, -1), (2, 1)),
    ((0, 1), (1, -1), (1, 1), (0, -1), (2, -1), (2, 1)),
    ((1, -1), (0, 1), (0, -1), (1, 1), (2, -1), (2, 1)),
)


def _raw_box(lower, upper):
    return tuple(value * CELL for value in lower), tuple((value + 1) * CELL - 1 for value in upper)


def _expand(seed, domain_min, domain_max, order, prove):
    lower, upper = list(seed), list(seed)
    for axis, direction in order:
        edge = lower if direction < 0 else upper
        bound = domain_min if direction < 0 else domain_max
        base = edge[axis]
        near, far = 0, abs(bound[axis] - base)
        while near < far:
            distance = (near + far + 1) // 2
            edge[axis] = base + direction * distance
            if prove(tuple(lower), tuple(upper)) is not None:
                near = distance
            else:
                far = distance - 1
        edge[axis] = base + direction * near
    return tuple(lower), tuple(upper)


def _world_pairs(nodes, planes, first_mover, domain_min, domain_max):
    @cache
    def empty(point):
        node = 0
        while node != first_mover and node < 0x8000:
            plane, front, back = nodes[node // 6]
            on_front, _ = side_bounds(planes[plane], point, point)
            node = front if on_front else back
        return node == first_mover

    directions = set(product((-1, 0, 1), repeat=2)) - {(0, 0)}
    pairs = set()
    axes = [
        range((low + 3) // 4 * 4 * CELL, (high + 1) * CELL, 4 * CELL)
        for low, high in zip(domain_min, domain_max, strict=True)
    ]
    for point in product(*axes):
        x, y, z = point
        if not empty(point) or all(empty((x, y, z - depth)) for depth in range(CELL, 4 * CELL + 1, CELL)):
            continue
        pairs.add((point, point))
        for dx, dy in directions:
            for distance in (4 * CELL, 12 * CELL, 24 * CELL):
                other = x + dx * distance, y + dy * distance, z
                if empty(other):
                    pairs.add(tuple(sorted((point, other))))
    return sorted(pairs)


def _inset_box(box):
    lower, upper = _raw_box(*box)
    return tuple(a + MARGIN for a in lower), tuple(b - MARGIN for b in upper)


def _actor_sight_pairs(actors, origin):
    """Sample all 26 directions at each authored soldier's Q3 eye position."""
    for actor in actors:
        x, y, z = (round((v - base) * 8) for v, base in zip(actor["origin"], origin, strict=True))
        eye = x, y, z + 25 * 8
        for direction in product((-1, 0, 1), repeat=3):
            if any(direction):
                for distance in (32, 64, 128, 256, 512):
                    yield eye, tuple(v + d * distance * 8 for v, d in zip(eye, direction, strict=True))


def _coverage(box, pairs):
    low, high = _inset_box(box)
    result = 0
    for index, pair in enumerate(pairs):
        if all(a <= value <= b for point in pair for a, value, b in zip(low, point, high, strict=True)):
            result |= 1 << index
    return result


def build_prefix_boxes(raw_hull, meta, constants, gameplay, geometry):
    nodes, planes, models = checked_mover_hull(raw_hull, meta, constants, gameplay)
    for plane in planes.values():
        side_bounds(plane, (-32768,) * 3, (32767,) * 3)
        if sum(map(abs, plane[0])) * 65535 >= 1 << 31:
            raise ValueError("point prefix endpoint distances can overflow the native denominator")

    world = geometry["world"]
    x, y, z = world["quantization"]["origin"]
    origin = x, y, z - 22  # The point hull is based at the player's feet.
    bounds = world["source_bounds"]
    domain_min, domain_max = (
        tuple(floor((value - base) * 8 / CELL) for value, base in zip(bounds[key], origin, strict=True))
        for key in ("mins", "maxs")
    )

    @cache
    def prove(lower, upper):
        debts = cell_debts(nodes, planes, models, *_raw_box(lower, upper), moving_axes=(0, 1, 2))
        if (debts is not None and debts[0] <= MAX_FIRST_CHARGE and debts[1] <= 255
                and debts[2] < meta["stackEntries"] and debts[2] <= 255):
            return debts
        return None

    seeds = set()
    for model in models:
        extrema = model.get("pointBoundsXY")
        if not extrema:
            continue
        lo, hi = extrema
        for axis, sign in product(range(2), (-1, 1)):
            xy = [(a + b) // (2 * CELL) for a, b in zip(lo, hi, strict=True)]
            xy[axis] = lo[axis] // CELL - 1 if sign < 0 else hi[axis] // CELL + 1
            for cell_z in range(domain_min[2] + 1, domain_max[2], 4):
                if all(a <= value <= b for a, value, b in zip(domain_min[:2], xy, domain_max[:2], strict=True)):
                    seeds.add((*xy, cell_z))

    candidates = {
        _expand(seed, domain_min, domain_max, order, prove)
        for seed in sorted(seeds) if prove(seed, seed) is not None
        for order in EXPANSION_ORDERS
    }
    pairs = _world_pairs(nodes, planes, models[0]["root"], domain_min, domain_max)
    # Include changing elevations in addition to the horizontal world grid.
    # The samples rank boxes only. Every expansion still needs a proof over
    # the complete volume for every legal mover position.
    sight = list(_actor_sight_pairs(gameplay["stockGrunts"], origin))
    eyes = {tuple(v // CELL for v in eye) for eye, _ in sight}
    vertical = [((2, sign), (2, -sign), *order[:4])
                for order in EXPANSION_ORDERS for sign in (-1, 1)]
    candidates.update(
        _expand(seed, domain_min, domain_max, order, prove)
        for seed in sorted(eyes)
        if all(a <= v <= b for a, v, b in zip(domain_min, seed, domain_max, strict=True))
        and prove(seed, seed) is not None
        for order in (*EXPANSION_ORDERS, *vertical)
    )
    pairs.extend(sight)
    remaining = (1 << len(pairs)) - 1
    coverage = {box: _coverage(box, pairs) for box in sorted(candidates)}
    selected = []
    while coverage and remaining and len(selected) < BOX_LIMIT:
        best = min(coverage, key=lambda box: (-(coverage[box] & remaining).bit_count(), prove(*box), box))
        covered = coverage.pop(best) & remaining
        if not covered:
            break
        remaining ^= covered
        lower, upper = _inset_box(best)
        widths = tuple(b - a + 1 for a, b in zip(lower, upper, strict=True))
        selected.append(RECORD.pack(*lower, *widths, *prove(*best)))
    if not selected:
        raise ValueError("point prefix generator found no safe playable volumes")
    return b"".join(selected), len(selected)
