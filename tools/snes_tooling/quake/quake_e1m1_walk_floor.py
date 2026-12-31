"""Prove certified E1M1 Q4 flat-floor rectangles for horizontal actor sweeps."""

from hashlib import sha256
from itertools import product
import json
from pathlib import Path
from struct import iter_unpack, pack
from sys import version_info

from snes_tooling.quake.quake_capture_cache import CaptureCache, code_identity
from snes_tooling.quake.quake_e1m2_walk_floor import certify_flat_box
from snes_tooling.quake.quake_playable_footing import _coverage_rectangles, _plane_bounds
from snes_tooling.quake.quake_include_scalars import integer_definitions
from snes_tooling.quake.quake_point_tail_certificate import cell_debts, side_bounds
from snes_tooling.quake.quake_walk_floor_certificate import SOLID, STEP, _clear_prefix
from snes_tooling.workspace import Workspace, primary_checkout


CELL = 16 * 16                  # 16 Quake units in Q4.
VISIT_LIMIT = 512               # E1M1 WALK_MAX_NODES_PER_TRACE.
ROW_LIMIT = 160
SEED_RADIUS = 18
_INPUT_FILES = (
    "QuakeBSPWalkHull.bin",
    "QuakeBSPWalkHull.json",
    "QuakeBSPQuakeCGameplay.json",
    "QuakeBSPMetadata.json",
    "QuakeBSPBrushAssets.i",
    "PlayableWalkHull.i",
)


def _walk_hull_context(raw, meta, brush_constants, gameplay, tail_debt):
    if (meta["positionFractionBits"] != 4 or meta["roots"][0] != 0
            or sha256(raw).hexdigest() != meta["sha256"]):
        raise ValueError("E1M1 walk floors require the verified Q4 hull")
    world, *movers = meta["modelRanges"]
    nodes = tuple(iter_unpack("<3H", raw[:meta["nodes"] * 6]))
    planes = _plane_bounds(raw, nodes, meta, brush_constants, gameplay)
    bounds = {k: (n, lo - 2, hi + 2) for k, (n, lo, hi) in planes.items()}
    padded_world = {
        k: (n, lo - 2 * sum(map(abs, n)), hi + 2 * sum(map(abs, n)))
        for k, (n, lo, hi) in planes.items()
    }
    return (
        nodes,
        planes,
        bounds,
        padded_world,
        world,
        movers,
        meta["exploboxRoot"],
        meta["stackEntries"],
        tail_debt,
    )


