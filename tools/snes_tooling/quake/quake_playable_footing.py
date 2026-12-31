"""Certify stock E1M1 actor footing over complete Q3 cells and mover sweeps."""

from collections import Counter, defaultdict
from functools import cache
from hashlib import sha256
from itertools import groupby, product
import json
from pathlib import Path
from struct import iter_unpack, pack, unpack_from
from sys import version_info
from tempfile import TemporaryDirectory

from snes_tooling.quake.quake_capture_cache import CaptureCache, code_identity
from snes_tooling.quake.quake_include_scalars import integer_definitions
from snes_tooling.quake.quake_hull_format import (
    E1M1_EXIT_MOVER_SWEEPS, PLANE_OFFSET_MASK, SECRET_MODELS, SECRET_SELECTOR_BASE,
    secret_axis_translation_bounds,
)
from snes_tooling.workspace import Workspace, primary_checkout


CELL = 128
PROBE_DEPTH = 36 * 8
EDGE_DEPTH = 34 * 8
RADII = (128, 256)
AXES = ((0, 1), (0, 2), (1, 2), (0,), (1,), (2,), (2,), (0,))
# Each constituent pack fits the original cartridge footprint. The upper-ROM
# table coalesces their proven cells, using the same native rectangle format.
ROW_BUDGET = 150
WIDE_ROWS = 148
FINE_SUPPORT_INPUTS = (
    "QuakeBSPShotHull.bin", "QuakeBSPShotHull.json", "QuakeBSPBrushAssets.i",
    "QuakeBSPQuakeCGameplay.json", "PlayableShotSupport.bin",
)
FINE_SUPPORT_PAYLOAD = "PlayableShotFineSupport.bin"
FINE_SUPPORT_INCLUDE = "PlayableShotFineSupport.i"


