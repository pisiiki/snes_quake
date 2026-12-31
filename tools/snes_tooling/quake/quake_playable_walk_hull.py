"""Stage inline static axial thresholds for playable walk hulls."""

from hashlib import sha256
import json
from itertools import accumulate, product
from math import floor
from pathlib import Path
from struct import iter_unpack, pack, pack_into, unpack_from
from sys import version_info
from tempfile import TemporaryDirectory

from snes_tooling.quake.quake_capture_cache import CaptureCache, code_identity
from snes_tooling.quake.quake_playable_footing import build_e1m1_footing
from snes_tooling.quake.quake_include_scalars import integer_definitions
from snes_tooling.quake.quake_point_tail_certificate import (
    _clip_branch, build_e1m2_tail, build_table as point_tail_table, build_walk_tail,
    e1m1_actor_rooms, pack_column_masks,
)
from snes_tooling.quake.quake_walk_floor_certificate import build_floor_table
from snes_tooling.quake.quake_hull_format import (
    AXIAL_MOVER_FLAG, E1M1_EXIT_MOVER_AXES, E1M1_EXIT_MOVER_SWEEPS, ENTRANCE_POINT_TERMINAL,
    EXIT_MOVER_OWNER, EXIT_MOVER_TRANSLATION_BOUND, EXIT_POINT_TERMINALS,
    MOVER_TRANSLATION_BOUND, ORDINARY_SHOOT_TRIGGER_MODEL, SECRET_MODELS,
    SECRET_SELECTOR_BASE, SECRET_SHOOT_TRIGGER_MODEL, SECRET_TERMINAL_BASE, secret_axis_translation_bounds,
    static_plane_offset,
)
from snes_tooling.quake.quake_mover_lanes import collision_lanes
from snes_tooling.workspace import Workspace, primary_checkout

INLINE_WALK_MAPS = ("start", "e1m1", "e1m2", "e1m3")
COMPACT_POINT_MAPS = ("e1m4",)
MOVING_AXIAL_NODE = 0xC000
STATIC_HULL_MOVING_AXIAL_NODE = 0xE000
EXIT_TAIL_GUARD = 0xFFF8
POINT_MOVER_TAIL_GUARD = 0xFFF0

E1M1_HULL_INPUTS = (
    "QuakeBSPWalkHull.bin", "QuakeBSPWalkHull.json",
    "QuakeBSPShotHull.bin", "QuakeBSPShotHull.json",
    "QuakeBSPQuakeCGameplay.json", "QuakeBSPMetadata.json", "QuakeBSPBrushAssets.i",
    "QuakeBSPQuakeCEdicts.bin", "QuakeBSPQuakeCGruntFields.bin",
)
E1M1_HULL_OUTPUTS = frozenset((
    "PlayableWalkHull.bin", "PlayableWalkHull.i", "PlayableWalkMovingRanks.bin", "PlayableWalkTail.bin",
    "PlayableGruntFloor.bin",
    "PlayableShotHull.bin", "PlayableShotMoverBoxes.bin", "PlayableShotMovingRanks.bin",
    "PlayableShotObliqueBounds.bin", "PlayableShotPair.bin", "PlayableShotResume.bin",
    "PlayableShotSupport.bin", "PlayableShotTailMask.bin",
))


def _exit_tail_bounds(payload, meta, plane_start):
    """Bound every packed solid path by its axial XY constraints and mover travel."""
    ranges = {row["model"]: row for row in meta["modelRanges"]}
    boxes = []
    scale = 1 << meta["positionFractionBits"]
    for model, (axis, delta_min, delta_max) in E1M1_EXIT_MOVER_SWEEPS.items():
        row = ranges[model]
        sequence = meta["modelIds"]
        pos = sequence.index(model)
        following = sequence[pos + 1:pos + 2]
        empty = ranges[following[0]]["root"] if following else 0xFFFF
        solid = (EXIT_POINT_TERMINALS[model] & 0xFFFF
                 if meta["positionFractionBits"] == 3 else 0xFFFE)
        pending = [(row["root"], (-32768, -32768), (32767, 32767))]
        minimum, maximum = [32768, 32768], [-32769, -32769]
        while pending:
            node, low, high = pending.pop()
            if node == empty or any(a > b for a, b in zip(low, high, strict=True)):
                continue
            if node == solid:
                for coordinate in range(2):
                    minimum[coordinate] = min(minimum[coordinate], low[coordinate])
                    maximum[coordinate] = max(maximum[coordinate], high[coordinate])
                continue
            if not row["nodeBegin"] <= node < row["nodeEnd"] or node % 6:
                raise ValueError("exit hull bound encountered an invalid node")
            reference, front, back = unpack_from("<3H", payload, node)
            tag = reference >> 13
            front_low, back_high = list(low), list(high)
            if tag in (3, 4):
                distance, = unpack_from("<i", payload, plane_start + (reference & 0x1FF8) + 4)
                front_low[tag - 3] = max(front_low[tag - 3], distance)
                back_high[tag - 3] = min(back_high[tag - 3], distance - 1)
            pending.extend(((front, tuple(front_low), high), (back, low, tuple(back_high))))
        # The four vertical relay lamps use bevels for every horizontal point
        # plane. Their padded stock model bounds still limit the solid region.
        if "pointBoundsXY" in row and -32768 in minimum:
            lower, upper = row["pointBoundsXY"]
            minimum = [max(a, b) for a, b in zip(minimum, lower, strict=True)]
            maximum = [min(a, b) for a, b in zip(maximum, upper, strict=True)]
        if minimum[1] in (-32768, 32768):
            raise ValueError("packed exit mover must have a finite lower Y bound")
        if axis < 2 and minimum[axis] > -32768:
            minimum[axis] = max(-32768, minimum[axis] + delta_min * scale)
        if axis < 2 and maximum[axis] < 32767:
            maximum[axis] = min(32767, maximum[axis] + delta_max * scale)
        boxes.append((minimum, maximum))
    bounds = bytearray()
    step = 128 * scale
    for raw in range(0, 65536, step):
        y = raw if raw < 32768 else raw - 65536
        low_x, high_x = 32767, -32768
        for minimum, maximum in boxes:
            if minimum[1] <= y + step - 1 and maximum[1] >= y:
                low_x = min(low_x, minimum[0])
                high_x = max(high_x, maximum[0])
        bounds.extend(pack("<2H", (low_x & 0xFFFF) ^ 0x7FFF, (high_x & 0xFFFF) ^ 0x7FFF))
    return min(low[1] for low, _ in boxes), ranges[next(iter(E1M1_EXIT_MOVER_AXES))]["root"], bytes(bounds)


def _secret_tail_bounds(payload, meta, plane_start, secret_doors):
    """Prove whole-ray misses and bound omitted visits for the axial tail."""
    bits = meta["positionFractionBits"]
    models = SECRET_MODELS
    if bits == 3:
        models += (SECRET_SHOOT_TRIGGER_MODEL, ORDINARY_SHOOT_TRIGGER_MODEL)
    rows = meta["modelRanges"][-len(models):]
    if (tuple(row["model"] for row in rows) != models
            or tuple(door["inlineModel"] for door in secret_doors) != SECRET_MODELS):
        raise ValueError("secret trace tail and mover data disagree")
    travel = {door["inlineModel"]: door["legs"] for door in secret_doors}
    boxes = []
    for index, row in enumerate(rows):
        legs = travel.get(row["model"], ())
        miss = rows[index + 1]["root"] if index + 1 < len(rows) else 0xFFFF
        hit = (SECRET_TERMINAL_BASE - index) & 0xFFFF if bits == 3 else 0xFFFE
        node = row["root"]
        if row["nodeEnd"] - row["nodeBegin"] != 6 * 6:
            raise ValueError("secret trace tail requires a six-node brush")
        lower, upper = [-32768] * 3, [32767] * 3
        planes = []
        for _ in range(6):
            if node % 6 or not row["nodeBegin"] <= node < row["nodeEnd"]:
                raise ValueError("secret trace tail continuation escaped its brush")
            reference, front, back = unpack_from("<3H", payload, node)
            axis = (reference >> 13) - 3
            moving = index < len(SECRET_MODELS) and axis < 2
            if not 0 <= axis < 3 or reference & 7 != (EXIT_MOVER_OWNER if moving else 0):
                raise ValueError("secret trace tail requires authored axial planes")
            if (front == miss) == (back == miss):
                raise ValueError("secret trace tail must have one miss child")
            plane = reference & 0x1FF8
            if not row["planeBegin"] <= plane < row["planeEnd"]:
                raise ValueError("secret trace tail plane escaped its brush")
            selector = plane_start + meta["exitPlaneTable"] + (plane - meta["exitPlaneFirst"]) // 8
            expected = SECRET_SELECTOR_BASE + 2 * index + axis if moving else 255
            if not 0 <= selector < len(payload) or payload[selector] != expected:
                raise ValueError("secret trace tail plane selects an unexpected mover")
            distance, = unpack_from("<i", payload, plane_start + plane + 4)
            low, high = secret_axis_translation_bounds(legs, axis, bits)
            lo, hi = distance + low, distance + high
            if not -32768 <= lo <= hi <= 32767:
                raise ValueError("secret trace tail threshold does not fit a signed word")
            continuing_front = back == miss
            planes.append((axis, lo, hi, continuing_front))
            if continuing_front:
                lower[axis] = max(lower[axis], lo)
            else:
                upper[axis] = min(upper[axis], hi - 1)
            node = front if continuing_front else back
        if node != hit:
            raise ValueError("secret trace tail has an unexpected hit leaf")
        boxes.append((lower, upper, planes))

    table = bytearray()
    first_debt = more_debt = 0
    band = 256 << bits
    for raw_y in range(0, 65536, band):
        y0 = raw_y if raw_y < 32768 else raw_y - 65536
        y1 = y0 + band - 1
        active = [(lo[0], hi[0]) for lo, hi, _ in boxes if lo[1] <= y1 and y0 <= hi[1]]
        x0 = min((lo for lo, _ in active), default=32767)
        x1 = max((hi for _, hi in active), default=-32768)
        table.extend(pack("<2H", (x0 & 0xFFFF) ^ 0x7FFF, (x1 & 0xFFFF) ^ 0x7FFF))
        for xlo, xhi in ((-32768, x0 - 1), (x1 + 1, 32767)):
            if xlo > xhi:
                continue
            domain_lo, domain_hi = (xlo, y0, -32768), (xhi, y1, 32767)
            work = splits = per_entry = 0
            for _, _, planes in boxes:
                preceding_splits = 0
                for depth, (axis, lo, hi, continuing_front) in enumerate(planes, 1):
                    if (continuing_front and domain_hi[axis] < lo
                            or not continuing_front and domain_lo[axis] >= hi):
                        break
                    if domain_lo[axis] < hi and domain_hi[axis] >= lo:
                        preceding_splits += 1
                else:
                    raise ValueError("secret trace tail certificate lacks a rejecting plane")
                # Each fixed split point belongs to at most one of the ray's
                # disjoint (lo, hi] intervals, even across repeated entries.
                work += depth * (1 + splits)
                per_entry += depth
                splits += preceding_splits
            # The shortcut retains one EMPTY visit for each entry.
            first_debt = max(first_debt, work + splits)
            more_debt = max(more_debt, per_entry)
    return bytes(table), first_debt, more_debt, 6 * len(models)


