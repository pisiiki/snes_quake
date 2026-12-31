"""Prove complete E1M2 Q3 footprints for enemy moves and player edge friction."""

from functools import cache
from hashlib import sha256
from itertools import product
import json
from pathlib import Path
from struct import pack, unpack_from
from sys import version_info

from snes_tooling.quake.quake_capture_cache import CaptureCache, code_identity
from snes_tooling.quake.quake_playable_footing import (
    AXES, CELL, EDGE_DEPTH, PROBE_DEPTH, _coverage_rectangles, _depth_slab,
    _distance_interval, _support_trace_budget, _vertical_child_windows,
)
from snes_tooling.quake.quake_point_tail_certificate import _inline_tail, cell_debts
from snes_tooling.workspace import Workspace, primary_checkout


HEIGHT = 16
ROW_LIMIT = 40
INDEXED_ROW_LIMIT = 200
INDEXED_RADIUS = 19  # Join neighboring patrol areas before selecting rectangles.
_INPUT_FILES = (
    "QuakeBSPShotHull.bin",
    "QuakeBSPShotHull.json",
    "QuakeBSPQuakeCGameplay.json",
    "QuakeBSPMetadata.json",
)


def _point_hull_with_models(raw, meta, movers):
    if (meta["positionFractionBits"] != 3 or meta["roots"][0] != 0
            or sha256(raw).hexdigest() != meta["sha256"]):
        raise ValueError("E1M2 support requires the verified Q3 hull")
    nodes, planes, models = _inline_tail(raw, meta, movers, 3)
    for ref, _, _ in nodes[:models[0]["root"] // 6]:
        if ref in planes:
            continue
        tag, offset = ref >> 13, ref & 0x1FF8
        if tag > 5 or ref & 7 or offset >= meta["planes"] * 8:
            raise ValueError("unsupported E1M2 world plane")
        a, b, distance = unpack_from("<hhi", raw, len(nodes) * 6 + offset)
        normal = [0, 0, 0]
        for axis, value in zip(AXES[tag], (a, b) if tag < 3 else (1,), strict=True):
            normal[axis] = value
        planes[ref] = normal, distance, distance
    return nodes, planes, models


def _point_hull(raw, meta, movers):
    nodes, planes, _ = _point_hull_with_models(raw, meta, movers)
    return nodes, planes


def _e1m2_support_trace_budget(nodes, planes, models, x, y, feet, height, stack_limit):
    """Bound vertical trace visits using disjoint-interval mover tail debts."""
    tail_root = models[0]["root"]
    for drop in (PROBE_DEPTH, EDGE_DEPTH):
        low = x, y, feet - drop
        high = x + CELL - 1, y + CELL - 1, feet + height - 1
        if min(low) < -32768 or max(high) > 32767:
            return None
        tail = cell_debts(nodes, planes, models, low, high, moving_axes=(2,))
        if tail is None:
            return _support_trace_budget(nodes, planes, x, y, feet, height, stack_limit)
        tail_first, tail_rep, tail_stack = tail

        @cache
        def start_distances(reference):
            plane = planes[reference]
            _distance_interval(plane, low, high)
            return _distance_interval(plane, (x, y, feet), high)

        @cache
        def traversal_bound(node, lo, hi):
            if node >= 0x8000:
                return 1, 0, 0
            if node == tail_root:
                return 1, tail_stack, 1
            reference, front, back = nodes[node // 6]
            first, last = start_distances(reference)
            front_window, back_window, may_push = _vertical_child_windows(
                planes[reference][0][2], first, last, lo, hi, drop)
            a = traversal_bound(front, *front_window) if front_window is not None else (0, 0, 0)
            b = traversal_bound(back, *back_window) if back_window is not None else (0, 0, 0)
            if may_push:
                return 1 + a[0] + b[0], max(a[1], b[1]) + 1, a[2] + b[2]
            return 1 + max(a[0], b[0]), max(a[1], b[1]), max(a[2], b[2])

        world_visits, max_stack, entries = traversal_bound(0, 0, 4096)
        total_visits = world_visits + (tail_first + max(0, entries - 1) * tail_rep if entries else 0)
        if total_visits >= 4096 or max_stack > stack_limit:
            return None
    return True


def _neighborhood(gameplay, origin):
    # Authored spawns only guide where to spend the ROM budget. All live
    # positions must still fall in a box proved from the collision hull.
    ox, oy, oz = origin
    for actor in gameplay["stockGrunts"]:
        x, y, z = actor["origin"]
        # The point hull uses rebased eye coordinates. Feet are 24 units
        # below an origin shifted by the stock 22-unit view offset.
        cx, cy = int((x - ox) * 8 // CELL), int((y - oy) * 8 // CELL)
        level = int((z - oz - 2) * 8 // HEIGHT)
        for dx, dy in product(range(-10, 11), repeat=2):
            yield cx + dx, cy + dy, level


def _has_support(nodes, planes, stack, x, y, feet, *, models=None):
    # Each depth is an exact Q12 sample of the 36-unit sweep. For the
    # shorter 34-unit ray the padded slab includes the rounding interval.
    # Hits within 18 units satisfy the corner comparison for any center.
    for depth in (18, 54, 144):
        if _depth_slab(nodes, planes, x, y, feet, HEIGHT, depth, depth, solid=True):
            if models is not None:
                return _e1m2_support_trace_budget(nodes, planes, models, x, y, feet, HEIGHT, stack) is not None
            return _support_trace_budget(nodes, planes, x, y, feet, HEIGHT, stack) is not None
    return False


def build_e1m2_footing(data):
    meta = json.loads((data / "QuakeBSPShotHull.json").read_bytes())
    gameplay = json.loads((data / "QuakeBSPQuakeCGameplay.json").read_bytes())
    origin = json.loads((data / "QuakeBSPMetadata.json").read_bytes())["world"]["quantization"]["origin"]
    nodes, planes, models = _point_hull_with_models((data / "QuakeBSPShotHull.bin").read_bytes(), meta,
                                                    gameplay["stockExitMachinery"]["movers"])
    # The runtime tests the whole square, so the rectangles serve any
    # radius. Use one layer per Z band in the shared rectangle packer.
    cells = {(x, y, z, 0) for x, y, z in set(_neighborhood(gameplay, origin))
             if _has_support(nodes, planes, meta["stackEntries"], x*CELL, y*CELL, z*HEIGHT, models=models)}
    boxes = _coverage_rectangles(cells, [], ROW_LIMIT)
    return b"".join(pack("<hhHhH", z*HEIGHT, x*CELL, (right-x+1)*CELL, y*CELL, (bottom-y+1)*CELL)
                    for z, _, x, right, y, bottom in boxes)


def _expanded_neighborhood(gameplay, origin, radius=INDEXED_RADIUS):
    ox, oy, oz = origin
    origins = [origin]
    for key in (
        "stockGrunts", "stockKnights", "stockDogs", "stockArmor", "stockHealth",
        "stockShells", "stockPowerups", "stockShotgun", "stockSuperShotgun", "stockNailgun",
    ):
        value = gameplay.get(key)
        if isinstance(value, list):
            for item in value:
                if isinstance(item, dict) and "origin" in item:
                    origins.append(item["origin"])
    for key in ("stockGrunt", "stockTeleportArrival"):
        value = gameplay.get(key)
        if isinstance(value, dict) and "origin" in value:
            origins.append(value["origin"])
    for x, y, z in origins:
        cx, cy = int((x - ox) * 8 // CELL), int((y - oy) * 8 // CELL)
        level = int((z - oz - 2) * 8 // HEIGHT)
        for dx, dy in product(range(-radius, radius + 1), repeat=2):
            yield cx + dx, cy + dy, level


def _produce_indexed(data):
    meta = json.loads((data / "QuakeBSPShotHull.json").read_bytes())
    gameplay = json.loads((data / "QuakeBSPQuakeCGameplay.json").read_bytes())
    origin = json.loads((data / "QuakeBSPMetadata.json").read_bytes())["world"]["quantization"]["origin"]
    nodes, planes, models = _point_hull_with_models((data / "QuakeBSPShotHull.bin").read_bytes(), meta,
                                                    gameplay["stockExitMachinery"]["movers"])
    cells = {(x, y, z, 0) for x, y, z in set(_expanded_neighborhood(gameplay, origin))
             if _has_support(nodes, planes, meta["stackEntries"], x*CELL, y*CELL, z*HEIGHT, models=models)}
    boxes = _coverage_rectangles(cells, [], INDEXED_ROW_LIMIT)
    if not boxes:
        return b"", dict(zMin=0, zSpan=0, rowsOffset=0, rowCount=0)
    by_z: dict[int, list[tuple[int, int, int, int]]] = {}
    for z, _, x, right, y, bottom in boxes:
        by_z.setdefault(z, []).append((x*CELL, (right-x+1)*CELL, y*CELL, (bottom-y+1)*CELL))
    z_min = min(by_z)
    z_max = max(by_z)
    z_count = z_max - z_min + 1
    if z_min * HEIGHT < -32768 + z_count * HEIGHT:
        raise ValueError("E1M2 footing Z range exceeds signed 16-bit Q3 index window")
    starts: list[int] = []
    ends: list[int] = []
    rows = bytearray()
    for z in range(z_min, z_max + 1):
        group = sorted(by_z.get(z, ()), key=lambda row: row[0])
        start_off = len(rows)
        for x_lo, x_span, y_lo, y_span in group:
            if not (-24576 <= x_lo <= 24576 and -24576 <= y_lo <= 24576):
                raise ValueError("E1M2 footing coordinate exceeds signed delta range")
            rows.extend(pack("<hHhH", x_lo, x_span, y_lo, y_span))
        end_off = len(rows)
        starts.append(start_off)
        ends.append(end_off)
    payload = (
        b"".join(pack("<H", v) for v in starts)
        + b"".join(pack("<H", v) for v in ends)
        + bytes(rows)
    )
    info = dict(
        zMin=z_min * HEIGHT,
        zSpan=z_count * 2,
        rowsOffset=z_count * 4,
        rowCount=len(boxes),
    )
    return payload, info


def build_e1m2_footing_indexed(data):
    """Build (and cache) the O(1) Z-indexed E1M2 Q3 footing table."""
    workspace = primary_checkout(Workspace.discover().root)
    source = Path(__file__).resolve()
    footing_source = source.with_name("quake_playable_footing.py")
    tail_source = source.with_name("quake_point_tail_certificate.py")
    identity = dict(
        schema="quake-e1m2-footing-indexed-v1",
        python=list(version_info[:3]),
        inputs={name: sha256((data / name).read_bytes()).hexdigest() for name in _INPUT_FILES},
        generator=code_identity([source, footing_source, tail_source], source.parents[2]),
    )

    def produce(folder):
        payload, info = _produce_indexed(data)
        (folder / "footing.bin").write_bytes(payload)
        (folder / "footing.json").write_text(json.dumps(info, sort_keys=True), encoding="utf-8")

    folder = CaptureCache(workspace / "tmp/cache/quake-e1m2-footing-indexed").get_or_create(
        identity, produce
    )["directory"]
    return (folder / "footing.bin").read_bytes(), json.loads((folder / "footing.json").read_text(encoding="utf-8"))