def _plane_bounds(payload, nodes, meta, constants, gameplay):
    bits = meta["positionFractionBits"]
    scale = 1 << bits
    travel_divisor = 64 // scale

    def down(name):
        return -((constants[name] + travel_divisor - 1) // travel_divisor), 0

    legacy = {6: down("QC_DOOR_TRAVEL"), 7: down("QC_BUTTON_TRAVEL")}
    entrance = {2: down("QC_ENTRANCE_0_TRAVEL"),
                4: (0, constants["QC_ENTRANCE_1_TRAVEL"] // travel_divisor)}
    movers = tuple(meta["exitMoverModels"])
    secrets = gameplay["stockExitMachinery"]["secretDoors"]
    if movers != tuple(E1M1_EXIT_MOVER_SWEEPS) or tuple(row["inlineModel"] for row in secrets) != SECRET_MODELS:
        raise ValueError("footing certificate requires the linked mover order")
    plane_start = len(nodes) * 6
    selector_start = plane_start + meta["exitPlaneTable"]
    planes = {}
    for reference in {reference for reference, _, _ in nodes}:
        kind, owner, offset = reference >> 13, reference & 6, reference & PLANE_OFFSET_MASK
        first, second, distance = unpack_from("<hhi", payload, plane_start + offset)
        coeffs = [0, 0, 0]
        for axis, coefficient in zip(AXES[kind], (first, second) if kind < 3 else (1,), strict=True):
            coeffs[axis] = coefficient
        translations = (0, 0)
        if kind in legacy:
            if owner:
                raise ValueError("legacy footing plane has another mover owner")
            translations = legacy[kind]
        elif owner in entrance:
            translations = tuple(coeffs[1] * value for value in entrance[owner])
        elif owner == 6:
            selector_index = (offset - meta["exitPlaneFirst"]) // 8
            if selector_index < 0:
                raise ValueError("footing plane has no exit mover selector")
            selector = payload[selector_start + selector_index]
            if selector >= SECRET_SELECTOR_BASE:
                index, axis = divmod(selector - SECRET_SELECTOR_BASE, 2)
                if index >= len(secrets) or AXES[kind] != (axis,):
                    raise ValueError("footing plane has an invalid secret translation")
                translations = secret_axis_translation_bounds(secrets[index]["legs"], axis, bits)
            else:
                slot, lane = divmod(selector, 4)
                if slot >= len(movers) or lane > 2:
                    raise ValueError("footing plane has an invalid exit mover selector")
                axis, lower, upper = E1M1_EXIT_MOVER_SWEEPS[movers[slot]]
                if ((lane == 0 and AXES[kind] != (axis,))
                        or (lane and (kind >= 3 or AXES[kind][lane - 1] != axis))):
                    raise ValueError("footing plane has an invalid translated axis")
                translations = coeffs[axis] * lower * scale, coeffs[axis] * upper * scale
        planes[reference] = coeffs, distance + min(translations), distance + max(translations)
    return planes


def _distance_interval(plane, lower, upper):
    coefficients, distance_min, distance_max = plane
    dot_low = dot_high = 0
    for first, last, coefficient in zip(lower, upper, coefficients, strict=True):
        a, b = first * coefficient, last * coefficient
        dot_low += min(a, b)
        dot_high += max(a, b)
    if min(dot_low, dot_low - distance_max) < -(1 << 31) or max(dot_high, dot_high - distance_min) >= 1 << 31:
        raise ValueError("footing certificate would overflow the point-trace distance")
    return dot_low - distance_max, dot_high - distance_min


def _uniform_contents(nodes, planes, low, high, *, solid):
    @cache
    def visit(node):
        if node >= 0x8000:
            return (node != 0xFFFF) == solid
        reference, front, back = nodes[node // 6]
        first, last = _distance_interval(planes[reference], low, high)
        return (last < 0 or visit(front)) and (first >= 0 or visit(back))

    return visit(0)


def _vertical_child_windows(normal_z, first, last, lo, hi, drop=PROBE_DEPTH):
    """Bound the native Q12 interval and possible push for each child."""
    whole = lo, hi
    if normal_z == 0:
        # Each individual ray and frozen mover pose selects exactly one side.
        return whole if last >= 0 else None, whole if first < 0 else None, False

    # For fixed XY and a shared drop the distance change is the same for
    # every start in this cell. Zero is front at either endpoint.
    denominator = drop * abs(normal_z)
    if normal_z > 0:
        near_only = last >= denominator
        far_only = first < 0
        lower, upper = max(first, 0), min(last, denominator - 1)
    else:
        near_only = first < -denominator
        far_only = last >= 0
        lower, upper = max(-last, 1), min(-first, denominator)

    near = whole if near_only else None
    far = whole if far_only else None
    may_push = False
    if lower <= upper:
        # WalkFraction uses the original endpoints at every node. The near
        # subtree is visited at lo < crossing, the far subtree at crossing <= hi.
        earliest = lower * 4096 // denominator
        latest = upper * 4096 // denominator
        if latest > lo and not near_only:
            near = lo, min(hi, latest)
        if earliest <= hi and not far_only:
            far = max(lo, earliest), hi
        may_push = max(earliest, lo + 1) <= min(latest, hi)
    if normal_z > 0:
        return near, far, may_push
    return far, near, may_push


def _vertical_trace_budget(nodes, planes, x, y, feet, height, stack_limit, xy_size=CELL, *, drop=PROBE_DEPTH):
    low = x, y, feet - drop
    high = x + xy_size - 1, y + xy_size - 1, feet + height - 1
    if min(low) < -32768 or max(high) > 32767:
        return None

    @cache
    def start_distances(reference):
        plane = planes[reference]
        # The cartridge evaluates both full endpoints even in a clipped child.
        _distance_interval(plane, low, high)
        return _distance_interval(plane, (x, y, feet), high)

    @cache
    def traversal_bound(node, lo, hi):
        if node >= 0x8000:
            return 1, 0
        reference, front, back = nodes[node // 6]
        first, last = start_distances(reference)
        front_window, back_window, may_push = _vertical_child_windows(
            planes[reference][0][2], first, last, lo, hi, drop)
        a, depth_a = traversal_bound(front, *front_window) if front_window is not None else (0, 0)
        b, depth_b = traversal_bound(back, *back_window) if back_window is not None else (0, 0)
        visits = a + b if may_push else max(a, b)
        return 1 + visits, max(depth_a, depth_b) + int(may_push)

    visits, depth = traversal_bound(0, 0, 4096)
    return (visits, depth) if visits < 4096 and depth <= stack_limit else None


def _depth_slab(nodes, planes, x, y, feet, height, first, last, *, solid, xy_size=CELL):
    # One Q12 fraction tick moves less than one Q3 coordinate. The padding
    # includes either branch when the native crossing rounds down at a plane.
    low = x, y, feet - last - 1
    high = x + xy_size - 1, y + xy_size - 1, feet + height - first
    return _uniform_contents(nodes, planes, low, high, solid=solid)


def _support_trace_budget(nodes, planes, x, y, feet, height, stack_limit, xy_size=CELL):
    """The same solid slab lies inside both probes, but their Q12 splits differ."""
    bounds = []
    for drop in (PROBE_DEPTH, EDGE_DEPTH):
        bound = _vertical_trace_budget(nodes, planes, x, y, feet, height, stack_limit, xy_size, drop=drop)
        if bound is None:
            return None
        bounds.append(bound)
    return tuple(map(max, zip(*bounds)))


def _vertical_ray_certificate(nodes, planes, x, y, feet, stack_limit, xy_size=CELL):
    mid = PROBE_DEPTH // 2
    if _depth_slab(nodes, planes, x, y, feet, CELL, mid, mid, solid=True, xy_size=xy_size):
        return _support_trace_budget(nodes, planes, x, y, feet, CELL, stack_limit, xy_size)
    return None


def _relative_support(nodes, planes, stack_limit, xy_size=CELL):
    height = CELL // 2
    step = 9  # Each sample is an exact multiple of 128 native Q12 ticks.
    drop_limit = PROBE_DEPTH // 2

    @cache
    def first_solid(x, y, feet):
        for drop in range(0, PROBE_DEPTH + 1, step):
            if _depth_slab(nodes, planes, x, y, feet, height, drop, drop, solid=True, xy_size=xy_size):
                limits = _vertical_trace_budget(nodes, planes, x, y, feet, height, stack_limit, xy_size)
                return (drop, *limits) if limits is not None else None
        return None

    @cache
    def empty_center_depth(x, y, feet):
        for drop in range(drop_limit, 0, -step):
            if _depth_slab(nodes, planes, x, y, feet, height, 0, drop, solid=False, xy_size=xy_size):
                return drop
        return 0

    def certify(x, y, feet, radius):
        limits = []
        for start in (feet, feet + height):
            center = first_solid(x, y, start)
            if center is None:
                return None
            limits.append(center[1:])
            # The stock corner test compares hit height to the center hit
            # minus 18 units. A provably empty prefix bounds the earliest
            # center hit. A known solid sample bounds each latest corner hit.
            maximum_drop = empty_center_depth(x, y, start) + drop_limit
            for dx, dy in product((-radius, radius), repeat=2):
                corner = first_solid(x + dx, y + dy, start)
                if corner is None or corner[0] > maximum_drop:
                    return None
                limits.append(corner[1:])
        return tuple(map(max, zip(*limits, strict=True)))

    return certify


def _roster_cells(data, constants):
    edicts = (data / "QuakeBSPQuakeCEdicts.bin").read_bytes()
    field_bytes = (data / "QuakeBSPQuakeCGruntFields.bin").read_bytes()
    count = constants["QC_GRUNT_INIT_WORDS"]
    fields = [field for field, in iter_unpack("<H", field_bytes[:2 * count])]
    if len(fields) != count:
        raise ValueError("footing certificate requires all roster initializer fields")
    origin = constants["QC_FIELD_ORIGIN"]
    first = fields.index(origin)
    if fields[first:first + 3] != [origin, origin + 2, origin + 4]:
        raise ValueError("footing certificate requires consecutive edict origin fields")
    for slot in range(constants["QC_GRUNT_COUNT"]):
        address = constants["QC_GRUNT"] + slot * (len(fields) + 1) * 2
        x, y, z = unpack_from("<3h", edicts, address + 2 + first * 2)
        edict = constants["QC_GRUNT"] + slot * constants["QC_ENTITY_STRIDE"]
        radius = RADII[edict >= constants["QC_DOG_FIRST"]]
        yield x // CELL, y // CELL, (z - 24 * 8) // CELL, radius


def _runs(values):
    for _, run in groupby(enumerate(sorted(values)), key=lambda row: row[1] - row[0]):
        numbers = [value for _, value in run]
        yield numbers[0], numbers[-1]


def _rectangle_cells(box):
    z, radius, left, right, top, bottom = box
    return {(x, y, z, radius) for x, y in product(range(left, right + 1), range(top, bottom + 1))}


def _maximal_rectangles(cells):
    planes = defaultdict(lambda: defaultdict(set))
    for x, y, z, radius in cells:
        planes[z, radius][y].add(x)

    for (z, radius), rows in planes.items():
        for top in rows:
            common = rows[top].copy()
            bottom = top
            while common:
                for left, right in _runs(common):
                    span = range(left, right + 1)
                    if any(all(x in rows.get(row, ()) for x in span) for row in (top - 1, bottom + 1)):
                        continue
                    yield z, radius, left, right, top, bottom
                bottom += 1
                common.intersection_update(rows.get(bottom, ()))


def _coverage_rectangles(cells, old_boxes, row_budget=ROW_BUDGET):
    shapes = {box: _rectangle_cells(box) for box in _maximal_rectangles(cells)}
    # Grow coverage using static area only. First preserve cells from the
    # original table, then prefer the most additional proven area. Sorting
    # makes the tie break independent of Python's set iteration order.
    candidates = sorted(shapes)
    required = set().union(*(_rectangle_cells(box) for box in old_boxes))
    remaining = set(cells)
    selected = []
    while remaining and candidates and len(selected) < row_budget:
        best = max(candidates, key=lambda box: (len(required & shapes[box]), len(remaining & shapes[box])))
        if remaining.isdisjoint(shapes[best]):
            break
        selected.append(best)
        candidates.remove(best)
        required.difference_update(shapes[best])
        remaining.difference_update(shapes[best])
    return old_boxes if required else selected


def _row_run_rectangles(rows):
    vertical = defaultdict(list)
    for (z, radius, y), columns in rows.items():
        for left, right in _runs(columns):
            vertical[z, radius, left, right].append(y)
    return [(z, radius, left, right, top, bottom)
            for (z, radius, left, right), vertical_rows in vertical.items()
            for top, bottom in _runs(vertical_rows)]


COARSE_LOCAL = (9, 2)
COARSE_WIDE = (36, 12)


def _coarse_neighborhood(roster, horizontal, vertical, *, layer=None):
    if layer is not None:
        offsets = tuple(product(range(-horizontal, horizontal + 1), repeat=2))
        return {(x + dx, y + dy, layer, radius)
                for x, y, z, radius in roster if abs(z - layer) <= vertical
                for dx, dy in offsets}
    offsets = tuple(product(range(-horizontal, horizontal + 1), range(-horizontal, horizontal + 1),
                            range(-vertical, vertical + 1)))
    return {(x + dx, y + dy, z + dz, radius) for x, y, z, radius in roster for dx, dy, dz in offsets}


def _coarse_prover(geometry):
    nodes, planes, stack_limit = geometry
    @cache
    def ray(x, y, z):
        return _vertical_ray_certificate(nodes, planes, x, y, z, stack_limit)

    @cache
    def feet_may_be_empty(x, y, z):
        high = x + CELL - 1, y + CELL - 1, z + CELL - 1
        return not _uniform_contents(nodes, planes, (x, y, z), high, solid=True)

    def midpoint_support(x, y, feet, radius):
        center = ray(x, y, feet)
        if center is None:
            return None
        corners = [ray(x + dx, y + dy, feet) for dx, dy in product((-radius, radius), repeat=2)]
        if any(result is None for result in corners):
            return None
        return tuple(map(max, zip(center, *corners, strict=True)))

    relative_support = _relative_support(nodes, planes, stack_limit)

    def prove(cell, *, allow_relative):
        x, y, z, radius = cell
        px, py, feet = x * CELL, y * CELL, z * CELL
        if not feet_may_be_empty(px, py, feet):
            return None
        limits = midpoint_support(px, py, feet, radius)
        if limits is not None:
            return limits, True
        if allow_relative:
            limits = relative_support(px, py, feet, radius)
            if limits is not None:
                return limits, False
        return None

    return prove


def _prove_coarse_height(geometry, roster, layer):
    # The midpoint keys use z*CELL and the relative keys add at most CELL//2.
    # Keep both radii and both neighborhoods together to retain memo reuse.
    prove = _coarse_prover(geometry)
    local = _coarse_neighborhood(roster, *COARSE_LOCAL, layer=layer)
    wide = _coarse_neighborhood(roster, *COARSE_WIDE, layer=layer) - local
    local_proofs = {cell: proof for cell in local if (proof := prove(cell, allow_relative=True))}
    wide_proofs = {cell: proof[0] for cell in wide if (proof := prove(cell, allow_relative=False))}
    return layer, local_proofs, wide_proofs


def _parallel_coarse_proofs(geometry, roster, candidates, submit):
    horizontal, vertical = COARSE_WIDE
    heights = Counter(z + dz for _, _, z, _ in roster for dz in range(-vertical, vertical + 1))
    order = sorted(heights, key=lambda z: (-heights[z], z))
    seen = set()
    local, wide = {}, {}
    for layer, local_proofs, wide_proofs in submit(geometry, roster, order):
        if layer not in heights or layer in seen:
            raise ValueError("unexpected or repeated coarse-support height")
        if any(cell[2] != layer or cell not in candidates for cell in local_proofs):
            raise ValueError("coarse-support proof returned a cell outside its local layer")
        for cell in wide_proofs:
            x, y, z, radius = cell
            if (z != layer or cell in candidates
                    or not any(radius == r and abs(x - rx) <= horizontal and abs(y - ry) <= horizontal
                               and abs(z - rz) <= vertical for rx, ry, rz, r in roster)):
                raise ValueError("coarse-support proof returned a cell outside its wide layer")
        seen.add(layer)
        local.update(local_proofs)
        wide.update(wide_proofs)
    if seen != heights.keys():
        raise ValueError("coarse-support proof omitted a height")
    return local, wide


def build_e1m1_footing(data, payload, meta, *, submit_coarse=None):
    """Return exact coverage rectangles and constants for the native lookup."""
    constants = integer_definitions((data / "QuakeBSPBrushAssets.i").read_text(encoding="ascii"))
    gameplay = json.loads((data / "QuakeBSPQuakeCGameplay.json").read_bytes())
    if (meta["positionFractionBits"] != 3 or meta["roots"][0] != 0
            or sha256(payload).hexdigest() != meta["sha256"]):
        raise ValueError("footing certificate requires the verified raw E1M1 point hull")
    nodes = tuple(iter_unpack("<3H", payload[:meta["nodes"] * 6]))
    planes = _plane_bounds(payload, nodes, meta, constants, gameplay)
    roster = tuple(_roster_cells(data, constants))
    return _build_coarse_support((nodes, planes, meta["stackEntries"]), roster, submit_coarse)


def _build_coarse_support(geometry, roster, submit_coarse=None):
    rows = defaultdict(list)
    bounds = {}
    midpoint_cells = set()
    candidates = _coarse_neighborhood(roster, *COARSE_LOCAL)
    if submit_coarse is None:
        prove = _coarse_prover(geometry)
        locals_iter = ((cell, prove(cell, allow_relative=True)) for cell in candidates)
    else:
        local_proofs, wide_proofs = _parallel_coarse_proofs(geometry, roster, candidates, submit_coarse)
        # Match the serial local insertion order before selecting its rectangles.
        locals_iter = ((cell, local_proofs.get(cell)) for cell in candidates)
    for cell, proof in locals_iter:
        if proof is not None:
            limits, midpoint = proof
            bounds[cell] = limits
            if midpoint:
                x, y, z, radius = cell
                rows[z, radius, y].append(x)
                midpoint_cells.add(cell)

    boxes = _row_run_rectangles(rows)
    boxes.sort(key=lambda box: (-(box[3] - box[2] + 1) * (box[5] - box[4] + 1), box))
    original = boxes[:ROW_BUDGET]
    local_boxes = _coverage_rectangles(bounds, original)
    # The larger area uses the cheaper midpoint proof. Its selection and
    # the local center-relative selection depend only on static map inputs.
    if submit_coarse is None:
        for cell in _coarse_neighborhood(roster, *COARSE_WIDE) - candidates:
            proof = prove(cell, allow_relative=False)
            if proof is not None:
                midpoint_cells.add(cell)
                bounds[cell] = proof[0]
    else:
        midpoint_cells.update(wide_proofs)
        bounds.update(wide_proofs)
    wide_boxes = _coverage_rectangles(midpoint_cells, original, WIDE_ROWS)
    constituents = local_boxes + wide_boxes
    union = set().union(*map(_rectangle_cells, constituents))
    # The constituents themselves always cover the exact union within their
    # combined row count, even if greedy recompression cannot improve it.
    selected = _coverage_rectangles(union, constituents, len(constituents))
    # Keep the compact rectangles, then add every remaining proved cell.
    supplemental = defaultdict(list)
    for x, y, z, radius in bounds.keys() - union:
        supplemental[z, radius, y].append(x)
    selected.extend(_row_run_rectangles(supplemental))
    if not selected:
        raise ValueError("no E1M1 footing cells admitted")

    x_min, x_max = min(box[2] for box in selected), max(box[3] for box in selected)
    y_min, y_max = min(box[4] for box in selected), max(box[5] for box in selected)
    z_min, z_max = min(box[0] for box in selected), max(box[0] for box in selected)
    nx, ny, nz = x_max - x_min + 1, y_max - y_min + 1, z_max - z_min + 1
    if max(nx, ny, nz) > 256:
        raise ValueError("footing cell coordinates exceed byte indexes")
    records = bytearray()
    directory = []
    covered = set().union(*map(_rectangle_cells, selected))
    max_visits = max(bounds[cell][0] for cell in covered)
    max_stack = max(bounds[cell][1] for cell in covered)
    for radius, z in product(RADII, range(z_min, z_max + 1)):
        directory.append(len(records))
        for _, _, left, right, top, bottom in sorted(box for box in selected if box[:2] == (z, radius)):
            records.extend((left - x_min, right - x_min, top - y_min, bottom - y_min))
    directory.append(len(records))
    index = pack(f"<{len(directory)}H", *directory)
    if len(index) + len(records) > 0x8000:
        raise ValueError("footing table exceeds a single mapped upper-ROM bank")
    return index + records, {
        "PLAYABLE_SHOT_SUPPORT_MIN_X": x_min * CELL & 0xFFFF,
        "PLAYABLE_SHOT_SUPPORT_MIN_Y": y_min * CELL & 0xFFFF,
        "PLAYABLE_SHOT_SUPPORT_MIN_Z": z_min * CELL & 0xFFFF,
        "PLAYABLE_SHOT_SUPPORT_SPAN_X": nx * CELL,
        "PLAYABLE_SHOT_SUPPORT_SPAN_Y": ny * CELL,
        "PLAYABLE_SHOT_SUPPORT_SPAN_Z": nz * CELL,
        "PLAYABLE_SHOT_SUPPORT_HEIGHTS": nz,
        "PLAYABLE_SHOT_SUPPORT_DIRECTORY_BYTES": len(index),
        "PLAYABLE_SHOT_SUPPORT_BYTES": len(index) + len(records),
        "PLAYABLE_SHOT_SUPPORT_MAX_VISITS": max_visits,
        "PLAYABLE_SHOT_SUPPORT_MAX_STACK": max_stack,
        "PLAYABLE_SHOT_SUPPORT_CELLS": len(covered),
    }


def _support_cell_origin(constants, prefix):
    words = (constants[f"{prefix}_MIN_{axis}"] for axis in "XYZ")
    return tuple((value - 0x10000 if value >= 0x8000 else value) // CELL for value in words)


def _unpack_support_cells(support, constants):
    prefix = "PLAYABLE_SHOT_SUPPORT"
    x0, y0, z0 = _support_cell_origin(constants, prefix)
    size = constants[f"{prefix}_DIRECTORY_BYTES"]
    directory = [value for value, in iter_unpack("<H", support[:size])]
    payload = support[size:]
    buckets = product(RADII, range(z0, z0 + constants[f"{prefix}_HEIGHTS"]))
    covered = set()
    for (radius, z), first, end in zip(buckets, directory[:-1], directory[1:], strict=True):
        for left, right, top, bottom in iter_unpack("<4B", payload[first:end]):
            covered.update(_rectangle_cells((z, radius, left + x0, right + x0, top + y0, bottom + y0)))
    return covered


def _load_footing_proof(data):
    payload = (data / "QuakeBSPShotHull.bin").read_bytes()
    meta = json.loads((data / "QuakeBSPShotHull.json").read_bytes())
    constants = integer_definitions((data / "QuakeBSPBrushAssets.i").read_text(encoding="ascii"))
    gameplay = json.loads((data / "QuakeBSPQuakeCGameplay.json").read_bytes())
    if (meta["positionFractionBits"] != 3 or meta["roots"][0] != 0
            or sha256(payload).hexdigest() != meta["sha256"]):
        raise ValueError("footing support requires the verified raw E1M1 point hull")
    nodes = tuple(iter_unpack("<3H", payload[:meta["nodes"] * 6]))
    planes = _plane_bounds(payload, nodes, meta, constants, gameplay)
    return nodes, planes, meta["stackEntries"]


def build_e1m1_corner_support(data, support_constants):
    """Certify individual late-footing rays using only the authored geometry."""
    nodes, planes, stack_limit = _load_footing_proof(data)
    support = _unpack_support_cells((data / "PlayableShotSupport.bin").read_bytes(), support_constants)
    fringe = {(x + dx, y + dy, z, radius) for x, y, z, radius in support
              for dx, dy in product(range(-2, 3), repeat=2)} - support
    weights = Counter()
    for x, y, z, radius in fringe:
        low = x * CELL, y * CELL, z * CELL
        high = tuple(value + CELL - 1 for value in low)
        if not _uniform_contents(nodes, planes, low, high, solid=True):
            for dx, dy in product((-radius // CELL, radius // CELL), repeat=2):
                weights[x + dx, y + dy, z, 0] += 1
    limits = {cell: proof for cell in weights
              if (proof := _vertical_ray_certificate(nodes, planes, *(n * CELL for n in cell[:3]),
                                                      stack_limit)) is not None}
    shapes = {box: _rectangle_cells(box) for box in sorted(_maximal_rectangles(limits))}
    remaining = Counter({cell: weights[cell] for cell in limits})
    selected = []
    for _ in range(84):
        best = max(shapes, key=lambda box: sum(remaining[cell] for cell in shapes[box]))
        cells = shapes.pop(best)
        if not any(remaining[cell] for cell in cells):
            break
        selected.append(best)
        for cell in cells:
            remaining.pop(cell, None)
        if not remaining or not shapes:
            break
    if not selected:
        raise ValueError("no E1M1 corner support rectangles")
    covered = set().union(*map(_rectangle_cells, selected))
    origins = tuple(min(cell[index] for cell in covered) for index in range(3))
    extents = tuple(max(cell[index] for cell in covered) - origins[index] + 1 for index in range(3))
    if max(extents) > 256:
        raise ValueError("corner support coordinates exceed byte-relative range")
    x0, y0, z0 = origins
    directory, records = bytearray(), bytearray()
    for z in range(z0, z0 + extents[2]):
        directory.append(len(records) // 4)
        for _, _, left, right, top, bottom in sorted(box for box in selected if box[0] == z):
            records.extend((left - x0, right - x0, top - y0, bottom - y0))
    directory.append(len(records) // 4)
    fields = {f"SHOT_CORNER_MIN_{axis}": (origin * CELL) & 0xFFFF
              for axis, origin in zip("XYZ", origins, strict=True)}
    fields.update({f"SHOT_CORNER_SPAN_{axis}": extent * CELL
                   for axis, extent in zip("XYZ", extents, strict=True)})
    fields.update(SHOT_CORNER_DIRECTORY_BYTES=len(directory), SHOT_CORNER_RECTANGLE_BYTES=len(records),
                  SHOT_CORNER_MAX_VISITS=max(limits[cell][0] for cell in covered),
                  SHOT_CORNER_MAX_STACK=max(limits[cell][1] for cell in covered))
    include = "".join(f"{key} = {value}\n" for key, value in fields.items()).encode("ascii")
    return bytes(directory + records), include


def build_e1m1_fine_support(data, support_constants):
    """Build or reuse the verified E1M1 fine-footing table and assembler include."""
    workspace = Workspace.discover().root
    inputs = {name: (data / name).read_bytes() for name in FINE_SUPPORT_INPUTS}
    constants = dict(support_constants)
    source = Path(__file__).resolve()
    identity = {
        "schema": "quake-e1m1-fine-support-v1",
        "python": list(version_info[:3]),
        "inputs": {name: sha256(payload).hexdigest() for name, payload in inputs.items()},
        "supportConstants": constants,
        "generator": code_identity([source], source.parents[2]),
    }

    def produce(folder):
        # Stage from exactly the bytes hashed above, even if the input files change.
        with TemporaryDirectory(prefix="quake-fine-support-") as temporary:
            snapshot = Path(temporary)
            for name, payload in inputs.items():
                (snapshot / name).write_bytes(payload)
            payload, include = _build_e1m1_fine_support(snapshot, constants)
        (folder / FINE_SUPPORT_PAYLOAD).write_bytes(payload)
        (folder / FINE_SUPPORT_INCLUDE).write_bytes(include)

    cache = CaptureCache(primary_checkout(workspace) / "tmp/cache/quake-playable-fine-support")
    folder = cache.get_or_create(identity, produce)["directory"]
    if {path.name for path in folder.iterdir()} != {FINE_SUPPORT_PAYLOAD, FINE_SUPPORT_INCLUDE}:
        raise ValueError("incomplete E1M1 fine-footing proof cache entry")
    return (folder / FINE_SUPPORT_PAYLOAD).read_bytes(), (folder / FINE_SUPPORT_INCLUDE).read_bytes()


def _build_e1m1_fine_support(data, support_constants):
    """Certify four horizontal child cells at each coarse fringe coordinate."""
    from snes_tooling.quake.quake_mdl_schedule import client_fine_stripes, fine_support_parallel

    geometry = _load_footing_proof(data)
    coarse = _unpack_support_cells((data / "PlayableShotSupport.bin").read_bytes(), support_constants)
    offsets = tuple(product(range(-1, 2), repeat=2))
    fringe = {(x + dx, y + dy, z, radius) for x, y, z, radius in coarse for dx, dy in offsets} - coarse
    if fine_support_parallel():
        masks, limits = _parallel_fine_masks(geometry, fringe, client_fine_stripes)
    else:
        masks, limits = _prove_fine_cells(geometry, fringe)
    return _encode_fine_support(masks, limits)


def _parallel_fine_masks(geometry, fringe, submit):
    layers = defaultdict(list)
    for cell in fringe:
        layers[cell[2]].append(cell)
    # Keep both radii together. Midpoint/relative memo keys can only use
    # z*CELL or z*CELL + CELL//2, so no existing memoization crosses a layer.
    order = sorted(layers, key=lambda z: (-len(layers[z]), z))
    batches = [sorted(layers[z]) for z in order]
    masks, limits = {}, (0, 0)
    for batch, (layer_masks, layer_limits) in zip(batches, submit(geometry, batches), strict=True):
        if not layer_masks.keys() <= set(batch):
            raise ValueError("fine-support proof returned a cell outside its layer")
        masks.update(layer_masks)
        limits = tuple(map(max, zip(limits, layer_limits, strict=True)))
    return masks, limits


def _prove_fine_cells(geometry, cells):
    nodes, planes, stack_limit = geometry
    width = CELL // 2
    limits = [0, 0]
    masks = {}
    relative = _relative_support(nodes, planes, stack_limit, width)

    @cache
    def midpoint_ray(x, y, feet):
        return _vertical_ray_certificate(nodes, planes, x, y, feet, stack_limit, width)

    for x, y, z, radius in cells:
        mask = 0
        for sy, sx in product(range(2), repeat=2):
            px, py, feet = x * CELL + sx * width, y * CELL + sy * width, z * CELL
            high = px + width - 1, py + width - 1, feet + CELL - 1
            if _uniform_contents(nodes, planes, (px, py, feet), high, solid=True):
                continue
            corners = ((px + dx, py + dy, feet) for dx, dy in product((-radius, radius), repeat=2))
            proofs = [midpoint_ray(px, py, feet), *(midpoint_ray(*corner) for corner in corners)]
            proof = tuple(map(max, zip(*proofs, strict=True))) if all(proofs) else relative(px, py, feet, radius)
            if proof is not None:
                mask |= 1 << (2 + sy * 2 + sx)
                limits = list(map(max, zip(limits, proof, strict=True)))
        if mask:
            masks[x, y, z, radius] = mask

    return masks, tuple(limits)


def _encode_fine_support(masks, limits):
    if not masks:
        raise ValueError("no E1M1 fine footing cells admitted")
    origins = tuple(min(cell[index] for cell in masks) for index in range(3))
    extents = tuple(max(cell[index] for cell in masks) - origins[index] + 1 for index in range(3))
    if max(extents) > 256:
        raise ValueError("fine footing coordinates exceed byte-relative range")
    x0, y0, z0 = origins
    buckets = defaultdict(list)
    for (x, y, z, radius), mask in masks.items():
        buckets[radius, z].append((((x - x0) << 8) | (y - y0), mask))
    directory, keys, children = [], bytearray(), bytearray()
    for bucket in product(RADII, range(z0, z0 + extents[2])):
        directory.append(len(keys))
        for key, mask in sorted(buckets[bucket]):
            keys.extend(pack("<H", key))
            children.append(mask)
    directory.append(len(keys))
    index = pack(f"<{len(directory)}H", *directory)
    payload = index + keys + children + b"\x00"
    if len(payload) > 0x8000:
        raise ValueError("fine footing table exceeds a ROM halfbank")
    fields = {f"SHOT_FINE_MIN_{axis}": (origin * CELL) & 0xFFFF
              for axis, origin in zip("XYZ", origins, strict=True)}
    fields.update({f"SHOT_FINE_SPAN_{axis}": extent * CELL
                   for axis, extent in zip("XYZ", extents, strict=True)})
    fields.update(SHOT_FINE_HEIGHTS=extents[2], SHOT_FINE_DIRECTORY_BYTES=len(index),
                  SHOT_FINE_KEY_BYTES=len(keys), SHOT_FINE_MASK_BYTES=len(children),
                  SHOT_FINE_MAX_VISITS=limits[0], SHOT_FINE_MAX_STACK=limits[1])
    include = "".join(f"{key} = {value}\n" for key, value in fields.items()).encode("ascii")
    return payload, include
