"""Prove certified E1M2 Q4 flat-floor rectangles for horizontal actor sweeps."""

from hashlib import sha256
from itertools import product
import json
from pathlib import Path
from struct import pack, unpack_from
from sys import version_info

from snes_tooling.quake.quake_capture_cache import CaptureCache, code_identity
from snes_tooling.quake.quake_playable_footing import AXES, _coverage_rectangles
from snes_tooling.quake.quake_point_tail_certificate import _inline_tail, cell_debts, side_bounds
from snes_tooling.workspace import Workspace, primary_checkout


CELL = 16 * 16                  # 16 Quake units in Q4.
STEP = 18 * 16                  # Stock GRUNT_STEP drop in Q4.
SOLID = 0xFFFE
VISIT_LIMIT = 4096              # E1M2 QC_BASIC_GAMEPLAY WALK_MAX_NODES_PER_TRACE.
ROW_LIMIT = 120
SEED_RADIUS = 19  # Join neighboring patrol areas before selecting rectangles.
_INPUT_FILES = (
    "QuakeBSPWalkHull.bin",
    "QuakeBSPWalkHull.json",
    "QuakeBSPQuakeCGameplay.json",
    "QuakeBSPMetadata.json",
)


def _walk_hull_with_models(raw, meta, movers):
    if (meta["positionFractionBits"] != 4 or meta["roots"][0] != 0
            or sha256(raw).hexdigest() != meta["sha256"]):
        raise ValueError("E1M2 walk floors require the verified Q4 hull")
    nodes, mover_bounds, models = _inline_tail(raw, meta, movers, 4)
    plane_base = len(nodes) * 6
    tail_root = models[0]["root"]
    exact_planes = {}
    for ref, _, _ in nodes[:tail_root // 6]:
        if ref in exact_planes:
            continue
        tag, offset = ref >> 13, ref & 0x1FF8
        if tag > 5 or ref & 7 or offset >= meta["planes"] * 8:
            raise ValueError("unsupported E1M2 static walk plane")
        a, b, distance = unpack_from("<hhi", raw, plane_base + offset)
        normal = [0, 0, 0]
        for axis, value in zip(AXES[tag], (a, b) if tag < 3 else (1,), strict=True):
            normal[axis] = value
        exact_planes[ref] = (normal, distance, distance)
    padded_world = {
        ref: (n, d - 2 * sum(map(abs, n)), d + 2 * sum(map(abs, n)))
        for ref, (n, d, _) in exact_planes.items()
    }
    return nodes, exact_planes, padded_world, mover_bounds, models


def certify_flat_box(nodes, exact_planes, padded_world, mover_bounds, models,
                     x0, x1, y0, y1, z, stack_limit, visit_limit=VISIT_LIMIT, *, player=False,
                     button_plane=8192):
    """Prove the actor step or the player's two-Q4 skin and gravity sweep."""
    if (z < -32768 + STEP or min(x0, y0) < -32768 + 2 or max(x1, y1) > 32767 - 2
            or x1 < x0 or y1 < y0 or x1 - x0 >= 65535 or y1 - y0 >= 65535):
        return None
    # Three gravity ticks from rest displace the player by -21 in Q4.
    # A floor at a gap of 0..2 gives safe_t=0 after subtracting the skin.
    if player and (z & 15 or z > 32765):
        return None
    low, high = (z - 21, z + 2) if player else (z, z)
    debt = cell_debts(nodes, mover_bounds, models, (x0, y0, z), (x1, y1, high), moving_axes=(0, 1))
    if debt is None:
        return None
    cont = models[0]["root"]
    margin_x = max(2, (x1 - x0 + 4095) // 4096 + 1)
    margin_y = max(2, (y1 - y0 + 4095) // 4096 + 1)

    def horiz_empty(node, xl, xh, yl, yh, seen_floor=False):
        if node == cont:
            return 1, 0, 1
        if node >= 0x8000:
            return None
        ref, front, back = nodes[node // 6]
        tag = ref >> 13
        _, d, _ = exact_planes[ref]
        if tag == 5:
            if player and low <= d <= high:
                if d != z or seen_floor:
                    return None
                seen_floor = True
            res = horiz_empty(front if z >= d else back, xl, xh, yl, yh, seen_floor)
            return (1 + res[0], res[1], res[2]) if res else None
        if tag == 3:
            if xl >= d:
                res = horiz_empty(front, xl, xh, yl, yh, seen_floor)
                return (1 + res[0], res[1], res[2]) if res else None
            if xh < d:
                res = horiz_empty(back, xl, xh, yl, yh, seen_floor)
                return (1 + res[0], res[1], res[2]) if res else None
            rf = horiz_empty(front, max(xl, d - margin_x), xh, yl, yh, seen_floor)
            rb = horiz_empty(back, xl, min(xh, d + margin_x - 1), yl, yh, seen_floor)
            return (1 + rf[0] + rb[0], 1 + max(rf[1], rb[1]), rf[2] + rb[2]) if (rf and rb) else None
        if tag == 4:
            if yl >= d:
                res = horiz_empty(front, xl, xh, yl, yh, seen_floor)
                return (1 + res[0], res[1], res[2]) if res else None
            if yh < d:
                res = horiz_empty(back, xl, xh, yl, yh, seen_floor)
                return (1 + res[0], res[1], res[2]) if res else None
            rf = horiz_empty(front, xl, xh, max(yl, d - margin_y), yh, seen_floor)
            rb = horiz_empty(back, xl, xh, yl, min(yh, d + margin_y - 1), seen_floor)
            return (1 + rf[0] + rb[0], 1 + max(rf[1], rb[1]), rf[2] + rb[2]) if (rf and rb) else None
        front_only, back_only = side_bounds(padded_world[ref], (xl, yl, low), (xh, yh, high))
        if front_only:
            res = horiz_empty(front, xl, xh, yl, yh, seen_floor)
            return (1 + res[0], res[1], res[2]) if res else None
        if back_only:
            res = horiz_empty(back, xl, xh, yl, yh, seen_floor)
            return (1 + res[0], res[1], res[2]) if res else None
        return None

    hres = horiz_empty(0, x0, x1, y0, y1)
    if hres is None:
        return None
    hw_visits, hw_stack, hw_entries = hres
    total_h = hw_visits + debt[0] + max(0, hw_entries - 1) * debt[1]
    if total_h >= visit_limit or hw_stack + debt[2] > stack_limit:
        return None

    def drop_t0(node, xl, xh, yl, yh, has_z, z_lo):
        if node == SOLID:
            return (1, 0) if has_z else None
        if node >= 0x8000 or node == cont:
            return None
        ref, front, back = nodes[node // 6]
        tag = ref >> 13
        _, d, _ = exact_planes[ref]
        if tag == 5:
            if player and low <= d <= high and d != z:
                return None
            if d > z:
                res = drop_t0(back, xl, xh, yl, yh, has_z, z_lo)
                return (1 + res[0], res[1]) if res else None
            if d < z_lo:
                res = drop_t0(front, xl, xh, yl, yh, has_z, z_lo)
                return (1 + res[0], res[1]) if res else None
            if d == z:
                if has_z or (player and (ref & 0x1FF8) >= button_plane):
                    return None
                rb = drop_t0(back, xl, xh, yl, yh, True, z_lo)
                return (1 + rb[0], 1 + rb[1]) if rb else None
            rf = drop_t0(front, xl, xh, yl, yh, has_z, max(z_lo, d))
            return (1 + rf[0], 1 + rf[1]) if rf else None
        if tag == 3:
            if xl >= d:
                res = drop_t0(front, xl, xh, yl, yh, has_z, z_lo)
                return (1 + res[0], res[1]) if res else None
            if xh < d:
                res = drop_t0(back, xl, xh, yl, yh, has_z, z_lo)
                return (1 + res[0], res[1]) if res else None
            rf = drop_t0(front, max(xl, d), xh, yl, yh, has_z, z_lo)
            rb = drop_t0(back, xl, min(xh, d - 1), yl, yh, has_z, z_lo)
            return (1 + max(rf[0], rb[0]), max(rf[1], rb[1])) if (rf and rb) else None
        if tag == 4:
            if yl >= d:
                res = drop_t0(front, xl, xh, yl, yh, has_z, z_lo)
                return (1 + res[0], res[1]) if res else None
            if yh < d:
                res = drop_t0(back, xl, xh, yl, yh, has_z, z_lo)
                return (1 + res[0], res[1]) if res else None
            rf = drop_t0(front, xl, xh, max(yl, d), yh, has_z, z_lo)
            rb = drop_t0(back, xl, xh, yl, min(yh, d - 1), has_z, z_lo)
            return (1 + max(rf[0], rb[0]), max(rf[1], rb[1])) if (rf and rb) else None
        front_only, back_only = side_bounds(padded_world[ref], (xl, yl, z_lo), (xh, yh, high))
        if front_only:
            res = drop_t0(front, xl, xh, yl, yh, has_z, z_lo)
            return (1 + res[0], res[1]) if res else None
        if back_only:
            res = drop_t0(back, xl, xh, yl, yh, has_z, z_lo)
            return (1 + res[0], res[1]) if res else None
        return None

    drop = z - STEP
    if player:
        drop = low
        # The front child can traverse the moving tail before the floor hit.
        debt = cell_debts(nodes, mover_bounds, models, (x0, y0, low), (x1, y1, high), moving_axes=(2,))
        if debt is None:
            return None
    dres = drop_t0(0, x0, x1, y0, y1, False, drop)
    if dres is None:
        return None
    total_d = hw_visits + dres[0] + debt[0]
    depth = hw_stack + debt[2] + dres[1] + 1 if player else max(hw_stack + debt[2], dres[1] + 1)
    if total_d >= visit_limit or depth > stack_limit:
        return None
    return total_h, total_d


def _seed_cells(gameplay, origin, radius=SEED_RADIUS):
    ox, oy, oz = origin
    origins = []
    for key in ("stockGrunts", "stockKnights", "stockArmor", "stockPowerups"):
        value = gameplay.get(key)
        if isinstance(value, list):
            for item in value:
                if isinstance(item, dict) and "origin" in item:
                    origins.append(item["origin"])
    for x, y, z in origins:
        qx = int(round((x - ox) * 8)) * 2
        qy = int(round((y - oy) * 8)) * 2
        qz = int(round((z - oz + 22) * 8)) * 2
        cx, cy = qx // CELL, qy // CELL
        for dx, dy in product(range(-radius, radius + 1), repeat=2):
            yield cx + dx, cy + dy, qz


def _pack_walk_floor(boxes):
    """Pack certified Q4 floor boxes with an unsigned-sorted Z directory."""
    by_z: dict[int, list[tuple[int, int, int, int]]] = {}
    for z, x0, x1, y0, y1 in boxes:
        by_z.setdefault(z, []).append((x0, x1 - x0 + 1, y0, y1 - y0 + 1))
    z_dir = bytearray()
    rows = bytearray()
    for z in sorted(by_z, key=lambda val: val & 0xFFFF):
        start_off = len(rows)
        # Largest area first for faster lookup on a memo miss.
        for x0, x_span, y0, y_span in sorted(by_z[z], key=lambda r: r[1] * r[3], reverse=True):
            rows.extend(pack("<hhHhH", z, x0, x_span, y0, y_span))
        end_off = len(rows)
        z_dir.extend(pack("<HHH", z & 0xFFFF, start_off, end_off))
    info = dict(zBytes=len(z_dir), rowCount=len(boxes), zCount=len(by_z))
    return bytes(z_dir + rows), info


def _produce_walk_floor(data):
    meta = json.loads((data / "QuakeBSPWalkHull.json").read_bytes())
    gameplay = json.loads((data / "QuakeBSPQuakeCGameplay.json").read_bytes())
    origin = json.loads((data / "QuakeBSPMetadata.json").read_bytes())["world"]["quantization"]["origin"]
    raw = (data / "QuakeBSPWalkHull.bin").read_bytes()
    hull = _walk_hull_with_models(raw, meta, gameplay["stockExitMachinery"]["movers"])
    stack_limit = meta["stackEntries"]
    valid_cells = {
        (cx, cy, z, 0)
        for cx, cy, z in set(_seed_cells(gameplay, origin))
        if certify_flat_box(*hull, cx * CELL, (cx + 1) * CELL - 1,
                            cy * CELL, (cy + 1) * CELL - 1, z, stack_limit) is not None
    }
    rects = _coverage_rectangles(valid_cells, [], row_budget=ROW_LIMIT)
    verified = []
    for z, _, x0c, x1c, y0c, y1c in rects:
        x0, x1 = x0c * CELL, (x1c + 1) * CELL - 1
        y0, y1 = y0c * CELL, (y1c + 1) * CELL - 1
        if (certify_flat_box(*hull, x0, x1, y0, y1, z, stack_limit) is not None
                and certify_flat_box(*hull, x0, x1, y0, y1, z, stack_limit, player=True) is not None):
            verified.append((z, x0, x1, y0, y1))
    if not verified:
        return b"", dict(zBytes=0, rowCount=0, zCount=0)
    return _pack_walk_floor(verified)


def build_e1m2_walk_floor_indexed(data):
    """Build (and cache) the Z-indexed E1M2 Q4 certified walk-floor table."""
    workspace = primary_checkout(Workspace.discover().root)
    source = Path(__file__).resolve()
    footing_source = source.with_name("quake_playable_footing.py")
    tail_source = source.with_name("quake_point_tail_certificate.py")
    identity = dict(
        schema="quake-e1m2-walk-floor-indexed-v1",
        python=list(version_info[:3]),
        inputs={name: sha256((data / name).read_bytes()).hexdigest() for name in _INPUT_FILES},
        generator=code_identity([source, footing_source, tail_source], source.parents[2]),
    )

    def produce(folder):
        payload, info = _produce_walk_floor(data)
        (folder / "walk_floor.bin").write_bytes(payload)
        (folder / "walk_floor.json").write_text(json.dumps(info, sort_keys=True), encoding="utf-8")

    folder = CaptureCache(workspace / "tmp/cache/quake-e1m2-walk-floor-indexed").get_or_create(
        identity, produce
    )["directory"]
    return (
        (folder / "walk_floor.bin").read_bytes(),
        json.loads((folder / "walk_floor.json").read_text(encoding="utf-8")),
    )
