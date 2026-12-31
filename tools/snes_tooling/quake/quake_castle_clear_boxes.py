"""Certify broad Q3 sight corridors through E1M2's complete mover chain."""
from hashlib import sha256
from itertools import product
import json
from struct import iter_unpack, unpack_from

from snes_tooling.quake.quake_point_tail_certificate import _inline_tail, cell_debts


def _check_space(hull, nodes, planes):
    """Only unused third coefficients may hold the inline checks."""
    third = 8 * (nodes + planes)
    if len(hull) != third + 2*planes or any(hull[third:]):
        raise ValueError("castle point hull has live third coefficients")
    for reference, _, _, live in iter_unpack("<4H", hull[:8*nodes]):
        tag = reference >> 13
        if tag == 6 or (tag == 7 and (live >> 13) > 5):
            raise ValueError("castle point hull reads third coefficients")


def _contains(box, point):
    return all(a <= p <= b for a, p, b in zip(box[0], point, box[1], strict=True))


def _grow(center, clear, scale=1):
    low = tuple(x - r * scale for x, r in zip(center, (128, 128, 256), strict=True))
    high = tuple(2 * x - y for x, y in zip(center, low, strict=True))
    if not clear(low, high):
        return None
    for step in (1024 * scale, 512 * scale, 256 * scale):
        changed = True
        while changed:
            changed = False
            for axis, direction in ((1, -1), (0, 1), (1, 1), (0, -1), (2, 1), (2, -1)):
                start, end = list(low), list(high)
                side = end if direction > 0 else start
                side[axis] += direction * step
                limit = (4096 if axis == 2 else 8192) * scale
                if abs(side[axis] - center[axis]) <= limit and clear(start, end):
                    low, high = tuple(start), tuple(end)
                    changed = True
    return low, high


def _select(centers, candidates, limit, scale=1):
    # Rank by the number of additional synthetic sight lines covered, using
    # every authored spawn and a uniform local 3D grid independent of difficulty.
    offsets = [
        (1024 * scale * i, 1024 * scale * j, 256 * scale * k)
        for i, j, k in product(range(-5, 6), range(-5, 6), range(-3, 4))
    ]
    scores = {}
    for box in dict.fromkeys(candidates):
        if any(other != box and all(_contains(other, p) for p in box) for other in candidates):
            continue
        scores[box] = {(center, delta) for center in centers if _contains(box, center)
                       for delta in offsets if _contains(box, tuple(x+d for x, d in zip(center, delta, strict=True)))}
    for _ in range(min(limit, len(scores))):
        best = max(scores, key=lambda box: len(scores[box]))
        covered = scores.pop(best)
        if not covered:
            break
        yield best
        for rays in scores.values():
            rays.difference_update(covered)


def _biased_limits(low, high):
    # The trace sorts its endpoints after reversing signed order; check Y, X, Z.
    return tuple((value ^ 0x7fff) & 0xffff
                 for axis in (1, 0, 2) for value in (high[axis], low[axis]))


def _spawn_centers(data, constants, scale=1):
    words = constants["QC_GRUNT_INIT_WORDS"]
    fields = unpack_from(f"<{words}H", (data / "QuakeBSPQuakeCGruntFields.bin").read_bytes())
    origin = fields.index(constants["QC_FIELD_ORIGIN"])
    if fields[origin:origin+3] != tuple(range(fields[origin], fields[origin]+6, 2)):
        raise ValueError("expected contiguous actor origin fields")
    edicts = (data / "QuakeBSPQuakeCEdicts.bin").read_bytes()
    centers = []
    for i in range(constants["QC_GRUNT_COUNT"]):
        offset = constants["QC_GRUNT"] + 2*(i*(words+1) + 1 + origin)
        x, y, z = unpack_from("<3h", edicts, offset)
        centers.append((x * scale, y * scale, (z + 22 * 8) * scale))
    return centers