def derive_inline_walk_hull(payload, meta, *, shot_size=None, compact_point=False,
                            secret_doors=None, point_mover_tail=False, live_exit_axial=True):
    nodes, planes = meta["nodes"], meta["planes"]
    plane_start = nodes * 6
    third_start = plane_start + planes * 8
    moving = (meta["schema"] in ("quake-e1m1-walk-hull-v1", "quake-e1m1-shot-hull-v1")
              and meta.get("entranceOwnerMask") == 6)
    static_fraction = {"quake-basic-walk-hull-v1": 4, "quake-basic-shot-hull-v1": 3}
    static = (meta["schema"] in static_fraction
              and meta["positionFractionBits"] == static_fraction[meta["schema"]]
              and meta.get("moverPolicy") == "authored-static"
              and meta.get("thirdCoefficientOffset") == third_start)
    exit_movers = meta.get("exitMoverModels", [])
    axial_movers = meta.get("axialMoverModels", [])
    moving_bevels = {offset for offset, _, _ in meta.get("movingBevelPlanes", [])}
    exit_first = meta.get("exitPlaneFirst", planes * 8)
    if exit_movers and (not moving or tuple(exit_movers) != tuple(E1M1_EXIT_MOVER_AXES)
                        or not 0 <= exit_first < planes * 8 or exit_first % 8
                        or meta.get("exitPlaneTable") != planes * 8):
        raise ValueError("inline walk hull requires the stock E1M1 exit mover selectors")
    if point_mover_tail and not (exit_movers and secret_doors
                                 and meta["schema"] == "quake-e1m1-shot-hull-v1"):
        raise ValueError("point mover tail requires the authored Q3 E1M1 mover hull")
    selector_bytes = (planes * 8 - exit_first) // 8 + 1 if exit_movers else 0
    if (not (moving or static)
            or not 0 < nodes * 8 < 0x8000
            or not 0 < planes <= (2048 if static else 1024)
            or len(payload) != third_start + (planes * 2 if static else selector_bytes)
            or len(payload) != meta["bytes"]
            or sha256(payload).hexdigest() != meta["sha256"]):
        raise ValueError("inline walk hull requires a checked source hull")
    if compact_point and (not static or meta["positionFractionBits"] != 3 or exit_movers):
        raise ValueError("compact point hull needs basic Q3 geometry")

    raw_nodes = tuple(iter_unpack("<3H", payload[:plane_start]))
    if compact_point:
        # Only axial traversals read the immediate threshold at offset six.
        offsets = tuple(accumulate((8 if 3 <= ref >> 13 <= 5 else 6 for ref, _, _ in raw_nodes),
                                   initial=0))
    else:
        offsets = range(0, (nodes+1)*8, 8)

    terminals = {0xfffe, 0xffff}
    if meta["schema"] == "quake-basic-shot-hull-v1":
        for model in meta.get("pointTargetModels", ()):
            if model not in meta["inlineModels"] or not 2 < model < 0x8000:
                raise ValueError("point target must identify a distinct inline model")
            terminals.add(-model & 0xffff)
    if meta["schema"] == "quake-e1m1-shot-hull-v1":
        terminals.update((SECRET_TERMINAL_BASE - index) & 0xffff for index in range(len(SECRET_MODELS) + 2))
        terminals.update(EXIT_POINT_TERMINALS.get(model, ENTRANCE_POINT_TERMINAL.get(model, -model)) & 0xffff
                         for model in meta["modelIds"] if model)

    def offset(child):
        if child in terminals:
            return child
        index, remainder = divmod(child, 6)
        if not 0 <= index < nodes or remainder:
            raise ValueError("inline walk hull child is outside its node table")
        return offsets[index]

    root = offset(meta["roots"][0])
    if root >= 0x8000:
        raise ValueError("inline walk hull requires a node root")
    records = bytearray()
    exit_axial_fields = {}
    secret_axes = 2 * len(SECRET_MODELS)
    other_plane_users = set()
    oblique_bound = (moving and bool(exit_movers)) or (static and bool(axial_movers))
    translation_limit = max(EXIT_MOVER_TRANSLATION_BOUND, MOVER_TRANSLATION_BOUND) * (1 << meta["positionFractionBits"])
    for reference, front, back in raw_nodes:
        if exit_movers and reference in (EXIT_TAIL_GUARD, POINT_MOVER_TAIL_GUARD):
            raise ValueError("exit tail guard conflicts with a packed hull plane")
        tag = reference >> 13
        plane = static_plane_offset(reference) if static else reference & 0x1ff8
        owner = reference & (AXIAL_MOVER_FLAG if static else 7)
        if exit_movers and (owner != EXIT_MOVER_OWNER or tag < 3):
            other_plane_users.add(plane)
        if static and owner == AXIAL_MOVER_FLAG and axial_movers:
            if tag < 3:
                if plane not in moving_bevels:
                    raise ValueError("static hull has an invalid moving bevel reference")
            else:
                mover, = unpack_from("<H", payload, plane_start + plane)
                if not 1 <= mover <= meta.get("axialMoverOffsetCount", len(axial_movers)) or not 3 <= tag <= 5:
                    raise ValueError("static hull has an invalid axial mover reference")
        elif owner == EXIT_MOVER_OWNER and exit_movers and exit_first <= plane < planes * 8:
            selector = payload[third_start + (plane - exit_first) // 8]
            secret_xy = (SECRET_SELECTOR_BASE <= selector < SECRET_SELECTOR_BASE + secret_axes
                         and tag == 3 + (selector & 1))
            if not secret_xy and (selector // 4 >= len(exit_movers) or selector % 4 not in ((0,) if tag >= 3 else (1, 2))):
                raise ValueError("inline walk hull has an invalid exit translation selector")
            if tag >= 3:
                if tag > 5:
                    raise ValueError("exit axial selector must have a static axis tag")
                live_word = (selector - SECRET_SELECTOR_BASE if secret_xy
                             else secret_axes + selector // 4)
                fields = (2 * live_word, 2 * (tag - 3))
                if exit_axial_fields.setdefault(plane, fields) != fields:
                    raise ValueError("exit axial plane has conflicting live displacement fields")
        elif plane >= planes * 8 or (static and (owner or tag == 7)) or (moving and owner not in (0, 2, 4)):
            raise ValueError("inline walk hull encountered an invalid plane reference")
        if oblique_bound and static and tag == 6:
            oblique_bound = False
        if oblique_bound and tag < 3:
            a, b, distance = unpack_from("<hhi", payload, plane_start + plane)
            l1 = abs(a) + abs(b)
            # One owned translation can change an axis by this raw coordinate bound.
            oblique_bound = l1 <= 0x6000 and (
                l1 * (32768 + translation_limit) + abs(distance) < 2**31
            )
        threshold = 0
        if static and owner == AXIAL_MOVER_FLAG and tag >= 3:
            threshold, reference = reference, STATIC_HULL_MOVING_AXIAL_NODE
        elif exit_movers and (tag >= 6 or 3 <= tag <= 5 and owner):
            # Route moving axial nodes through the cold decoder. Static axial
            # nodes can then branch on the tag without testing ownership.
            threshold = reference
            reference = MOVING_AXIAL_NODE
        elif 3 <= tag <= 5 and not owner:
            distance, = unpack_from("<i", payload, plane_start + plane + 4)
            if not -32768 <= distance <= 32767:
                raise ValueError("inline hull axial distance exceeds a signed word")
            threshold = (distance & 0xffff) ^ 0x7fff
        records.extend(pack("<3H", reference, offset(front), offset(back)))
        if not compact_point or 3 <= tag <= 5:
            records.extend(pack("<H", threshold))
    extras = {}
    trailing = b""
    if exit_movers:
        lower, original, bounds = _exit_tail_bounds(payload, meta, plane_start)
        guard = offset(original)
        if not -32768 < lower <= 32767 or len(records) >= 0x8000:
            raise ValueError("exit tail guard exceeds the inline hull range")
        clone = len(records)
        records.extend(records[guard:guard + 8])
        tail = next((offset(row["root"]) for row in meta["modelRanges"] if row["model"] == SECRET_MODELS[0]), 0xffff)
        records[guard:guard + 8] = pack("<4H", EXIT_TAIL_GUARD, clone, tail, (lower & 0xFFFF) ^ 0x7FFF)
        if point_mover_tail:
            first_mover = meta["modelRanges"][1]
            if first_mover["model"] != 3 or len(records) >= 0x8000:
                raise ValueError("point mover tail has no valid first brush entry")
            entry = offset(first_mover["root"])
            clone = len(records)
            records.extend(records[entry:entry + 8])
            records[entry:entry + 8] = pack("<4H", POINT_MOVER_TAIL_GUARD, clone, 0xFFFF, 0)
            extras["PLAYABLE_WALK_HULL_MOVER_TAIL_GUARD"] = POINT_MOVER_TAIL_GUARD
        extras.update(PLAYABLE_WALK_HULL_EXIT_GUARD=EXIT_TAIL_GUARD,
                      PLAYABLE_WALK_HULL_EXIT_BOUNDS=len(records) + len(payload) - plane_start)
        trailing = bounds
        if meta["positionFractionBits"] == 3:
            extras["PLAYABLE_WALK_HULL_FOOT_FRACTION"] = extras["PLAYABLE_WALK_HULL_EXIT_BOUNDS"] + len(bounds)
            trailing += b"".join(pack("<H", i * 4096 // 288) for i in range(288))
        if secret_doors is not None:
            bounds, first, more, stack = _secret_tail_bounds(payload, meta, plane_start, secret_doors)
            extras.update(PLAYABLE_WALK_HULL_SECRET_BOUNDS=len(records) + len(payload) - plane_start + len(trailing),
                          PLAYABLE_WALK_HULL_SECRET_FIRST_DEBT=first,
                          PLAYABLE_WALK_HULL_SECRET_MORE_DEBT=more,
                          PLAYABLE_WALK_HULL_SECRET_STACK_ENTRIES=stack)
            trailing += bounds
    plane_data = payload[plane_start:]
    if exit_movers and live_exit_axial:
        if not exit_axial_fields or other_plane_users.intersection(exit_axial_fields):
            raise ValueError("exit axial selector shares a plane with a coefficient reader")
        plane_data = bytearray(plane_data)
        for plane, fields in exit_axial_fields.items():
            if plane_data[plane:plane + 4] != b"\0" * 4:
                raise ValueError("exit axial selector requires unused coefficient words")
            pack_into("<HH", plane_data, plane, *fields)
        extras["PLAYABLE_WALK_HULL_LIVE_EXIT_AXIAL"] = secret_axes
    derived = bytes(records) + plane_data + trailing
    third = len(records) + planes * 8
    constants = dict(PLAYABLE_WALK_HULL_ROOT=root, PLAYABLE_WALK_HULL_PLANES=len(records),
                     PLAYABLE_WALK_HULL_THIRD=third, PLAYABLE_WALK_HULL_BYTES=len(derived))
    constants.update(extras)
    if oblique_bound:
        constants["PLAYABLE_WALK_HULL_OBLIQUE_BOUND"] = 1
    if len(derived) > 0x8000:
        # Keep the node/plane hot path in its halfbank. The shot hull's
        # spare space can hold the walk-only third coefficients.
        if moving or shot_size is None or third > 0x8000 or shot_size + len(derived) - third > 0x8000:
            raise ValueError("inline walk hull cannot fit the walk and shot halfbanks")
        constants["PLAYABLE_WALK_HULL_SPLIT_THIRD"] = 1
    return derived, constants


def _tag_e1m1_mover_cache(packed, plane_start):
    """Deduplicate unranked axial planes in each 64-byte live threshold cache."""
    # The CPU decodes Z, X and Y from the slot ranges. Moving entrance
    # references 6 and 7 use the alternate Z and X axes, respectively.
    slots = {2: iter(range(0, 40, 2)), 0: iter(range(40, 52, 2)), 1: iter(range(52, 64, 2))}
    offsets = {}
    for node in range(0, plane_start, 8):
        tag, _, _, reference = unpack_from("<4H", packed, node)
        if tag != MOVING_AXIAL_NODE:
            continue
        if reference not in offsets:
            kind = reference >> 13
            if kind < 3 or reference & 1:
                raise ValueError("invalid unranked moving axial reference")
            axis = (0, 1, 2, 2, 0)[kind - 3]
            offset = next(slots[axis], None)
            if offset is None:
                raise ValueError("E1M1 moving plane cache exceeds its axis allocation")
            offsets[reference] = offset
        pack_into("<H", packed, node, MOVING_AXIAL_NODE + offsets[reference])


def inline_e1m1_moving_ranks(payload, constants, *, fraction_bits):
    """Bind exact live exit axial ranks to unused packed node tag bits."""
    plane_start = constants["PLAYABLE_WALK_HULL_PLANES"]
    if plane_start % 8 or not constants.get("PLAYABLE_WALK_HULL_EXIT_GUARD"):
        raise ValueError("moving ranks require a packed E1M1 hull")
    bound = max(EXIT_MOVER_TRANSLATION_BOUND, MOVER_TRANSLATION_BOUND) << fraction_bits
    # The two platforms and hydraulic door temporarily publish candidate
    # offsets during nested Q4 rider sweeps. Keep their original decoder.
    optional_live_slots = range(0, 64, 2)
    temporary_slots = (44, 46, 48)
    nodes = []
    plane_offsets = {}
    for node, (tag, _, _, reference) in enumerate(iter_unpack("<4H", payload[:plane_start])):
        if fraction_bits == 4 and node * 8 < constants["PLAYABLE_WALK_HULL_AXIS_COLD_END"]:
            if tag & 0x8000 and tag not in (MOVING_AXIAL_NODE, EXIT_TAIL_GUARD):
                raise ValueError("unrecognized E1M1 walk cold node tag")
        if tag != MOVING_AXIAL_NODE or reference & 7 != EXIT_MOVER_OWNER:
            continue
        plane = plane_start + (reference & 0x1ff8)
        slot, axis, distance = unpack_from("<HHi", payload, plane)
        if (slot not in optional_live_slots or axis not in (0, 2, 4)
                or reference >> 13 != 3 + axis // 2 or not -32768 + bound <= distance <= 32767 - bound):
            raise ValueError("invalid E1M1 moving axial rank")
        if slot not in temporary_slots:
            nodes.append((node, slot, axis, distance))
            plane_offsets.setdefault((slot, distance), reference & 0x1ff8)
    keys = sorted(plane_offsets)
    if not 0 < len(keys) <= 64:
        raise ValueError("E1M1 moving axial ranks exceed the WRAM allocation")
    ids = {key: index * 2 for index, key in enumerate(keys)}
    packed = bytearray(payload)
    for node, slot, axis, distance in nodes:
        tag = 0xc100 + axis * 128 + ids[slot, distance]
        pack_into("<H", packed, node * 8, tag)
    _tag_e1m1_mover_cache(packed, plane_start)
    if fraction_bits == 4:
        # Reuse the original plane's slot and base at refresh time.
        rows = b"".join(pack("<H", plane_offsets[key]) for key in keys)
        return bytes(packed), rows
    rows = b"".join(pack("<H", slot) for slot, _ in keys)
    rows += b"".join(pack("<h", distance) for _, distance in keys)
    return bytes(packed), rows


def _order_e1m1_inline_nodes(payload, constants, order, *, require_exit_guard=True):
    plane_start = constants["PLAYABLE_WALK_HULL_PLANES"]
    if (not 0 < plane_start < 0x8000 or plane_start % 8
            or (require_exit_guard and "PLAYABLE_WALK_HULL_EXIT_GUARD" not in constants)):
        raise ValueError("axis ranges require an inline E1M1 exit hull")
    groups = {axis: [] for axis in order}
    for offset in range(0, plane_start, 8):
        tag, front, back, threshold = unpack_from("<4H", payload, offset)
        axis = tag >> 13
        group = axis if axis in groups and not tag & 7 else None
        groups[group].append((offset, tag, front, back, threshold))
    if not all(groups.values()):
        raise ValueError("E1M1 inline hull is missing a dispatch group")
    ordered = [row for group in groups.values() for row in group]
    offsets = {row[0]: 8 * index for index, row in enumerate(ordered)}
    ends = dict(zip(order, accumulate(8 * len(group) for group in groups.values()), strict=True))

    def retarget(node):
        if node >= 0x8000:
            return node
        if node not in offsets:
            raise ValueError("E1M1 inline hull child is not a node")
        return offsets[node]

    # Guard and mover tags and both guard children follow the same rules as
    # ordinary nodes. Negative terminal handles retain their exact identity.
    nodes = b"".join(pack("<4H", tag, retarget(front), retarget(back), threshold)
                     for _, tag, front, back, threshold in ordered)
    return nodes + payload[plane_start:], offsets, ends


def order_e1m2_inline_axes(payload, constants, meta):
    """Group static axial nodes by axis after cold oblique/moving nodes on E1M2."""
    result, offsets, ends = _order_e1m1_inline_nodes(
        payload, constants, (None, 3, 5, 4), require_exit_guard=False)
    tail = meta["roots"][1] // 6 * 8
    if unpack_from("<H", payload, tail)[0] != STATIC_HULL_MOVING_AXIAL_NODE:
        raise ValueError("E1M2 inline chain must start with a moving axial plane")
    return result, {
        "PLAYABLE_WALK_HULL_E1M2_TAIL_ROOT": offsets[tail],
        **constants,
        "PLAYABLE_WALK_HULL_ROOT": offsets[constants["PLAYABLE_WALK_HULL_ROOT"]],
        "PLAYABLE_WALK_HULL_E1M2_COLD_END": ends[None],
        "PLAYABLE_WALK_HULL_E1M2_X_END": ends[3],
        "PLAYABLE_WALK_HULL_E1M2_Z_END": ends[5],
    }


def order_e1m1_shot_axes(payload, constants, *, z_only=False):
    """Group static point planes by axis before the oblique and moving nodes."""
    order = (5, None) if z_only else (5, 3, 4, None)
    result, offsets, ends = _order_e1m1_inline_nodes(payload, constants, order)
    return result, {
        **constants,
        "PLAYABLE_WALK_HULL_ROOT": offsets[constants["PLAYABLE_WALK_HULL_ROOT"]],
        **{f"PLAYABLE_WALK_HULL_STATIC_{name}_END": ends[axis]
           for axis, name in ((5, "Z"), (3, "X"), (4, "Y")) if axis in ends},
    }


def order_e1m1_walk_axes(payload, constants, meta):
    """Group player hull nodes by static axis and retarget external entries."""
    result, offsets, ends = _order_e1m1_inline_nodes(payload, constants, (None, 3, 5, 4))

    def packed_node(offset):
        index, remainder = divmod(offset, 6)
        if remainder or index * 8 not in offsets:
            raise ValueError("authored player hull entry does not name a node")
        return offsets[index * 8]

    constants = {
        **constants,
        "PLAYABLE_WALK_HULL_ROOT": offsets[constants["PLAYABLE_WALK_HULL_ROOT"]],
        "PLAYABLE_WALK_HULL_AXIS_COLD_END": ends[None],
        "PLAYABLE_WALK_HULL_AXIS_X_END": ends[3],
        "PLAYABLE_WALK_HULL_AXIS_Z_END": ends[5],
        "PLAYABLE_WALK_HULL_EXPLOBOX_ROOT": packed_node(meta["exploboxRoot"]),
    }
    ranges = {row["model"]: row for row in meta["modelRanges"]}
    constants["PLAYABLE_WALK_HULL_MOVER_TAIL_ROOT"] = packed_node(ranges[3]["root"])
    for leaf, model in enumerate((1, 2)):
        row = ranges[model]
        begin, end = row["nodeBegin"], row["nodeEnd"]
        retained = [packed_node(node) for node in range(begin, end, 6)]
        if (row["owner"] != 2 * (leaf + 1) or not retained or (end - begin) % 6
                or retained != list(range(retained[0], retained[-1] + 8, 8))
                or retained[-1] >= ends[None] or not begin <= row["root"] < end):
            raise ValueError("authored entrance nodes need a contiguous cold hull range")
        prefix = f"PLAYABLE_WALK_HULL_ENTRANCE_{leaf}_"
        constants.update({
            prefix + "NODE_BEGIN": retained[0], prefix + "NODE_END": retained[-1] + 8,
            prefix + "ROOT": packed_node(row["root"]),
        })
    return result, constants


def _static_hull_prefix(packed, plane_start, node, visits, low, high, *, owner_mask):
    """Follow immutable planes that put an entire cell on one side."""
    axes = ((0, 1), (0, 2), (1, 2))
    while node < 0x8000 and visits > 1:
        if node % 8 or node >= plane_start:
            raise ValueError("hull resume grid encountered an invalid node")
        tag, front, back, threshold = unpack_from("<4H", packed, node)
        kind = tag >> 13
        if kind >= 6 or tag & owner_mask:
            break
        at = plane_start + (tag & 0x1ff8)
        ca, cb, distance = unpack_from("<hhi", packed, at)
        if kind >= 3:
            packed_distance = (threshold ^ 0xffff) - 0x8000
            if packed_distance != distance:
                raise ValueError("hull resume threshold differs from its plane")
            least = low[kind - 3] - packed_distance
            most = high[kind - 3] - packed_distance
        else:
            a, b = axes[kind]
            edge_a = sorted((ca * low[a], ca * high[a]))
            edge_b = sorted((cb * low[b], cb * high[b]))
            dot_low, dot_high = edge_a[0] + edge_b[0], edge_a[1] + edge_b[1]
            least, most = dot_low - distance, dot_high - distance
            if min(dot_low, least) < -(1 << 31) or max(dot_high, most) >= (1 << 31):
                break
        if least >= 0:
            node = front
        elif most < 0:
            node = back
        else:
            break
        visits -= 1
    return node, visits


def build_explobox_walk_resume(data):
    """Pack the Q4 cell indices and skipped visits for the E1M1 explobox hull."""
    meta = json.loads((data / "QuakeBSPWalkHull.json").read_bytes())
    if meta["schema"] != "quake-e1m1-walk-hull-v1" or meta["positionFractionBits"] != 4:
        raise ValueError("explobox resume grid requires the E1M1 Q4 walk hull")
    packed = (data / "PlayableWalkHull.bin").read_bytes()
    constants = integer_definitions((data / "PlayableWalkHull.i").read_text(encoding="ascii"))
    root = constants["PLAYABLE_WALK_HULL_EXPLOBOX_ROOT"]
    plane_start = constants["PLAYABLE_WALK_HULL_PLANES"]
    prefix_budget = 64
    cell = 256 * 16
    entries = {(root, 0): 0}
    indices = bytearray()
    for y, x, z in product(range(-7, 7), range(-5, 5), range(-2, 2)):
        low = (x * cell, y * cell, z * cell - 18 * 16)
        high = tuple((axis + 1) * cell - 1 for axis in (x, y, z))
        node, remaining = _static_hull_prefix(packed, plane_start, root, prefix_budget, low, high, owner_mask=7)
        if 0x8000 <= node < 0xfffe:
            raise ValueError("explobox resume grid reached an unsupported terminal")
        entry = node, prefix_budget - remaining
        index = entries.setdefault(entry, len(entries))
        if index > 255:
            raise ValueError("explobox resume grid exceeds byte indexes")
        indices.append(index)
    return bytes(indices) + b"".join(pack("<HH", *entry) for entry in entries)


def _shot_pair_resume(packed, constants, visits, *, depth=19):
    """Map cells with the same sufficiently deep immutable path to one record."""
    root = constants["PLAYABLE_WALK_HULL_ROOT"]
    planes = constants["PLAYABLE_WALK_HULL_PLANES"]
    width = 256 * 8
    axes = {"X": range(-5, 5), "Y": range(-7, 7), "Z": range(-2, 2)}
    if not 0 < depth < visits:
        raise ValueError("point prefix must leave a visit for its destination")
    cells, paths = bytearray(), {}
    for y, x, z in product(axes["Y"], axes["X"], axes["Z"]):
        low = (x * width, y * width, z * width)
        high = tuple(n + width - 1 for n in low)
        path = _shot_pair_path(packed, planes, root, low, high, depth)
        offset = 0
        if len(path) == depth + 1:
            offset = paths.setdefault(path, 2 * (len(paths) + 1))
            if offset > 255:
                raise ValueError("point-hull cell path exceeds byte offsets")
        cells.append(offset)

    prefix = "PLAYABLE_SHOT_PAIR_"
    intervals = dict(X_MIN=-3, X_MAX=4, Y_MIN=-3, Y_MAX=6, Z_MIN=-1, Z_MAX=1,
                     Y_SPLIT=-1, X_MIN_LOW_Y=-2, Z_SPLIT=0, X_MAX_HIGH_Z=3)
    if depth == 19 and len(paths) == 1:
        b = intervals
        expected = bytes(
            2 * (b["Y_MIN"] <= y < b["Y_MAX"] and b["Z_MIN"] <= z < b["Z_MAX"]
                 and (b["X_MIN_LOW_Y"] if y < b["Y_SPLIT"] else b["X_MIN"]) <= x
                 < (b["X_MAX"] if z < b["Z_SPLIT"] else b["X_MAX_HIGH_Z"]))
            for y, x, z in product(axes["Y"], axes["X"], axes["Z"])
        )
        # Match every cell and require one complete immutable path before
        # omitting the table. Its bounds align with the high coordinate byte.
        if cells == expected:
            base_path, = paths
            return b"", {
                prefix + "INTERVAL_NODE": base_path[-1],
                prefix + "VISITS": visits - depth,
                **{prefix + "INTERVAL_" + bound: value * width for bound, value in intervals.items()},
                **_shot_pair_deep_interval(packed, planes, base_path, visits, width, intervals),
            }

    # Zero names the fallback. A successful cell carries its destination's
    # byte offset directly so the CPU needs only two byte reads and a compare.
    nodes = (root, *(path[-1] for path in paths))
    payload = bytes(cells) + pack(f"<{len(nodes)}H", *nodes)
    return payload, {
        **{prefix + f"{axis}_MIN": bounds.start & 0xffff for axis, bounds in axes.items()},
        **{prefix + f"{axis}_CELLS": len(bounds) for axis, bounds in axes.items()},
        prefix + "CELL_BYTES": len(cells),
        prefix + "VISITS": visits - depth,
        prefix + "BYTES": len(payload),
    }


def _shot_pair_path(packed, planes, root, low, high, depth):
    nodes = [root]
    for _ in range(depth):
        node = nodes[-1]
        if node >= 0x8000:
            break
        child, remaining = _static_hull_prefix(packed, planes, node, 2, low, high, owner_mask=6)
        if remaining == 2:
            break
        front, back = unpack_from("<2H", packed, node + 2)
        if front == back:
            break
        nodes.append(child)
    return tuple(nodes)


def _shot_pair_deep_interval(packed, planes, base_path, visits, width, intervals):
    """Certify a smaller box inside the authored 19-node region."""
    # The parent guard already checks the Y minimum and both Z limits.
    low = (-2 * width, intervals["Y_MIN"] * width, intervals["Z_MIN"] * width)
    high = (2 * width - 1, width - 1, intervals["Z_MAX"] * width - 1)
    depth = 29
    if visits <= depth:
        return {}
    path = _shot_pair_path(packed, planes, base_path[0], low, high, depth)
    if len(path) != depth + 1 or path[:len(base_path)] != base_path:
        return {}

    def reverse_high(value):
        return ((value & 0xffff) ^ 0x7fff) >> 8

    return {
        "PLAYABLE_SHOT_PAIR_DEEP_NODE": path[-1],
        "PLAYABLE_SHOT_PAIR_DEEP_VISITS": visits - depth,
        "PLAYABLE_SHOT_PAIR_DEEP_X_FROM_MIN": reverse_high(high[0]),
        "PLAYABLE_SHOT_PAIR_DEEP_X_TO_LIMIT": reverse_high(low[0]) + 1,
        "PLAYABLE_SHOT_PAIR_DEEP_Y_FROM_MIN": reverse_high(high[1]),
    }


def _shot_resume_grid(packed, constants, geometry, shot_meta, *, mover_tail_inputs=None):
    """Prove single-child prefixes for complete 128-unit cells and vertical probes."""
    root = constants["PLAYABLE_WALK_HULL_ROOT"]
    plane_start = constants["PLAYABLE_WALK_HULL_PLANES"]
    world = geometry["world"]
    if geometry["source"]["bsp_sha256"] != shot_meta["bspSha256"] or shot_meta["positionFractionBits"] != 3:
        raise ValueError("point-hull resume grid requires matching Q3 stock BSP geometry")
    origin = world["quantization"]["origin"]
    bounds = world["source_bounds"]
    cell = 128
    probe = 36
    visit_limit = 4096
    # The point hull is rebased to the original eye minus the stock view height.
    eye = (*origin[:2], origin[2] - 22)
    lo = [floor((v - o - m) / cell) for v, o, m in zip(bounds["mins"], eye, (16, 16, 0), strict=True)]
    hi = [floor((v - o + m) / cell) for v, o, m in zip(bounds["maxs"], eye, (16, 16, probe), strict=True)]
    extent = [b - a + 1 for a, b in zip(lo, hi, strict=True)]
    if extent != [18, 28, 8] or any(not -32 <= a <= b < 32 for a, b in zip(lo, hi, strict=True)):
        raise ValueError("unsupported E1M1 point-hull resume grid bounds")

    scale = 8
    unique = {(root, visit_limit): 0}
    cells = bytearray()
    # X changes slower than Z. Each Y row contains 18 eight-byte columns.
    for y, x, z in product(range(lo[1], hi[1] + 1), range(lo[0], hi[0] + 1), range(lo[2], hi[2] + 1)):
        low = (x * cell * scale, y * cell * scale, (z * cell - probe) * scale)
        high = tuple((v + 1) * cell * scale - 1 for v in (x, y, z))
        entry = _static_hull_prefix(packed, plane_start, root, visit_limit, low, high, owner_mask=6)
        row = unique.setdefault(entry, len(unique))
        if row > 255:
            raise ValueError("point-hull resume dictionary exceeds byte indexes")
        cells.append(row)
    table = b"".join(pack("<HH", *entry) for entry in unique)
    # Many XY columns have identical vertical paths. Keep constant-time
    # lookup for every cell without growing the point-hull halfbank.
    columns = [bytes(cells[i:i + 8]) for i in range(0, len(cells), 8)]
    distinct = dict.fromkeys(columns)
    if len(distinct) > 256:
        raise ValueError("point-hull vertical-column dictionary exceeds byte indexes")
    ids = {column: i for i, column in enumerate(distinct)}
    column_ids = bytes(ids[column] for column in columns)
    folded = b"".join(distinct)
    if b"".join(folded[8*i:8*i + 8] for i in column_ids) != cells:
        raise ValueError("point-hull vertical-column expansion differs from proven cells")
    indices = column_ids + folded
    grid = indices + table
    mover_constants = {}
    if mover_tail_inputs is not None:
        raw_hull, brush_constants, gameplay = mover_tail_inputs
        masks, debts, count = point_tail_table(raw_hull, shot_meta, brush_constants, gameplay,
                                               lo, hi, cell * scale, probe * scale)
        mover_constants = {
            "PLAYABLE_SHOT_TAIL_MASK_OFFSET": len(grid),
            "PLAYABLE_SHOT_TAIL_MASK_BYTES": len(masks),
            "PLAYABLE_SHOT_TAIL_FIRST_DEBT": debts[0],
            "PLAYABLE_SHOT_TAIL_MORE_DEBT": debts[1],
            "PLAYABLE_SHOT_TAIL_STACK_ENTRIES": debts[2],
            "PLAYABLE_SHOT_TAIL_CERTIFIED_CELLS": count,
        }
        grid += masks
    return grid, {
        **{f"PLAYABLE_SHOT_RESUME_MIN_{axis}": value & 0xffff for axis, value in zip("XYZ", lo, strict=True)},
        "PLAYABLE_SHOT_RESUME_COLUMNS": len(column_ids),
        "PLAYABLE_SHOT_RESUME_INDEX_BYTES": len(indices),
        "PLAYABLE_SHOT_RESUME_DELTA": probe * scale,
        "PLAYABLE_SHOT_RESUME_VISITS": visit_limit,
        "PLAYABLE_SHOT_RESUME_BYTES": len(grid),
        **mover_constants,
    }


def _shot_oblique_bounds(packed, constants):
    """Build conservative same-side X limits for six hot E1M1 point planes."""
    # The authored point hull reuses these planes in the saved E1M1 tape.
    selected = ((0x2010, True), (0x0028, True), (0x0048, False),
                (0x0050, False), (0x20C0, False), (0x20F0, False))
    mask = 0x1ff8
    plane_start = constants["PLAYABLE_WALK_HULL_PLANES"]
    offsets = {ref & mask for ref, _ in selected}
    references = {offset: set() for offset in offsets}
    for ref, _, _, _ in iter_unpack("<4H", packed[:plane_start]):
        if ref & mask in references:
            references[ref & mask].add(ref)
    directory = bytearray(max(offsets) // 4 + 2)
    rows = bytearray()
    for ref, back in selected:
        offset = ref & mask
        ca, cb, distance = unpack_from("<hhi", packed, plane_start + offset)
        axis = ref >> 13
        if (references[offset] != {ref} or axis not in (0, 1) or ca <= 0 or not cb
                or (ca + abs(cb)) * 32768 + abs(distance) >= 1 << 31):
            raise ValueError("point oblique bounds require a unique, non-wrapping X plane")
        # In the register tracer from is the maximum signed value, and to
        # is the minimum. Both are reverse-biased as 32767 - coordinate.
        b_offset = 2 + 2 * axis
        if (cb > 0) != back:
            b_offset += 6
        pack_into("<H", directory, offset // 4, len(rows) | b_offset | int(back))
        for high in range(32767, -32768, -2048):
            low = high - 2047
            first = -((cb * low - distance) // ca)
            last = -((cb * high - distance) // ca)
            limit = 32768 + min(first, last) if back else 32768 - max(first, last)
            rows.extend(pack("<H", min(65535, max(0, limit))))
    return bytes(directory + rows), len(directory)


def inline_e1m1_shot_bounds(payload, constants):
    """Put static point-plane bounds descriptors in their unused node words."""
    if "PLAYABLE_WALK_HULL_STATIC_Z_END" not in constants:
        raise ValueError("inline point bounds require the fixed E1M1 point records")
    rows, directory_size = _shot_oblique_bounds(payload, constants)
    result = bytearray(payload)
    for node in range(0, constants["PLAYABLE_WALK_HULL_PLANES"], 8):
        reference, _, _, unused = unpack_from("<4H", payload, node)
        if reference >= 0x6000 or reference & 7:
            continue
        index = (reference & 0x1ff8) // 4
        if unused:
            raise ValueError("static point plane does not have a free threshold word")
        descriptor = unpack_from("<H", rows, index)[0] if index < directory_size else 0
        if not descriptor and reference < 0x2000:
            plane = constants["PLAYABLE_WALK_HULL_PLANES"] + (reference & 0x1ff8)
            ca, cb, distance = unpack_from("<hhi", payload, plane)
            if ca == 11585 and abs(cb) == ca:
                threshold = -((-distance) // ca)
                if -8192 <= threshold < 8192:
                    # The signed result fits both the original point-plane math
                    # and the checked add/subtract path in the runtime.
                    descriptor = 0x8000 | (0x4000 if cb < 0 else 0) | (threshold + 8192)
        pack_into("<H", result, node + 6, descriptor)
    constants = {**constants, "PLAYABLE_WALK_HULL_INLINE_BOUNDS": 1}
    return bytes(result), constants, rows, directory_size


def _e1m2_mover_plane_table(payload, meta, gameplay, fraction):
    """Prove the direct cache index and the signed threshold for every pose."""
    movers = collision_lanes(gameplay["stockExitMachinery"]["movers"])
    if (meta["bspSha256"] != gameplay["bspSha256"]
            or meta["positionFractionBits"] != fraction
            or meta["axialMoverModels"] != [row["inlineModel"] for row in movers]):
        raise ValueError("E1M2 mover planes require the matching authored hull")
    plane_start = meta["nodes"] * 6
    if sha256(payload).hexdigest() != meta["sha256"]:
        raise ValueError("E1M2 mover planes require a verified hull payload")
    rows = [set() for _ in movers]
    for reference, _, _ in iter_unpack("<3H", payload[:plane_start]):
        if reference & AXIAL_MOVER_FLAG == 0:
            continue
        plane = static_plane_offset(reference)
        if reference >> 13 < 3:
            # Bevels use their own signed normal and mover translation.
            if not any(row[0] == plane for row in meta.get("movingBevelPlanes", ())):
                raise ValueError("unbound E1M2 moving bevel")
            continue
        owner, _, distance = unpack_from("<Hhi", payload, plane_start + plane)
        if not (1 <= owner <= len(movers) and plane < 0x2000 and plane < meta["planes"] * 8):
            raise ValueError("E1M2 mover plane index exceeds its table")
        mover = movers[owner - 1]
        if reference >> 13 != mover["axis"] + 3 or not all(
            -32768 <= distance + delta <= 32767 for delta in mover[f"positionsQ{fraction}"]
        ):
            raise ValueError("E1M2 mover plane needs a wide distance")
        rows[owner - 1].add((plane, distance))
    if any(not row for row in rows):
        raise ValueError("E1M2 mover is missing its axial planes")
    first = min(plane for row in rows for plane, _ in row)
    last = max(plane for row in rows for plane, _ in row)
    # Each leaf can be a union of solids. Index the whole list of axial
    # thresholds, including the stepped lower edges of the t53 doors.
    table = bytearray(len(rows) * 2)
    for i, row in enumerate(rows):
        pack_into("<H", table, 2 * i, len(table))
        for plane, distance in sorted(row):
            table.extend(pack("<Hh", (plane - first) // 4, distance))
        table.extend(pack("<H", 0xffff))
    return bytes(table), first // 4, (last - first) // 4 + 2


def _index_movers(prefix, first, size, group_nodes=()):
    """Replace redundant markers with signed axis pages and threshold offsets."""
    indexed = bytearray(prefix)
    if len(indexed) % 8 or not 0 < size <= 256:
        raise ValueError("invalid E1M2 mover prefix or threshold page")
    flagged = set(group_nodes)
    for node in range(0, len(indexed), 8):
        tag, _, _, live = unpack_from("<4H", indexed, node)
        if tag < 0x6000:
            continue  # Oblique nodes retain their nonnegative plane references.
        axis = (live >> 13) - 3
        offset = (live & 0x1ff8) // 4 - first
        if (tag != STATIC_HULL_MOVING_AXIAL_NODE or not 0 <= axis <= 2
                or live & 7 != AXIAL_MOVER_FLAG or offset % 2 or not 0 <= offset <= size-2):
            raise ValueError("invalid E1M2 cached axial plane")
        marker = 0x8000 + axis * 256 + offset
        if node in flagged:
            if axis != 2:
                raise ValueError(f"E1M2 mover group gate 0x{node:04X} requires Z-axis marker")
            marker |= 0x0400
            flagged.remove(node)
        # Keep the original +6 word for exact split and impact handling.
        pack_into("<H", indexed, node, marker)
    if flagged:
        raise ValueError(f"unmatched E1M2 mover group gate nodes: {sorted(flagged)}")
    return bytes(indexed)


def _e1m2_group_debts(nodes, planes, models, start_i, end_i, low, high):
    """Prove worst-case visit/stack debt to skip contiguous mover models[start_i:end_i]."""
    from functools import cache
    from snes_tooling.quake.quake_point_tail_certificate import side_bounds

    sub = models[start_i:end_i]
    next_root = models[end_i]["root"] if end_i < len(models) else 0xFFFF
    first = repeated = stack = cumulative_splits = 0
    for model, next_model in zip(sub, (*sub[1:], {"root": next_root}), strict=True):
        cont = next_model["root"]
        split_paths = {}

        @cache
        def depth(node):
            if node == cont:
                return 0, 0
            if node >= 0x8000:
                return None
            ref, front, back = nodes[node // 6]
            front_only, back_only = side_bounds(planes[ref], low, high)
            if front_only or back_only:
                res = depth(front if front_only else back)
                return (res[0] + 1, res[1]) if res is not None else None
            front_res, back_res = depth(front), depth(back)
            if front_res is None or back_res is None:
                return None
            split_paths[ref] = max(split_paths.get(ref, 0), front_res[0], back_res[0])
            return 1 + max(front_res[0], back_res[0]), 1 + max(front_res[1], back_res[1])

        res = depth(model["root"])
        if res is None:
            return None
        visits, extra_stack = res
        first += visits * (1 + cumulative_splits) + sum(split_paths.values())
        cumulative_splits += len(split_paths)
        repeated += visits
        stack += extra_stack
    return first + cumulative_splits, repeated, stack


# Reverse-biased endpoint comparisons use the same world bounds for both hulls.
_M26_MAX_X = 435
_M26_NORTH_MIN_Y = -220
_M26_WEST_MAX_X = -384
_M26_WEST_MAX_Y = 768


def _e1m2_last_group_debts(nodes, planes, models, scale):
    """Prove both disjointness tests for models 26..34, covering every untested signed coordinate."""
    north = _e1m2_group_debts(nodes, planes, models, 26, 35,
                              (-32768, _M26_NORTH_MIN_Y * scale, -32768), (_M26_MAX_X * scale, 32767, 32767))
    west = _e1m2_group_debts(nodes, planes, models, 26, 35,
                             (-32768,) * 3, (_M26_WEST_MAX_X * scale, _M26_WEST_MAX_Y * scale, 32767))
    if north is None or west is None:
        return None
    # The endpoints are invariant across disjoint intervals of one trace.
    # Both tests can therefore share one first-visit bit and the larger bounds.
    return tuple(map(max, north, west))


def _e1m2_shot_group_prefix(nodes, planes, models, groups):
    """Certify the first half of a Q3 ray against the existing skip budgets."""
    # Endpoint ranges are half open. For each axis the extrema over [0, 1/2]
    # are at the start or midpoint. Pad by one Q12 split step (8 Q3 units).
    axes = {"X": (-2048, -640, -2048, 768), "Y": (-256, 768, -2048, 768)}
    low, high = [], []
    values = {}
    for axis, bounds in axes.items():
        first, stop, last, end = (coord * 8 for coord in bounds)
        low.append(min(first, (first + last) // 2) - 8)
        high.append(max(stop, (stop + end) // 2) - 1 + 8)
        labels = ("FROM_LO", "FROM_HI", "TO_LO", "TO_HI")
        for label, value in zip(labels, (first, stop, last, end), strict=True):
            values[f"E1M2_SHOT_HALF_{axis}_{label}"] = value & 0xFFFF
    return values if _e1m2_shot_group_fits(nodes, planes, models, groups, low, high) else {}


def _e1m2_shot_group_fits(nodes, planes, models, groups, low, high):
    """Cover every Z for both the full skip and its low-stack M26..28 fallback."""
    for name, start, end in (("M26_ALL", 26, 35), ("M26", 26, 29)):
        debts = _e1m2_group_debts(nodes, planes, models, start, end, (*low, -32768), (*high, 32767))
        if debts is None or any(cost > groups[f"E1M2_SHOT_{name}_{key}"]
                                for cost, key in zip(debts, ("DEBT", "REP", "STACK"), strict=True)):
            return False
    return True


def _e1m2_shot_south(nodes, planes, models, groups):
    """A second clear strip under the same X limit as the northern route."""
    # Q3 inclusive bounds. Farther south a mover can intersect the ray.
    # Farther north the proof exceeds the existing traversal budget.
    bottom, top = -1191 * 8, -273 * 8
    if not _e1m2_shot_group_fits(nodes, planes, models, groups, (-32768, bottom), (_M26_MAX_X * 8, top)):
        return {}
    return {"E1M2_SHOT_SOUTH_Y_STOP": 0x8000 - bottom, "E1M2_SHOT_SOUTH_Y_LO": 0x7FFF - top}


_E1M1_SHOT_MOVER_GROUPS = ((0, 4), (4, 6), (6, 8), (8, 12), (12, 13), (13, 21), (21, 27), (27, 31))
_E1M1_SHOT_MOVER_BOXES_OFF = len(_E1M1_SHOT_MOVER_GROUPS) * 16 + 2


def _e1m1_map_mover_roots(raw, meta, packed, packed_root):
    raw_nodes = tuple(iter_unpack("<3H", raw[: meta["nodes"] * 6]))
    mapping = {}
    exit_guard_off = None
    pending = [(meta["roots"][0], packed_root)]
    while pending:
        rn, pn = pending.pop()
        if rn >= 0x8000 or pn >= 0x8000:
            if rn != pn:
                raise ValueError("E1M1 mover root correspondence leaf mismatch")
            continue
        tag, p_f, p_b, _ = unpack_from("<4H", packed, pn)
        while tag in (POINT_MOVER_TAIL_GUARD, EXIT_TAIL_GUARD):
            if tag == EXIT_TAIL_GUARD:
                exit_guard_off = pn
            pn = p_f
            tag, p_f, p_b, _ = unpack_from("<4H", packed, pn)
        if rn in mapping:
            if mapping[rn] != pn:
                raise ValueError("E1M1 mover root correspondence node mismatch")
            continue
        mapping[rn] = pn
        _, r_f, r_b = raw_nodes[rn // 6]
        pending.append((r_f, p_f))
        pending.append((r_b, p_b))
    return [mapping[r] for r in meta["roots"][1:]], exit_guard_off


def _e1m1_shot_mover_boxes(nodes, bound_planes, models, packed_roots):
    """Build conservative all-poses AABBs (biased ^0x8000) for all 31 E1M1 shot movers."""
    if len(models) != 31 or len(packed_roots) != 31:
        raise ValueError("E1M1 shot mover AABBs require 31 inline mover models")
    aabbs = []
    for idx, model in enumerate(models):
        lo_u = [32767, 32767, 32767]
        hi_u = [-32768, -32768, -32768]
        next_root = models[idx + 1]["root"] if idx + 1 < len(models) else 0xFFFF
        stop = model["nodeEnd"]

        def dfs(node, box):
            if box is None or node == 0xFFFF or node == next_root or node == stop:
                return
            if node >= 0x8000:
                for k in range(3):
                    lo_u[k] = min(lo_u[k], box[0][k])
                    hi_u[k] = max(hi_u[k], box[1][k])
                return
            ref, front, back = nodes[node // 6]
            plane = bound_planes[ref]
            dfs(front, _clip_branch(plane, box, (0, 0, 0), True))
            dfs(back, _clip_branch(plane, box, (0, 0, 0), False))

        dfs(model["root"], ((-32768, -32768, -32768), (32767, 32767, 32767)))
        lo = tuple(max(-32768, v - 1) for v in lo_u)
        hi = tuple(min(32767, v + 1) for v in hi_u)
        if min(lo) <= -32000 or max(hi) >= 32000 or any(a > b for a, b in zip(lo, hi, strict=True)):
            raise ValueError(f"E1M1 shot mover {idx} has invalid all-poses AABB: {lo}..{hi}")
        aabbs.append((lo, hi))
    buf = bytearray()
    for a, b in _E1M1_SHOT_MOVER_GROUPS:
        glo = tuple(min(aabbs[i][0][k] for i in range(a, b)) for k in range(3))
        ghi = tuple(max(aabbs[i][1][k] for i in range(a, b)) for k in range(3))
        buf.extend(pack(
            "<8H",
            (glo[0] & 0xFFFF) ^ 0x8000, (ghi[0] & 0xFFFF) ^ 0x8000,
            (glo[1] & 0xFFFF) ^ 0x8000, (ghi[1] & 0xFFFF) ^ 0x8000,
            (glo[2] & 0xFFFF) ^ 0x8000, (ghi[2] & 0xFFFF) ^ 0x8000,
            a * 14, b * 14,
        ))
    buf.extend(pack("<H", 0xFFFF))
    if len(buf) != _E1M1_SHOT_MOVER_BOXES_OFF:
        raise ValueError("unexpected E1M1 shot mover group table length")
    for (lo, hi), root in zip(aabbs, packed_roots, strict=True):
        buf.extend(pack(
            "<7H",
            (lo[0] & 0xFFFF) ^ 0x8000, (hi[0] & 0xFFFF) ^ 0x8000,
            (lo[1] & 0xFFFF) ^ 0x8000, (hi[1] & 0xFFFF) ^ 0x8000,
            (lo[2] & 0xFFFF) ^ 0x8000, (hi[2] & 0xFFFF) ^ 0x8000,
            root,
        ))
    return bytes(buf)


def _unchain_e1m1_shot_movers(packed, packed_roots, exit_guard_off, planes_off):
    """Rewrite inter-mover EMPTY edges to 0xFFFF across the E1M1 packed shot hull."""
    buf = bytearray(packed)
    if len(packed_roots) != 31:
        raise ValueError("E1M1 shot mover unchaining requires 31 mover roots")
    for root in packed_roots:
        if not 0 <= root < planes_off or root % 8:
            raise ValueError(f"E1M1 shot mover root out of range: {root}")
    seen_nodes = set()
    for i in range(31):
        stop = packed_roots[i + 1] if i + 1 < 31 else 0xFFFF
        stops = {stop}
        if exit_guard_off is not None:
            stops.add(exit_guard_off)
        local = set()
        pending = [packed_roots[i]]
        while pending:
            node = pending.pop()
            if node >= 0x8000 or node in stops or node in local:
                continue
            if not 0 <= node < planes_off or node % 8:
                raise ValueError(f"E1M1 shot mover {i} node out of range: {node}")
            if node in seen_nodes:
                raise ValueError(f"E1M1 shot mover {i} shares node {node} with another mover")
            local.add(node)
            for off in (2, 4):
                child = unpack_from("<H", buf, node + off)[0]
                if child in stops and child != 0xFFFF:
                    pack_into("<H", buf, node + off, 0xFFFF)
                elif child < 0x8000:
                    pending.append(child)
        seen_nodes.update(local)
    return bytes(buf)


def _e1m2_map_mover_roots(raw, meta, packed, tail_root):
    raw_nodes = tuple(iter_unpack("<3H", raw[: meta["nodes"] * 6]))
    mapping = {}
    pending = [(meta["roots"][1], tail_root)]
    while pending:
        rn, pn = pending.pop()
        if rn >= 0x8000 or pn >= 0x8000:
            if rn != pn:
                raise ValueError("E1M2 mover root correspondence leaf mismatch")
            continue
        if rn in mapping:
            if mapping[rn] != pn:
                raise ValueError("E1M2 mover root correspondence node mismatch")
            continue
        mapping[rn] = pn
        _, r_f, r_b = raw_nodes[rn // 6]
        _, p_f, p_b, _ = unpack_from("<4H", packed, pn)
        pending.append((r_f, p_f))
        pending.append((r_b, p_b))
    return [mapping[r] for r in meta["roots"][1:]]


_E1M2_SHOT_MOVER_GROUPS = ((0, 7), (7, 14), (14, 19), (19, 26), (26, 29), (29, 35))
_E1M2_SHOT_MOVER_BOXES_OFF = len(_E1M2_SHOT_MOVER_GROUPS) * 16 + 2


def _e1m2_shot_mover_boxes(nodes, bound_planes, models, packed_roots):
    """Build conservative all-poses AABBs (biased ^0x8000) for all 35 E1M2 shot movers."""
    if len(models) != 35 or len(packed_roots) != 35:
        raise ValueError("E1M2 shot mover AABBs require 35 inline mover models")
    aabbs = []
    for idx, model in enumerate(models):
        lo_u = [32767, 32767, 32767]
        hi_u = [-32768, -32768, -32768]
        stop = model["nodeEnd"]

        def dfs(node, box):
            if box is None or node == 0xFFFF or node == stop:
                return
            if node >= 0x8000:
                for k in range(3):
                    lo_u[k] = min(lo_u[k], box[0][k])
                    hi_u[k] = max(hi_u[k], box[1][k])
                return
            ref, front, back = nodes[node // 6]
            plane = bound_planes[ref]
            dfs(front, _clip_branch(plane, box, (0, 0, 0), True))
            dfs(back, _clip_branch(plane, box, (0, 0, 0), False))

        dfs(model["root"], ((-32768, -32768, -32768), (32767, 32767, 32767)))
        lo = tuple(max(-32768, v - 1) for v in lo_u)
        hi = tuple(min(32767, v + 1) for v in hi_u)
        if min(lo) <= -32000 or max(hi) >= 32000 or any(a > b for a, b in zip(lo, hi, strict=True)):
            raise ValueError(f"E1M2 shot mover {idx} has invalid all-poses AABB: {lo}..{hi}")
        aabbs.append((lo, hi))
    buf = bytearray()
    for a, b in _E1M2_SHOT_MOVER_GROUPS:
        glo = tuple(min(aabbs[i][0][k] for i in range(a, b)) for k in range(3))
        ghi = tuple(max(aabbs[i][1][k] for i in range(a, b)) for k in range(3))
        buf.extend(pack(
            "<8H",
            (glo[0] & 0xFFFF) ^ 0x8000, (ghi[0] & 0xFFFF) ^ 0x8000,
            (glo[1] & 0xFFFF) ^ 0x8000, (ghi[1] & 0xFFFF) ^ 0x8000,
            (glo[2] & 0xFFFF) ^ 0x8000, (ghi[2] & 0xFFFF) ^ 0x8000,
            a * 14, b * 14,
        ))
    buf.extend(pack("<H", 0xFFFF))
    if len(buf) != _E1M2_SHOT_MOVER_BOXES_OFF:
        raise ValueError("unexpected E1M2 shot mover group table length")
    for (lo, hi), root in zip(aabbs, packed_roots, strict=True):
        buf.extend(pack(
            "<7H",
            (lo[0] & 0xFFFF) ^ 0x8000, (hi[0] & 0xFFFF) ^ 0x8000,
            (lo[1] & 0xFFFF) ^ 0x8000, (hi[1] & 0xFFFF) ^ 0x8000,
            (lo[2] & 0xFFFF) ^ 0x8000, (hi[2] & 0xFFFF) ^ 0x8000,
            root,
        ))
    return bytes(buf)


def _unchain_e1m2_shot_movers(indexed_nodes, packed_roots, tail_root, planes_off):
    """Rewrite inter-mover EMPTY edges to 0xFFFF across the entire packed node table."""
    buf = bytearray(indexed_nodes)
    if len(packed_roots) != 35:
        raise ValueError("E1M2 shot mover unchaining requires 35 mover roots")
    for root in packed_roots:
        if not 0 <= root < planes_off or root % 8:
            raise ValueError(f"E1M2 shot mover root out of range: {root}")
    if tail_root % 8 or not 0 <= tail_root < planes_off:
        raise ValueError(f"E1M2 shot tail root out of range: {tail_root}")
    seen_nodes = set()
    for i in range(35):
        stop = packed_roots[i + 1] if i + 1 < 35 else 0xFFFF
        local = set()
        pending = [packed_roots[i]]
        while pending:
            node = pending.pop()
            if node >= 0x8000 or node == stop or node in local:
                continue
            if not 0 <= node < planes_off or node % 8:
                raise ValueError(f"E1M2 shot mover {i} node out of range: {node}")
            if node in seen_nodes:
                raise ValueError(f"E1M2 shot mover {i} shares node {node} with another mover")
            local.add(node)
            for off in (2, 4):
                child = unpack_from("<H", buf, node + off)[0]
                if child == stop and stop != 0xFFFF:
                    pack_into("<H", buf, node + off, 0xFFFF)
                elif child < 0x8000:
                    pending.append(child)
        seen_nodes.update(local)
    return bytes(buf)


def e1m2_mover_prefixes(data, movers=None):
    """Index the final linked copy and optionally prove/mark E1M2 mover spatial group skips."""
    from snes_tooling.quake.quake_point_tail_certificate import _inline_tail, e1m2_actor_rooms, e1m2_sight_boxes

    hull = integer_definitions((data / "PlayableWalkHull.i").read_text(encoding="ascii"))
    planes = integer_definitions((data / "PlayableE1M2MoverPlanes.i").read_text(encoding="ascii"))
    outputs = {}
    group_values = {}
    shot_values = {}
    for name, stem, fraction in (("Walk", "QuakeBSPWalkHull", 4), ("Shot", "QuakeBSPShotHull", 3)):
        upper = name.upper()
        end = hull[f"PLAYABLE_{upper}_HULL_E1M2_COLD_END"]
        packed = (data / f"Playable{name}Hull.bin").read_bytes()
        prefix = packed[:end]
        if len(prefix) != end:
            raise ValueError("truncated E1M2 cold nodes")
        gate_nodes = ()
        if movers is not None:
            raw = (data / f"{stem}.bin").read_bytes()
            meta = json.loads((data / f"{stem}.json").read_text(encoding="utf-8"))
            tail_root = hull[f"PLAYABLE_{upper}_HULL_E1M2_TAIL_ROOT"]
            nodes, bound_planes, models = _inline_tail(raw, meta, movers, fraction)
            if len(models) == 35:
                packed_roots = _e1m2_map_mover_roots(raw, meta, packed, tail_root)
                scale = 1 << fraction
                lo, hi = -2048 * scale, 2048 * scale - 1
                m00_y = _e1m2_group_debts(nodes, bound_planes, models, 0, 7, (lo, -500 * scale, lo), (hi, hi, hi))
                m00_x = _e1m2_group_debts(nodes, bound_planes, models, 0, 7, (lo, lo, lo), (100 * scale, hi, hi))
                m07_x = _e1m2_group_debts(nodes, bound_planes, models, 7, 26, (80 * scale, lo, lo), (hi, hi, hi))
                m07_y = _e1m2_group_debts(nodes, bound_planes, models, 7, 26, (lo, lo, lo), (hi, -1020 * scale, hi))
                m07_18_x = _e1m2_group_debts(nodes, bound_planes, models, 7, 19, (-340 * scale, lo, lo), (hi, hi, hi))
                m07_18_y = _e1m2_group_debts(nodes, bound_planes, models, 7, 19, (lo, lo, lo), (hi, -300 * scale, hi))
                m26_x = _e1m2_group_debts(nodes, bound_planes, models, 26, 29, (lo, lo, lo), (_M26_MAX_X * scale, hi, hi))
                m26_all = _e1m2_last_group_debts(nodes, bound_planes, models, scale)
                if all(d is not None for d in (m00_y, m00_x, m07_x, m07_y, m07_18_x, m07_18_y, m26_x, m26_all)):
                    m07_node, m19_node, m26_node, m29_node = (
                        packed_roots[7], packed_roots[19], packed_roots[26], packed_roots[29]
                    )
                    if m07_node < end and m26_node < end:
                        gate_nodes = (m07_node, m26_node)
                        bias = lambda v: ((v * scale) ^ 0x7FFF) & 0xFFFF
                        group_values.update({
                            f"E1M2_{upper}_M07_NODE": m07_node,
                            f"E1M2_{upper}_M19_NODE": m19_node,
                            f"E1M2_{upper}_M26_NODE": m26_node,
                            f"E1M2_{upper}_M29_NODE": m29_node,
                            f"E1M2_{upper}_M00_Y_HI": bias(-500),
                            f"E1M2_{upper}_M00_X_LO": bias(100),
                            f"E1M2_{upper}_M00_DEBT": max(m00_y[0], m00_x[0]),
                            f"E1M2_{upper}_M00_REP": max(m00_y[1], m00_x[1]),
                            f"E1M2_{upper}_M00_STACK": max(m00_y[2], m00_x[2]),
                            f"E1M2_{upper}_M07_X_HI": bias(80),
                            f"E1M2_{upper}_M07_DEBT": m07_x[0],
                            f"E1M2_{upper}_M07_REP": m07_x[1],
                            f"E1M2_{upper}_M07_STACK": m07_x[2],
                            f"E1M2_{upper}_M07_Y_LO": bias(-1020),
                            f"E1M2_{upper}_M07_Y_DEBT": m07_y[0],
                            f"E1M2_{upper}_M07_Y_REP": m07_y[1],
                            f"E1M2_{upper}_M07_Y_STACK": m07_y[2],
                            f"E1M2_{upper}_M07_18_X_HI": bias(-340),
                            f"E1M2_{upper}_M07_18_X_DEBT": m07_18_x[0],
                            f"E1M2_{upper}_M07_18_X_REP": m07_18_x[1],
                            f"E1M2_{upper}_M07_18_X_STACK": m07_18_x[2],
                            f"E1M2_{upper}_M07_18_Y_LO": bias(-300),
                            f"E1M2_{upper}_M07_18_Y_DEBT": m07_18_y[0],
                            f"E1M2_{upper}_M07_18_Y_REP": m07_18_y[1],
                            f"E1M2_{upper}_M07_18_Y_STACK": m07_18_y[2],
                            f"E1M2_{upper}_M26_X_LO": bias(_M26_MAX_X),
                            f"E1M2_{upper}_M26_WEST_X": bias(_M26_WEST_MAX_X),
                            f"E1M2_{upper}_M26_WEST_Y": bias(_M26_WEST_MAX_Y),
                            f"E1M2_{upper}_M26_DEBT": m26_x[0],
                            f"E1M2_{upper}_M26_REP": m26_x[1],
                            f"E1M2_{upper}_M26_STACK": m26_x[2],
                            f"E1M2_{upper}_M29_Y_HI": bias(_M26_NORTH_MIN_Y),
                            f"E1M2_{upper}_M26_ALL_DEBT": m26_all[0],
                            f"E1M2_{upper}_M26_ALL_REP": m26_all[1],
                            f"E1M2_{upper}_M26_ALL_STACK": m26_all[2],
                        })
                        if name == "Shot":
                            shot_values = _e1m2_shot_group_prefix(nodes, bound_planes, models, group_values)
                            shot_values.update(_e1m2_shot_south(nodes, bound_planes, models, group_values))
                            shot_values.update(e1m2_actor_rooms(raw, meta, movers))
        shot_static_first = name == "Shot" and movers is not None and len(models) == 35 and bool(gate_nodes)
        dispatch = _index_movers(
            prefix, planes[f"QC_E1M2_Q{fraction}_FIRST"], planes[f"QC_E1M2_Q{fraction}_BYTES"],
            group_nodes=() if shot_static_first else gate_nodes,
        )
        if shot_static_first:
            planes_off = hull["PLAYABLE_SHOT_HULL_PLANES"]
            dispatch = _unchain_e1m2_shot_movers(
                dispatch + packed[end:planes_off], packed_roots, tail_root, planes_off,
            )
            outputs["Data/PlayableShotMoverBoxes.bin"] = _e1m2_shot_mover_boxes(
                nodes, bound_planes, models, packed_roots,
            )
            shot_values.update(e1m2_sight_boxes(raw, meta))
            shot_values["PLAYABLE_E1M2_SHOT_STATIC_FIRST"] = 1
            shot_values["PLAYABLE_E1M2_SHOT_MOVER_BOXES_OFF"] = _E1M2_SHOT_MOVER_BOXES_OFF
        outputs[f"Data/Playable{name}Dispatch.bin"] = dispatch
    if movers is not None:
        if len(group_values) == 70:
            group_values["PLAYABLE_E1M2_MOVER_GROUPS"] = 1
            group_values.update(shot_values)
        return outputs, group_values
    return outputs


def prepare_inline_walk_hull(example, *, check=False, submit_coarse=None):
    data = example / "Data"
    meta = json.loads((data / "QuakeBSPWalkHull.json").read_bytes())
    outputs = None
    if meta["schema"] == "quake-e1m1-walk-hull-v1" and meta.get("exitMoverModels"):
        gameplay = json.loads((data / "QuakeBSPQuakeCGameplay.json").read_bytes())
        machinery = gameplay.get("stockExitMachinery") or {}
        shot = json.loads((data / "QuakeBSPShotHull.json").read_bytes())
        if machinery.get("secretDoors") and "silverKey" not in machinery and shot.get("exitMoverModels"):
            outputs = _cached_e1m1_hulls(data, Workspace.discover().root, submit_coarse=submit_coarse)
    if outputs is None:
        if submit_coarse is not None:
            raise ValueError("experimental coarse support requires verified E1M1 hull inputs")
        outputs = _derive_inline_walk_hull_outputs(data)
    _write_derived_hulls(data, outputs, check)


def _cached_e1m1_hulls(data, workspace, *, submit_coarse=None):
    inputs = {name: (data / name).read_bytes() for name in E1M1_HULL_INPUTS}
    # Keep visibility and other renderer changes out of the collision proof.
    # The producer sees only these fields, so new dependencies fail closed.
    metadata = json.loads(inputs["QuakeBSPMetadata.json"])
    world = metadata["world"]
    inputs["QuakeBSPMetadata.json"] = json.dumps({
        "source": {"bsp_sha256": metadata["source"]["bsp_sha256"]},
        "world": {"quantization": {"origin": world["quantization"]["origin"]},
                  "source_bounds": world["source_bounds"]},
    }, sort_keys=True).encode()
    identity = {
        "schema": "quake-e1m1-derived-hulls-v2",
        "python": list(version_info[:3]),
        "inputs": {name: sha256(payload).hexdigest() for name, payload in inputs.items()},
        "generator": code_identity([Path(__file__)], workspace / "tools"),
    }

    def produce(folder):
        # Derive from the same input bytes used for the key even if staging changes.
        with TemporaryDirectory(prefix="quake-hull-") as temporary:
            snapshot = Path(temporary)
            for name, payload in inputs.items():
                (snapshot / name).write_bytes(payload)
            if submit_coarse is None:
                outputs = _derive_inline_walk_hull_outputs(snapshot)
            else:
                outputs = _derive_inline_walk_hull_outputs(snapshot, submit_coarse=submit_coarse)
        if outputs.keys() != E1M1_HULL_OUTPUTS:
            raise ValueError("unexpected E1M1 collision proof outputs")
        _write_derived_hulls(folder, outputs, False)

    cache = CaptureCache(primary_checkout(workspace) / "tmp/cache/quake-playable-hulls")
    result = cache.get_or_create(identity, produce)
    folder = result["directory"]
    if {path.name for path in folder.iterdir()} != E1M1_HULL_OUTPUTS:
        raise ValueError("incomplete E1M1 collision proof cache entry")
    return {name: (folder / name).read_bytes() for name in sorted(E1M1_HULL_OUTPUTS)}


def _derive_inline_walk_hull_outputs(data, *, submit_coarse=None):
    payload = (data / "QuakeBSPWalkHull.bin").read_bytes()
    meta = json.loads((data / "QuakeBSPWalkHull.json").read_bytes())
    gameplay = {}
    if meta.get("axialMoverModels") or meta.get("exitMoverModels"):
        gameplay = json.loads((data / "QuakeBSPQuakeCGameplay.json").read_bytes())
    exit_machinery = gameplay.get("stockExitMachinery") or {}
    e1m2_movers = "silverKey" in exit_machinery and "platforms" not in exit_machinery
    secret_doors = exit_machinery.get("secretDoors")
    shot_source = data / "QuakeBSPShotHull.bin"
    shot_size = shot_source.stat().st_size
    outputs = {}
    shot_constants = None
    if meta["schema"] == "quake-e1m1-walk-hull-v1" or e1m2_movers:
        shot_meta = json.loads(shot_source.with_suffix(".json").read_bytes())
        shot_payload = shot_source.read_bytes()
        point_mover_tail = bool(shot_meta.get("exitMoverModels") and secret_doors)
        shot, shot_constants = derive_inline_walk_hull(shot_payload, shot_meta, secret_doors=secret_doors,
                                                        point_mover_tail=point_mover_tail)
        if shot_meta["schema"] == "quake-e1m1-shot-hull-v1" and shot_meta.get("exitMoverModels"):
            shot, shot_constants = order_e1m1_shot_axes(shot, shot_constants)
        elif e1m2_movers:
            shot, shot_constants = order_e1m2_inline_axes(shot, shot_constants, shot_meta)
        outputs["PlayableShotHull.bin"] = shot
        shot_size = len(shot)
        if e1m2_movers and shot_size + 2 * meta["planes"] > 0x8000:
            # The split walk tail follows the shot hull. Keep the full
            # certificate input, trimming only proven unused words in ROM.
            from snes_tooling.quake.quake_castle_clear_boxes import _check_space
            _check_space(shot, shot_meta["nodes"], shot_meta["planes"])
            shot_size = 0x8000 - 2 * meta["planes"]
            if shot_size < shot_constants["PLAYABLE_WALK_HULL_THIRD"]:
                raise ValueError("castle walk tail overlaps live shot planes")
            shot_constants["PLAYABLE_WALK_HULL_STORED_BYTES"] = shot_size
    walk, constants = derive_inline_walk_hull(
        payload, meta, shot_size=shot_size, secret_doors=secret_doors)
    if e1m2_movers and "PLAYABLE_WALK_HULL_EXIT_GUARD" not in constants:
        walk, constants = order_e1m2_inline_axes(walk, constants, meta)
    if "PLAYABLE_WALK_HULL_EXIT_GUARD" in constants:
        walk, constants = order_e1m1_walk_axes(walk, constants, meta)
        brush_constants = integer_definitions((data / "QuakeBSPBrushAssets.i").read_text(encoding="ascii"))
        table, budget, stack = build_walk_tail(payload, meta, brush_constants, gameplay)
        outputs["PlayableWalkTail.bin"] = table
        outputs["PlayableGruntFloor.bin"] = build_floor_table(payload, meta, brush_constants, gameplay)
        constants.update(PLAYABLE_E1M1_WALK_TAIL_BYTES=len(table),
                         PLAYABLE_E1M1_WALK_TAIL_DEBT=budget,
                         PLAYABLE_E1M1_WALK_TAIL_STACK=stack)
        walk, rows = inline_e1m1_moving_ranks(walk, constants, fraction_bits=meta["positionFractionBits"])
        outputs["PlayableWalkMovingRanks.bin"] = rows
        constants["PLAYABLE_WALK_MOVING_RANK_BYTES"] = len(rows)
    outputs["PlayableWalkHull.bin"] = walk
    if shot_constants is not None:
        if shot_meta.get("exitMoverModels"):
            geometry = json.loads((data / "QuakeBSPMetadata.json").read_bytes())
            mover_inputs = None
            if point_mover_tail:
                brush_constants = integer_definitions((data / "QuakeBSPBrushAssets.i").read_text(encoding="ascii"))
                mover_inputs = (shot_payload, brush_constants, gameplay)
                constants.update(e1m1_actor_rooms(shot_payload, shot_meta, brush_constants, gameplay))
            grid, resume_constants = _shot_resume_grid(
                outputs["PlayableShotHull.bin"], shot_constants, geometry, shot_meta,
                mover_tail_inputs=mover_inputs)
            if point_mover_tail:
                mask_start = resume_constants.pop("PLAYABLE_SHOT_TAIL_MASK_OFFSET")
                packed, dictionary = pack_column_masks(grid[mask_start:])
                outputs["PlayableShotTailMask.bin"] = packed + dictionary
                if dictionary:
                    resume_constants["PLAYABLE_SHOT_TAIL_PACKED_BYTES"] = len(packed)
                    resume_constants["PLAYABLE_SHOT_TAIL_DICTIONARY_BYTES"] = len(dictionary)
                grid = grid[:mask_start]
                resume_constants["PLAYABLE_SHOT_RESUME_BYTES"] = len(grid)
            if len(outputs["PlayableShotHull.bin"]) + len(grid) > 0x8000:
                raise ValueError("point-hull resume grid exceeds its halfbank")
            outputs["PlayableShotResume.bin"] = grid
            constants.update(resume_constants)
            shot, shot_constants, bounds, directory_size = inline_e1m1_shot_bounds(shot, shot_constants)
            outputs["PlayableShotHull.bin"] = shot
            outputs["PlayableShotObliqueBounds.bin"] = bounds
            shot, rows = inline_e1m1_moving_ranks(shot, shot_constants, fraction_bits=shot_meta["positionFractionBits"])
            outputs["PlayableShotHull.bin"] = shot
            outputs["PlayableShotMovingRanks.bin"] = rows
            pair, pair_constants = _shot_pair_resume(shot, shot_constants,
                                                     resume_constants["PLAYABLE_SHOT_RESUME_VISITS"])
            outputs["PlayableShotPair.bin"] = pair
            constants.update(pair_constants)
            if point_mover_tail and len(shot_meta["modelRanges"]) == 32:
                from snes_tooling.quake.quake_playable_footing import _plane_bounds

                raw_shot_nodes = tuple(iter_unpack("<3H", shot_payload[: shot_meta["nodes"] * 6]))
                bound_planes = _plane_bounds(shot_payload, raw_shot_nodes, shot_meta, brush_constants, gameplay)
                packed_roots, exit_guard_off = _e1m1_map_mover_roots(
                    shot_payload, shot_meta, shot, shot_constants["PLAYABLE_WALK_HULL_ROOT"],
                )
                shot = _unchain_e1m1_shot_movers(
                    shot, packed_roots, exit_guard_off, shot_constants["PLAYABLE_WALK_HULL_PLANES"],
                )
                outputs["PlayableShotHull.bin"] = shot
                outputs["PlayableShotMoverBoxes.bin"] = _e1m1_shot_mover_boxes(
                    raw_shot_nodes, bound_planes, shot_meta["modelRanges"][1:], packed_roots,
                )
                constants["PLAYABLE_E1M1_SHOT_STATIC_FIRST"] = 1
                constants["PLAYABLE_E1M1_SHOT_MOVER_BOXES_OFF"] = _E1M1_SHOT_MOVER_BOXES_OFF
            constants["PLAYABLE_SHOT_MOVING_RANK_BYTES"] = len(rows)
            constants["PLAYABLE_SHOT_OBLIQUE_DIRECTORY_BYTES"] = directory_size
            constants["PLAYABLE_SHOT_OBLIQUE_BYTES"] = len(bounds)
            if secret_doors:
                support, support_constants = build_e1m1_footing(data, shot_payload, shot_meta, submit_coarse=submit_coarse)
                outputs["PlayableShotSupport.bin"] = support
                constants.update(support_constants)
        if shot_constants.pop("PLAYABLE_WALK_HULL_OBLIQUE_BOUND", 0):
            constants["PLAYABLE_POINT_OBLIQUE_BOUND"] = 1
        constants.update({name.replace("WALK", "SHOT"): value for name, value in shot_constants.items()})
    header = "".join(f"{name} = {value}\n" for name, value in constants.items()).encode("ascii")
    outputs["PlayableWalkHull.i"] = header
    if e1m2_movers:
        sizes = {}
        hulls = {4: (payload, meta), 3: (shot_payload, shot_meta)}
        for name, fraction in (("Walk", 4), ("Shot", 3)):
            table, first, size = _e1m2_mover_plane_table(*hulls[fraction], gameplay, fraction)
            outputs[f"PlayableE1M2Mover{name}.bin"] = table
            sizes[f"QC_E1M2_Q{fraction}_TABLE_BYTES"] = len(table)
            sizes[f"QC_E1M2_Q{fraction}_FIRST"] = first
            sizes[f"QC_E1M2_Q{fraction}_BYTES"] = size
        outputs["PlayableE1M2Tail.bin"] = build_e1m2_tail(hulls, exit_machinery["movers"])
        outputs["PlayableE1M2MoverPlanes.i"] = "".join(
            f"{name} = {value}\n" for name, value in sizes.items()).encode("ascii")
    return outputs


def prepare_compact_point_hull(example, *, check=False):
    data = example / "Data"
    source = data / "QuakeBSPShotHull.bin"
    metadata = json.loads(source.with_suffix(".json").read_bytes())
    payload, constants = derive_inline_walk_hull(source.read_bytes(), metadata, compact_point=True)
    header = "".join(f"{name.replace('WALK', 'SHOT')} = {value}\n"
                     for name, value in constants.items()).encode("ascii")
    _write_derived_hulls(data, {"PlayableShotHull.bin": payload, "PlayableShotHull.i": header}, check)


def _write_derived_hulls(data, outputs, check):
    for name, content in outputs.items():
        path = data / name
        if path.is_file() and path.read_bytes() == content:
            continue
        if check:
            raise ValueError(f"stale derived playable walk hull: {name}")
        path.write_bytes(content)
