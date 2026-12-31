"""Generate E1M1 sight limits for the playable link, after cached hull generation."""

import json
from struct import iter_unpack, unpack_from

from snes_tooling.quake.quake_include_scalars import integer_definitions
from snes_tooling.quake.quake_playable_footing import _plane_bounds
from snes_tooling.quake.quake_point_tail_certificate import (
    VISIT_LIMIT, cell_debts, e1m1_actor_rooms, side_bounds,
)


def e1m1_sight(data):
    """Reuse the full shot-hull validation without changing unrelated proof inputs."""
    raw = (data / "QuakeBSPShotHull.bin").read_bytes()
    meta = json.loads((data / "QuakeBSPShotHull.json").read_bytes())
    brush = integer_definitions((data / "QuakeBSPBrushAssets.i").read_text(encoding="ascii"))
    gameplay = json.loads((data / "QuakeBSPQuakeCGameplay.json").read_bytes())
    rooms = e1m1_actor_rooms(raw, meta, brush, gameplay)
    linked = integer_definitions((data / "PlayableWalkHull.i").read_text(encoding="ascii"))
    if not rooms or any(linked.get(key) != value for key, value in rooms.items()):
        raise ValueError("inconsistent E1M1 point-hull rooms")
    nodes = tuple(iter_unpack("<3H", raw[:meta["nodes"] * 6]))
    planes = _plane_bounds(raw, nodes, meta, brush, gameplay)
    padded = {ref: (n, lo - 2 * sum(map(abs, n)), hi + 2 * sum(map(abs, n)))
              for ref, (n, lo, hi) in planes.items()}
    limits = _e1m1_sight(raw, meta, nodes, tuple(meta["modelRanges"]), planes, padded)
    limits.update(_room_bands(rooms, limits))
    return limits