def certify_e1m1_flat_box(
    nodes,
    planes,
    bounds,
    padded_world,
    world,
    movers,
    explobox_root,
    stack_limit,
    tail_debt,
    x0,
    x1,
    y0,
    y1,
    z,
    visit_limit=VISIT_LIMIT,
):
    """Prove horizontal sweep clear at z and immediate floor impact on drop."""
    if (z < -32768 + STEP or min(x0, y0) < -32768 + 2 or max(x1, y1) > 32767 - 2
            or x1 < x0 or y1 < y0 or x1 - x0 >= 65535 or y1 - y0 >= 65535):
        return None
    prefix = _clear_prefix(
        nodes, planes, explobox_root, world["root"], (x0, y0, z - STEP), (x1, y1, z)
    )
    if prefix is None:
        return None
    debt = cell_debts(nodes, bounds, movers, (x0, y0, z), (x1, y1, z), moving_axes=(0, 1))
    if debt is None:
        return None
    cont = movers[0]["root"]
    margin_x = max(2, (x1 - x0 + 4095) // 4096 + 1)
    margin_y = max(2, (y1 - y0 + 4095) // 4096 + 1)

    def horiz_empty(node, xl, xh, yl, yh):
        if node == cont:
            return 1, 0, 1
        if node >= 0x8000:
            return None
        ref, front, back = nodes[node // 6]
        n, d, upper = planes[ref]
        if d != upper:
            return None
        if n == [0, 0, 1]:
            res = horiz_empty(front if z >= d else back, xl, xh, yl, yh)
            return (1 + res[0], res[1], res[2]) if res else None
        if n == [1, 0, 0]:
            if xl >= d:
                res = horiz_empty(front, xl, xh, yl, yh)
                return (1 + res[0], res[1], res[2]) if res else None
            if xh < d:
                res = horiz_empty(back, xl, xh, yl, yh)
                return (1 + res[0], res[1], res[2]) if res else None
            rf = horiz_empty(front, max(xl, d - margin_x), xh, yl, yh)
            rb = horiz_empty(back, xl, min(xh, d + margin_x - 1), yl, yh)
            return (1 + rf[0] + rb[0], 1 + max(rf[1], rb[1]), rf[2] + rb[2]) if (rf and rb) else None
        if n == [0, 1, 0]:
            if yl >= d:
                res = horiz_empty(front, xl, xh, yl, yh)
                return (1 + res[0], res[1], res[2]) if res else None
            if yh < d:
                res = horiz_empty(back, xl, xh, yl, yh)
                return (1 + res[0], res[1], res[2]) if res else None
            rf = horiz_empty(front, xl, xh, max(yl, d - margin_y), yh)
            rb = horiz_empty(back, xl, xh, yl, min(yh, d + margin_y - 1))
            return (1 + rf[0] + rb[0], 1 + max(rf[1], rb[1]), rf[2] + rb[2]) if (rf and rb) else None
        front_only, back_only = side_bounds(padded_world[ref], (xl, yl, z), (xh, yh, z))
        if front_only:
            res = horiz_empty(front, xl, xh, yl, yh)
            return (1 + res[0], res[1], res[2]) if res else None
        if back_only:
            res = horiz_empty(back, xl, xh, yl, yh)
            return (1 + res[0], res[1], res[2]) if res else None
        return None

    hres = horiz_empty(world["root"], x0, x1, y0, y1)
    if hres is None:
        return None
    hw_visits, hw_stack, hw_entries = hres
    total_h = prefix + hw_visits + debt[0] + max(0, hw_entries - 1) * debt[1] + tail_debt
    if total_h >= visit_limit or hw_stack + debt[2] > stack_limit:
        return None

    def drop_t0(node, xl, xh, yl, yh, has_z, z_lo):
        if node == SOLID:
            return (1, 0) if has_z else None
        if node >= 0x8000 or node == cont:
            return None
        ref, front, back = nodes[node // 6]
        n, d, upper = planes[ref]
        if d != upper:
            return None
        if n == [0, 0, 1]:
            if d > z:
                res = drop_t0(back, xl, xh, yl, yh, has_z, z_lo)
                return (1 + res[0], res[1]) if res else None
            if d < z_lo:
                res = drop_t0(front, xl, xh, yl, yh, has_z, z_lo)
                return (1 + res[0], res[1]) if res else None
            if d == z:
                if has_z:
                    return None
                rb = drop_t0(back, xl, xh, yl, yh, True, z_lo)
                return (1 + rb[0], 1 + rb[1]) if rb else None
            rf = drop_t0(front, xl, xh, yl, yh, has_z, max(z_lo, d))
            return (1 + rf[0], 1 + rf[1]) if rf else None
        if n == [1, 0, 0]:
            if xl >= d:
                res = drop_t0(front, xl, xh, yl, yh, has_z, z_lo)
                return (1 + res[0], res[1]) if res else None
            if xh < d:
                res = drop_t0(back, xl, xh, yl, yh, has_z, z_lo)
                return (1 + res[0], res[1]) if res else None
            rf = drop_t0(front, max(xl, d), xh, yl, yh, has_z, z_lo)
            rb = drop_t0(back, xl, min(xh, d - 1), yl, yh, has_z, z_lo)
            return (1 + max(rf[0], rb[0]), max(rf[1], rb[1])) if (rf and rb) else None
        if n == [0, 1, 0]:
            if yl >= d:
                res = drop_t0(front, xl, xh, yl, yh, has_z, z_lo)
                return (1 + res[0], res[1]) if res else None
            if yh < d:
                res = drop_t0(back, xl, xh, yl, yh, has_z, z_lo)
                return (1 + res[0], res[1]) if res else None
            rf = drop_t0(front, xl, xh, max(yl, d), yh, has_z, z_lo)
            rb = drop_t0(back, xl, xh, yl, min(yh, d - 1), has_z, z_lo)
            return (1 + max(rf[0], rb[0]), max(rf[1], rb[1])) if (rf and rb) else None
        front_only, back_only = side_bounds(padded_world[ref], (xl, yl, z_lo), (xh, yh, z))
        if front_only:
            res = drop_t0(front, xl, xh, yl, yh, has_z, z_lo)
            return (1 + res[0], res[1]) if res else None
        if back_only:
            res = drop_t0(back, xl, xh, yl, yh, has_z, z_lo)
            return (1 + res[0], res[1]) if res else None
        return None

    dres = drop_t0(world["root"], x0, x1, y0, y1, False, z - STEP)
    if dres is None:
        return None
    total_d = prefix + hw_visits + dres[0] + debt[0] + tail_debt
    if total_d >= visit_limit or max(hw_stack + debt[2], dres[1] + 1) > stack_limit:
        return None
    return total_h, total_d


def _monster_q4_origins(gameplay, origin):
    ox, oy, oz = origin
    points = []
    for key in ("stockGrunts", "stockDogs"):
        value = gameplay.get(key)
        if isinstance(value, list):
            for item in value:
                if isinstance(item, dict) and "origin" in item:
                    x, y, z = item["origin"]
                    points.append((
                        int(round((x - ox) * 8)) * 2,
                        int(round((y - oy) * 8)) * 2,
                        int(round((z - oz + 22) * 8)) * 2,
                    ))
    return points


def _seed_cells(monsters, radius=SEED_RADIUS):
    for qx, qy, qz in monsters:
        cx, cy = qx // CELL, qy // CELL
        for dx, dy in product(range(-radius, radius + 1), repeat=2):
            yield cx + dx, cy + dy, qz


def _player_floor(ctx, x0, x1, y0, y1, z):
    """Add the explobox prefix and reserve the E1M1 trace tail budget."""
    nodes, planes, bounds, padded, world, movers, box, stack, tail = ctx
    if world["root"] != 0:
        return False
    prefix = _clear_prefix(nodes, planes, box, 0, (x0, y0, z - 21), (x1, y1, z + 2))
    if prefix is None:
        return False
    return certify_flat_box(nodes, planes, padded, bounds, movers, x0, x1, y0, y1, z,
                            stack, VISIT_LIMIT - prefix - tail, player=True,
                            button_plane=0x1498) is not None


def _split_certify(ctx, z, x0c, x1c, y0c, y1c):
    x0, x1 = x0c * CELL, (x1c + 1) * CELL - 1
    y0, y1 = y0c * CELL, (y1c + 1) * CELL - 1
    if (certify_e1m1_flat_box(*ctx, x0, x1, y0, y1, z) is not None
            and _player_floor(ctx, x0, x1, y0, y1, z)):
        return [(z, x0, x1, y0, y1)]
    if x0c == x1c and y0c == y1c:
        return []
    if (x1c - x0c) >= (y1c - y0c):
        mid = (x0c + x1c) // 2
        return _split_certify(ctx, z, x0c, mid, y0c, y1c) + _split_certify(ctx, z, mid + 1, x1c, y0c, y1c)
    mid = (y0c + y1c) // 2
    return _split_certify(ctx, z, x0c, x1c, y0c, mid) + _split_certify(ctx, z, x0c, x1c, mid + 1, y1c)


def _pack_walk_floor(boxes):
    """Pack certified Q4 floor boxes with an unsigned-sorted Z directory."""
    by_z: dict[int, list[tuple[int, int, int, int]]] = {}
    for z, x0, x1, y0, y1 in boxes:
        by_z.setdefault(z, []).append((x0, x1 - x0 + 1, y0, y1 - y0 + 1))
    z_dir = bytearray()
    rows = bytearray()
    for z in sorted(by_z, key=lambda val: val & 0xFFFF):
        start_off = len(rows)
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
    brush_constants = integer_definitions((data / "QuakeBSPBrushAssets.i").read_text(encoding="ascii"))
    walk_constants = integer_definitions((data / "PlayableWalkHull.i").read_text(encoding="ascii"))
    tail_debt = walk_constants["PLAYABLE_E1M1_WALK_TAIL_DEBT"]
    ctx = _walk_hull_context(raw, meta, brush_constants, gameplay, tail_debt)
    monsters = _monster_q4_origins(gameplay, origin)
    valid_cells = {
        (cx, cy, z, 0)
        for cx, cy, z in set(_seed_cells(monsters))
        if certify_e1m1_flat_box(
            *ctx, cx * CELL, (cx + 1) * CELL - 1, cy * CELL, (cy + 1) * CELL - 1, z
        ) is not None
    }
    rects = _coverage_rectangles(valid_cells, [], row_budget=ROW_LIMIT)
    verified = []
    for z, _, x0c, x1c, y0c, y1c in rects:
        verified.extend(_split_certify(ctx, z, x0c, x1c, y0c, y1c))

    def priority(box):
        z, x0, x1, y0, y1 = box
        hits = sum(1 for qx, qy, qz in monsters if qz == z and x0 <= qx <= x1 and y0 <= qy <= y1)
        area = (x1 - x0 + 1) * (y1 - y0 + 1)
        return (hits > 0, hits, area)

    verified.sort(key=priority, reverse=True)
    verified = verified[:ROW_LIMIT]
    if not verified:
        return b"", dict(zBytes=0, rowCount=0, zCount=0)
    return _pack_walk_floor(verified)


def build_e1m1_walk_floor_indexed(data):
    """Build (and cache) the Z-indexed E1M1 Q4 certified walk-floor table."""
    workspace = primary_checkout(Workspace.discover().root)
    source = Path(__file__).resolve()
    footing_source = source.with_name("quake_playable_footing.py")
    tail_source = source.with_name("quake_point_tail_certificate.py")
    floor_source = source.with_name("quake_walk_floor_certificate.py")
    identity = dict(
        schema="quake-e1m1-walk-floor-indexed-v1",
        python=list(version_info[:3]),
        inputs={name: sha256((data / name).read_bytes()).hexdigest() for name in _INPUT_FILES},
        generator=code_identity(
            [source, footing_source, tail_source, floor_source,
             source.with_name("quake_e1m2_walk_floor.py")], source.parents[2]
        ),
    )

    def produce(folder):
        payload, info = _produce_walk_floor(data)
        (folder / "walk_floor.bin").write_bytes(payload)
        (folder / "walk_floor.json").write_text(json.dumps(info, sort_keys=True), encoding="utf-8")

    folder = CaptureCache(workspace / "tmp/cache/quake-e1m1-walk-floor-indexed").get_or_create(
        identity, produce
    )["directory"]
    return (
        (folder / "walk_floor.bin").read_bytes(),
        json.loads((folder / "walk_floor.json").read_text(encoding="utf-8")),
    )