def _prefix_axis(start, end, cap):
    """Bound a Q12 prefix between two half-open ranges, including one split step."""
    first, stop = (v * 8 for v in start)
    last, limit = (v * 8 for v in end)
    if not (-16384 <= first < stop <= 16384 and -16384 <= last < limit <= 16384):
        raise ValueError("shot prefix endpoints must fit signed Q3 coordinates")
    # The extrema are at the origin or cap. Round away from the segment.
    low = first + min(0, (last - first) * cap // 4096)
    high = stop - 1 - min(0, (stop - limit) * cap // 4096)
    return (first, stop, last, limit), (low - 8, high + 8)


def _doorway_prefix(clear, group_debts):
    """Bound X and Z statically, then let the CPU clip each shot to the clear Y range."""
    cap = 640  # Five thirty-seconds of the segment, in Q12.
    # Aim across the west wall. Shots running along the hall can outlive
    # the prefix and spend more on a retry than the early skip saves.
    x, xb = _prefix_axis((-832, -720), (-2048, -1280), cap)
    y = (-192 * 8, 78 * 8, -16384, 78 * 8)
    # The low doorway lets steep shots approach a moving brush sooner.
    # Prove both heights across every mover pose, including one split step.
    rows = []
    for floor, end_floor, stop_y in ((-128, -192, -202), (-120, -144, -221)):
        z, zb = _prefix_axis((floor, -96), (end_floor, 48), cap)
        low = (xb[0], stop_y * 8 - 8, zb[0])
        high = (xb[1], y[1] - 1 + 8, zb[1])
        if not clear(low, high, first=2368):
            return []
        rows.append((*z, stop_y * 8))
    broad, level = rows
    # Later intervals can leave the prefix. Reserve the split costs of
    # the two outer groups over the entire ray. Their ordinary checks
    # still charge a path and check stack space on every later visit.
    low = tuple(min(axis[0], axis[2]) for axis in (x, y, broad))
    high = tuple(max(axis[1], axis[3]) - 1 for axis in (x, y, broad))
    first = 2368
    for start, end in ((0, 7), (26, 35)):
        debt = group_debts(start, end, low, high)
        if debt is None:
            return []
        first += debt[0] - debt[1]
    if first >= 4096:
        return []
    fields = (*x, *y, *broad, level[0], level[2], level[4], cap, first)
    names = ("X0", "X0_END", "X1", "X1_END", "Y0", "Y0_END", "Y1", "Y1_END",
             "Z0", "Z0_END", "Z1", "Z1_END", "STOP", "LEVEL_Z0", "LEVEL_Z1",
             "LEVEL_STOP", "CAP", "DEBT")
    return [f"DOORWAY_{name} = ${v & 0xffff:04X}" for name, v in zip(names, fields, strict=True)]


def _shot_prefixes(clear):
    """Prove short intervals over the western courtyard and below the eastern doors."""
    lines = [".macro E1M2_SHOT_PREFIXES"]
    for cap, x0, x1, y0, y1, z0, z1 in (
        (2048, (768, 2048), (224, 2048), (1280, 2048), (-768, 2048), (-2048, -160), (-2048, -160)),
        (2560, (768, 2048), (704, 2048), (1280, 2048), (-768, 2048), (-256, -48), (-256, -48)),
        (1024, (-1328, -1120), (-1328, 384), (-2048, -704), (-2048, 1024), (32, 2048), (32, 2048)),
        # From the western balcony toward the courtyard, only the first
        # half is clear. Rays along the balcony need the full visit budget
        # for later intervals, so exclude them before charging the prefix.
        (2048, (-1312, -864), (-1312, -864), (-832, -512), (-256, -32), (48, 80), (-112, 96)),
    ):
        x, xb = _prefix_axis(x0, x1, cap)
        y, yb = _prefix_axis(y0, y1, cap)
        z, zb = _prefix_axis(z0, z1, cap)
        if clear(*zip(xb, yb, zb, strict=True)):
            if z0 == z1:
                z = _biased_limits((0, 0, z[0]), (0, 0, z[1] - 1))[-2:]
            args = (cap, *x, *y, *z)
            lines.append("        E1M2_SHOT_PREFIX " + ", ".join(f"${v & 0xffff:04X}" for v in args))
    lines.append(".endmacro")
    return lines


def _emit_boxes(data, constants, movers, *, stem, fraction, limit, check_space_file=None):
    meta = json.loads((data / f"{stem}.json").read_bytes())
    raw = (data / f"{stem}.bin").read_bytes()
    if meta["positionFractionBits"] != fraction or sha256(raw).hexdigest() != meta["sha256"]:
        raise ValueError(f"expected the checked Q{fraction} hull for {stem}")
    if check_space_file:
        _check_space((data / check_space_file).read_bytes(), meta["nodes"], meta["planes"])
    tail = _inline_tail(raw, meta, movers, fraction)
    scale = 1 << (fraction - 3)

    def clear(low, high, *, clip_paths=False, first=2048):
        if min(low) < -32768 or max(high) > 32767:
            return False
        debt = cell_debts(*tail, low, high, moving_axes=(0, 1, 2), clip_paths=clip_paths)
        return debt is not None and debt[0] <= first and debt[1] <= 128 and debt[2] <= 64

    centers = _spawn_centers(data, constants, scale=scale)
    candidates = [box for center in centers if (box := _grow(center, clear, scale=scale))]
    boxes = []
    if fraction == 3:
        # Long lines of sight below the eastern doors can cross multiple
        # spawn neighborhoods. Verify both whole volumes for all poses.
        for xmax, zmax in ((2048, -160), (1280, -151)):
            low = (656 * 8, -736 * 8, -2048 * 8)
            high = (xmax * 8 - 1, 2048 * 8 - 1, zmax * 8 - 1)
            if clear(low, high, clip_paths=True):
                boxes.append((low, high))
    boxes = boxes[:limit]
    boxes.extend(_select(centers, candidates, limit - len(boxes), scale=scale))
    lines = []
    for low, high in boxes:
        lines.append("        E1M2_CLEAR_BOX " + ", ".join(f"${v:04X}" for v in _biased_limits(low, high)))
    if fraction == 3 and boxes:
        from functools import partial
        from snes_tooling.quake.quake_playable_walk_hull import _e1m2_group_debts

        lines.extend(_shot_prefixes(clear))
        lines.extend(_doorway_prefix(clear, partial(_e1m2_group_debts, *tail)))
    return "".join(line + "\n" for line in lines).encode("ascii")


def castle_clear_boxes(data, constants, movers, limit=20):
    return _emit_boxes(
        data, constants, movers,
        stem="QuakeBSPShotHull", fraction=3, limit=limit, check_space_file="PlayableShotHull.bin",
    )


def castle_walk_clear_boxes(data, constants, movers, limit=18):
    return _emit_boxes(
        data, constants, movers,
        stem="QuakeBSPWalkHull", fraction=4, limit=limit, check_space_file="PlayableWalkHull.bin",
    )