def _room_bands(rooms, hall):
    """Select a conservative range of 12-byte room rows by the Q3 start height."""
    def vertical(table, prefix):
        lo = table[prefix + "_Z_LO"]
        if lo >= 32768:
            lo -= 65536
        return lo, lo + table[prefix + "_Z_SPAN"] - 1

    count = rooms["E1M1_ACTOR_ROOM_COUNT"]
    rows = [vertical(rooms, f"E1M1_ACTOR_ROOM_{i}") for i in range(count)]
    order = sorted(range(count), key=lambda i: rows[i], reverse=True)
    values = {}
    for i, j in enumerate(order):
        for axis in "XYZ":
            for part in ("LO", "SPAN"):
                values[f"E1M1_SIGHT_ROOM_{i}_{axis}_{part}"] = rooms[f"E1M1_ACTOR_ROOM_{j}_{axis}_{part}"]
    bounds = [rows[i] for i in order] + [vertical(hall, "E1M1_SIGHT_HALL_FROM")]
    # A rejected hall endpoint also advances X past the extra far row
    # before the 8-bit comparison with the band's stop offset.
    if (len(bounds) + 1) * 12 >= 256:
        raise ValueError("E1M1 room offsets no longer fit one byte")
    # Keep the hall last because its far box follows the ordinary rows.
    base = min(lo for lo, _ in bounds) // 256
    end = max(hi for _, hi in bounds) // 256 + 1
    if end - base >= 128:
        raise ValueError("E1M1 room band span too large")
    values["E1M1_SIGHT_BAND_BASE"] = (base * 256) & 0xFFFF
    values["E1M1_SIGHT_BAND_COUNT"] = end - base
    for band in range(base, end):
        active = [i for i, (lo, hi) in enumerate(bounds) if lo // 256 <= band <= hi // 256]
        first, stop = (active[0], active[-1] + 1) if active else (0, 0)
        values[f"E1M1_SIGHT_BAND_{band - base}"] = (12 * first << 8) | (12 * stop)
    return values


def _e1m1_sight(raw, meta, nodes, models, planes, padded):
    """Certify open-door rays and static first contacts against all Q3 hulls."""
    limits = {}

    def emit(name, box):
        for axis, lo, hi in zip("XYZ", *box, strict=True):
            limits[f"E1M1_SIGHT_{name}_{axis}_LO"] = lo & 0xFFFF
            limits[f"E1M1_SIGHT_{name}_{axis}_SPAN"] = hi - lo + 1

    def clear(rows, bounds, box, budget=(0, 0)):
        debt = cell_debts(nodes, bounds, rows, *box, moving_axes=(0, 1, 2))
        if (debt is None or debt[0] + budget[0] + 1 >= VISIT_LIMIT
                or debt[2] + budget[1] > meta["stackEntries"] - 4):
            raise ValueError("unproven E1M1 sight corridor")

    # The runtime requires the paired doors at their exact open translations.
    # All other movers keep their full swept intervals.
    opened = padded.copy()
    base = len(nodes) * 6
    if tuple(meta["exitMoverModels"][:2]) != (5, 6):
        raise ValueError("changed E1M1 paired door order")
    travel = (-768, 752)
    for slot, delta in enumerate(travel):
        limits[f"E1M1_SIGHT_DOOR_{slot}_Q4"] = (delta * 2) & 0xFFFF
    for ref, (normal, lo, hi) in planes.items():
        if ref & 6 != 6:
            continue
        offset = ref & 0x1FF8
        slot = raw[base + meta["exitPlaneTable"] + (offset - meta["exitPlaneFirst"]) // 8] // 4
        if slot < 2:
            d = unpack_from("<i", raw, base + offset + 4)[0] + normal[0] * travel[slot]
            if d not in (lo, hi):
                raise ValueError("changed E1M1 paired door travel")
            pad = 2 * sum(map(abs, normal))
            opened[ref] = normal, d - pad, d + pad
    hall = ((-3134, 3394, 80), (-2304, 5000, 256))
    clear(models, opened, hall)
    emit("OPEN", hall)

    def visit(i, box, goal):
        # Before the hit, every reachable path must be empty if the selected
        # plane is constrained to its front side. At contact require a unique
        # path to that split, with an empty front and the exact solid leaf.
        end = models[0]["nodeEnd"]
        if i >= end:
            if goal == "split" or i != (end if goal == "empty" else 0xFFFE):
                raise ValueError("unexpected E1M1 sight leaf")
            return 1, 0
        ref, front, back = nodes[i // 6]
        if ref == hit and goal != "solid":
            cost = visit(back, box, "solid") if goal == "split" else (0, 0)
            v, s = visit(front, box, "empty")
            return v + cost[0] + 1, max(s + 1, cost[1])
        normal, lo, hi = planes[ref]
        f, b = side_bounds((normal, lo, hi + 1), *box)
        if goal != "empty" and not (f or b):
            raise ValueError("ambiguous E1M1 contact")
        children = (front,) if f else (back,) if b else (front, back)
        paths = [visit(child, box, goal) for child in children]
        return 1 + sum(v for v, _ in paths), max(s for _, s in paths) + (len(paths) > 1)

    def expand(a, b):
        # At |delta| <= 8192 a Q12 step spans at most two Q3 units.
        # Cover the rounded split, interpolation and an adjacent step.
        return (tuple(min(x, y) - 4 for x, y in zip(a[0], b[0], strict=True)),
                tuple(max(x, y) + 4 for x, y in zip(a[1], b[1], strict=True)))

    for name, hit, normal, dist, origin, contact in (
        ("EAST", 0x61F8, [1, 0, 0], 2496, ((2944, 5952, -1664), (3071, 6079, -1537)),
         ((2496, 5600, -1536), (2499, 5999, -1345))),
        ("NORTH", 0x8160, [0, 1, 0], 10560, ((-512, 11008, 1152), (-385, 11135, 1279)),
         ((-768, 10560, 1088), (-641, 10563, 1151))),
        ("BEVEL", 0x4B60, [0, 16257, 2032], 140822300, ((-6720, 10496, 704), (-6017, 11007, 1023)),
         ((-5248, 8576, 576), (-5185, 8607, 623))),
    ):
        if planes.get(hit) != (normal, dist, dist) or not side_bounds(planes[hit], *origin)[0]:
            raise ValueError("changed E1M1 sight plane")
        tube = expand(origin, contact)
        a = visit(0, tube, "empty")
        b = visit(0, expand(contact, contact), "split")
        clear(models[1:], padded, tube, (a[0] + b[0], max(a[1], b[1])))
        emit(name + "_FROM", origin)
        emit(name + "_HIT", contact)
        limits[f"E1M1_SIGHT_{name}_REF"] = hit
    # Combat rays only need a clear prefix up to the actor or the current
    # short-stage boundary. Prove the convex corridor in two halves so a
    # single box need not include the adjacent stair and wall.
    origin = ((2304, 7936, -1200), (2943, 8447, -897))
    target = ((3072, 6144, -1700), (3967, 6711, -1281))
    middle = tuple(tuple((a + b) // 2 for a, b in zip(x, y, strict=True))
                   for x, y in zip(origin, target, strict=True))

    def envelope(box):
        # The Q12 endpoint can lose eight Q3 units plus one rounding unit.
        # Include another unit for flooring the midpoint of each bound.
        return tuple(v - 10 for v in box[0]), tuple(v + 10 for v in box[1])

    visits = stack = 0
    for start, end in ((origin, middle), (middle, target)):
        debt = cell_debts(nodes, padded, models, *envelope(start),
                          moving_axes=(0, 1, 2), second_box=envelope(end))
        if debt is None:
            raise ValueError("unproven E1M1 hall prefix")
        visits += debt[0]
        stack += debt[2]
    if visits + 1 >= VISIT_LIMIT or stack + 4 > meta["stackEntries"]:
        raise ValueError("E1M1 hall prefix exceeds trace budget")
    emit("HALL_FROM", origin)
    emit("HALL_TO", target)

    return limits
