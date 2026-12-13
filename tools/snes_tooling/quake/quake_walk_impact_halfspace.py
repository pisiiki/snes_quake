"""Compile E1M1 clear-side certificates keyed by the live Q4 entering plane."""

from collections import defaultdict
from concurrent.futures import ProcessPoolExecutor
from functools import cache
from hashlib import sha256
from itertools import product
import json
from pathlib import Path
from struct import pack, pack_into
from sys import platform, version_info

from snes_tooling.quake.quake_capture_cache import CaptureCache, code_identity
from snes_tooling.quake.quake_footing_band import _ceil
from snes_tooling.quake.quake_walk_empty_atlas import INPUTS, XY, Z, _axial_coordinates, _load_hull
from snes_tooling.shared.host_resources import physical_core_count
from snes_tooling.workspace import Workspace, primary_checkout


INCLUDE = "PlayableWalkHalfspace.i"
CODE_BYTES = 256
SLOT_MAX_BYTES = 0x8000
CERTIFICATES_CACHE = "certificates.json"
SLOTS = (
    ("BSP_CPU_WALK_HALFSPACE_0", "PlayableWalkHalfspace0.bin", 0x300750, 0x7FFE),
    ("BSP_CPU_WALK_HALFSPACE_1", "PlayableWalkHalfspace1.bin", 0x31B3BA, 0x4AF6),
)


def _initialize(nodes, planes, roots, literals, heights):
    global _NODES, _PLANES, _ROOTS, _LITERALS, _BASE, _HEIGHTS, _DOMAIN
    _NODES, _PLANES, _ROOTS, _LITERALS = nodes, planes, roots, literals
    _BASE = min(heights)
    _HEIGHTS = max(heights) - _BASE + 1
    _DOMAIN = sum(1 << (height - _BASE) for height in heights)


def _join(front, back, only_front, only_back):
    return (front & (only_front | back)) | (back & only_back)


def _combine(front, back, front_proofs, back_proofs, only_front, only_back):
    clear = _join(front, back, only_front, only_back)
    proofs = {}
    for literal in front_proofs.keys() | back_proofs.keys():
        extra = _join(front | front_proofs.get(literal, 0), back | back_proofs.get(literal, 0),
                      only_front, only_back) & ~clear
        if extra:
            proofs[literal] = extra
    return clear, proofs


def _column(cell):
    x, y = (coordinate * XY for coordinate in cell)

    def prefix(stop):
        return (1 << max(0, min(_HEIGHTS, stop - _BASE))) - 1

    @cache
    def sides(reference):
        (a, b, c), distance_low, distance_high = _PLANES[reference]
        lower = min(x*a, (x + XY - 1)*a) + min(y*b, (y + XY - 1)*b)
        upper = max(x*a, (x + XY - 1)*a) + max(y*b, (y + XY - 1)*b)
        ends = c*_BASE*Z, c*((_BASE + _HEIGHTS)*Z - 1)
        lo, hi = lower + min(ends), upper + max(ends)
        if min(lo, lo - distance_high) < -(1 << 31) or max(hi, hi - distance_low) >= 1 << 31:
            raise ValueError("halfspace point proof exceeds signed 32-bit plane distance")
        if not c:
            return _DOMAIN if lower >= distance_high else 0, _DOMAIN if upper < distance_low else 0
        if c > 0:
            return (_DOMAIN & ~prefix(_ceil(distance_high - lower, c*Z)),
                    _DOMAIN & prefix(_ceil(distance_low - upper - c*(Z - 1), c*Z)))
        return (_DOMAIN & prefix((lower - distance_high + c*(Z - 1)) // (-c*Z) + 1),
                _DOMAIN & ~prefix((upper - distance_low) // (-c*Z) + 1))

    @cache
    def visit(node, mask):
        if not mask or node == 0xFFFE:
            return 0, {}
        if node == 0xFFFF:
            return mask, {}
        if node >= 0x8000 or node % 6:
            raise ValueError("invalid point leaf or child in the raw Q4 hull")
        reference, near, far = _NODES[node // 6]
        only_front, only_back = sides(reference)
        front, front_proofs = visit(near, mask & ~only_back)
        back, back_proofs = visit(far, mask & ~only_front)
        literal = _LITERALS.get(reference)
        if literal is not None:
            # The traversal itself determines this immutable test.
            front |= front_proofs.get((literal, False), 0)
            back |= back_proofs.get((literal, True), 0)
        clear, proofs = _combine(front, back, front_proofs, back_proofs, only_front, only_back)
        if literal is not None:
            if extra := front & ~(clear | only_back):
                key = literal, False
                proofs[key] = proofs.get(key, 0) | extra
            if extra := back & ~(clear | only_front):
                key = literal, True
                proofs[key] = proofs.get(key, 0) | extra
        return clear, proofs

    front, front_proofs = visit(_ROOTS[0], _DOMAIN)
    back, back_proofs = visit(_ROOTS[1], _DOMAIN)
    _, proofs = _combine(front, back, front_proofs, back_proofs, 0, 0)
    return cell, proofs


def _runs(values):
    result = []
    for value, item in values:
        if result and result[-1][1] + 1 == value and result[-1][2] == item:
            result[-1] = result[-1][0], value, item
        else:
            result.append((value, value, item))
    return tuple(result)


def _publish_table(values, append_child, data, base):
    ranges = [(first, last, append_child(child)) for first, last, child in values]
    offset = base + len(data)
    data.extend(pack("<H", len(ranges)))
    for first, last, child in ranges:
        data.extend(pack("<HHH", first, last, child))
    return offset


def _encode(bands, base):
    # Store groups separately so placement can move one group between banks.
    # Every linked pointer stays in its own CPU bank.
    data = bytearray()

    @cache
    def write_row(row):
        offset = base + len(data)
        data.extend(pack("<H", len(row)))
        for first, last, _ in row:
            data.extend(pack("<HH", first, last))
        return offset

    @cache
    def write_plane(shape):
        return _publish_table(shape, write_row, data, base)

    start = _publish_table(bands, write_plane, data, base)
    return start - base, data


def _count_cells(shape):
    return sum(
        (z1 - z0 + 1) * sum(
            (y1 - y0 + 1) * sum(x1 - x0 + 1 for x0, x1, _ in x_runs)
            for y0, y1, x_runs in y_runs
        )
        for z0, z1, y_runs in shape
    )


class _SlotFull(Exception):
    pass


def _try_encode_shared(bands, base, start_at, capacity, row_cache, plane_cache):
    delta = bytearray()
    new_rows = {}
    new_planes = {}

    def require(extra):
        if start_at + len(delta) + extra > capacity:
            raise _SlotFull

    def write_row(row):
        existing = row_cache.get(row)
        if existing is not None:
            return existing
        existing = new_rows.get(row)
        if existing is not None:
            return existing
        require(2 + 4 * len(row))
        address = base + start_at + len(delta)
        delta.extend(pack("<H", len(row)))
        for first, last, _ in row:
            delta.extend(pack("<HH", first, last))
        new_rows[row] = address
        return address

    def write_plane(shape):
        existing = plane_cache.get(shape)
        if existing is not None:
            return existing
        existing = new_planes.get(shape)
        if existing is not None:
            return existing
        ranges = [(first, last, write_row(child)) for first, last, child in shape]
        require(2 + 6 * len(ranges))
        address = base + start_at + len(delta)
        delta.extend(pack("<H", len(ranges)))
        for first, last, child in ranges:
            delta.extend(pack("<HHH", first, last, child))
        new_planes[shape] = address
        return address

    try:
        ranges = [(first, last, write_plane(child)) for first, last, child in bands]
        require(2 + 6 * len(ranges))
        root = start_at + len(delta)
        if root >= SLOT_MAX_BYTES:
            return None
        delta.extend(pack("<H", len(ranges)))
        for first, last, child in ranges:
            delta.extend(pack("<HHH", first, last, child))
    except _SlotFull:
        return None
    return root, delta, new_rows, new_planes


def _pack_slot(
    keys, bands, base, initial_bytes, capacity, *, prefix=b"",
    row_cache=None, plane_cache=None,
):
    payload = bytearray(prefix)
    row_cache = {} if row_cache is None else dict(row_cache)
    plane_cache = {} if plane_cache is None else dict(plane_cache)
    addresses = {}
    remaining = []
    for key in keys:
        encoded = _try_encode_shared(
            bands[key], base, initial_bytes + len(payload), capacity, row_cache, plane_cache
        )
        if encoded is None:
            remaining.append(key)
            continue
        root, delta, new_rows, new_planes = encoded
        payload.extend(delta)
        row_cache.update(new_rows)
        plane_cache.update(new_planes)
        addresses[key] = root
    return payload, addresses, remaining, row_cache, plane_cache


def _produce_certificates(data):
    nodes, planes, roots = _load_hull(data)
    ids, references = {}, {}
    by_offset = {}
    for reference, (coefficients, low, high) in sorted(planes.items()):
        if reference >> 13 >= 3 or reference & 6 or low != high or coefficients.count(0) != 1:
            continue
        offset = reference & 0x1FF8
        if by_offset.setdefault(offset, reference) != reference:
            raise ValueError("halfspace index aliases immutable planes with different axis tags")
        references[reference] = ids.setdefault((*coefficients, low), len(ids))
    if any((reference & 0x1FF8) in by_offset and by_offset[reference & 0x1FF8] != reference
           for reference in planes if reference >> 13 < 3 and not reference & 6):
        raise ValueError("halfspace index could admit an unproved entering plane")
    axes = tuple(_axial_coordinates(planes, axis) for axis in range(3))
    heights = sorted({height//Z + neighbor for height in axes[2] for neighbor in (-1, 0, 1)})
    if not all(-1024 <= height <= 1023 for height in heights):
        raise ValueError("halfspace point Z cell exceeds the signed position domain")
    bounds = [range(max(-256, min(axis)//XY - 1), min(256, max(axis)//XY + 2)) for axis in axes[:2]]
    workers = min(physical_core_count(), len(bounds[0])*len(bounds[1]))
    if platform == "win32":
        workers = min(61, workers)
    groups = defaultdict(lambda: defaultdict(lambda: defaultdict(list)))
    with ProcessPoolExecutor(max_workers=workers, initializer=_initialize,
                             initargs=(nodes, planes, roots, references, heights)) as pool:
        for (x, y), proofs in pool.map(_column, product(*bounds), chunksize=48):
            for key, mask in proofs.items():
                while mask:
                    bit = mask & -mask
                    mask ^= bit
                    z = bit.bit_length() - 1 + min(heights)
                    groups[key][z + 1024][y + 256].append(x + 256)
    if not groups:
        raise ValueError("authored Q4 geometry produced no halfspace certificates")
    bands = {}
    for key, spans in groups.items():
        bands[key] = _runs((z, _runs((y, _runs((x, None) for x in values))
                                     for y, values in sorted(rows.items())))
                           for z, rows in sorted(spans.items()))
    return by_offset, references, bands


def _serialize_certificates(by_offset, references, bands):
    return json.dumps(
        {
            "by_offset": [[offset, reference] for offset, reference in sorted(by_offset.items())],
            "references": [[reference, plane_id] for reference, plane_id in sorted(references.items())],
            "bands": [
                [
                    [plane_id, back],
                    [
                        [z0, z1, [[y0, y1, [[x0, x1] for x0, x1, _ in x_runs]] for y0, y1, x_runs in y_runs]]
                        for z0, z1, y_runs in shape
                    ],
                ]
                for (plane_id, back), shape in sorted(bands.items())
            ],
        },
        separators=(",", ":"),
    ).encode("ascii")


def _deserialize_certificates(raw):
    parsed = json.loads(raw.decode("ascii"))
    by_offset = {int(offset): int(reference) for offset, reference in parsed["by_offset"]}
    references = {int(reference): int(plane_id) for reference, plane_id in parsed["references"]}
    bands = {
        (int(plane_id), bool(back)): tuple(
            (
                int(z0),
                int(z1),
                tuple(
                    (int(y0), int(y1), tuple((int(x0), int(x1), None) for x0, x1 in x_runs))
                    for y0, y1, x_runs in y_runs
                ),
            )
            for z0, z1, y_runs in shape
        )
        for (plane_id, back), shape in parsed["bands"]
    }
    return by_offset, references, bands


def load_walk_impact_halfspace_certificates(data):
    """Cache the geometry-derived halfspace certificates independently of ROM slots."""
    workspace = primary_checkout(Workspace.discover().root)
    source = Path(__file__).resolve()
    empty_source = source.with_name("quake_walk_empty_atlas.py")
    identity = dict(
        schema="quake-e1m1-walk-halfspace-certs-v1",
        python=list(version_info[:3]),
        inputs={name: sha256((data / name).read_bytes()).hexdigest() for name in INPUTS},
        generator=code_identity([source, empty_source], source.parents[2]),
    )

    def produce(folder):
        certs = _produce_certificates(data)
        (folder / CERTIFICATES_CACHE).write_bytes(_serialize_certificates(*certs))

    folder = CaptureCache(
        workspace / "tmp/cache/quake-playable-walk-halfspace-certs"
    ).get_or_create(identity, produce)["directory"]
    return _deserialize_certificates((folder / CERTIFICATES_CACHE).read_bytes())


def encode_walk_impact_halfspace_dynamic(certificates, free_windows):
    """Pack halfspace certificates into available bank-bounded CPU ROM windows.

    Slot 0 holds the lookup code, plane directory, and first bank's shared table
    pool (relative offsets < 0x8000). Slot 1 holds any spillover planes in a
    second bank-bounded window (relative offsets < 0x8000, bit 15 set in the
    directory). Returns ``None`` only when no usable CPU ROM windows exist.
    """
    by_offset, references, bands = certificates
    directory_len = (max(by_offset) >> 1) + 4
    valid_windows = []
    for offset, size in free_windows:
        if size <= 0:
            continue
        bank_limit = ((offset // 0x10000) + 1) * 0x10000
        bounded = min(size, bank_limit - offset)
        if bounded > 0:
            valid_windows.append((offset, bounded))
    if not valid_windows:
        return None

    ordered_windows = sorted(valid_windows, key=lambda item: (-item[1], item[0]))
    offset0, avail0 = ordered_windows[0]
    cap0 = min(avail0, SLOT_MAX_BYTES)
    if cap0 <= CODE_BYTES + directory_len:
        return None

    # Prioritize highest cell-per-byte density so even a tight ROM keeps the
    # vast majority of certified cells while an ample ROM packs 100% of planes.
    priority_keys = sorted(
        bands,
        key=lambda key: (
            -_count_cells(bands[key]) / max(1, len(_encode(bands[key], 0)[1])),
            -len(_encode(bands[key], 0)[1]),
            key,
        ),
    )
    payload0, addresses0, remaining, row_cache0, plane_cache0 = _pack_slot(
        priority_keys,
        bands,
        offset0 & 0xFFFF,
        CODE_BYTES,
        cap0,
        prefix=bytes(directory_len),
    )
    if not addresses0:
        return None

    used0 = CODE_BYTES + len(payload0)
    remaining_windows = list(ordered_windows[1:])
    tail_offset = (offset0 + used0 + 1) & ~1
    if tail_offset < offset0 + avail0:
        remaining_windows.append((tail_offset, offset0 + avail0 - tail_offset))
    if not remaining_windows:
        return None

    if remaining:
        dry_other, _, _, _, _ = _pack_slot(remaining, bands, 0, 0, SLOT_MAX_BYTES)
        needed_other = max(1, len(dry_other))
        dry_same, _, _, _, _ = _pack_slot(
            remaining, bands, 0, 0, SLOT_MAX_BYTES,
            row_cache=row_cache0, plane_cache=plane_cache0,
        )
        needed_same = max(1, len(dry_same))
        fitting = [
            item for item in remaining_windows
            if item[1] >= (needed_same if item[0] // 0x10000 == offset0 // 0x10000 else needed_other)
        ]
        if fitting:
            offset1, avail1 = min(fitting, key=lambda item: (item[1], item[0]))
        else:
            offset1, avail1 = max(remaining_windows, key=lambda item: (item[1], -item[0]))
        cap1 = min(avail1, SLOT_MAX_BYTES)
        same_bank = (offset1 // 0x10000) == (offset0 // 0x10000)
        payload1, addresses1, unpacked, _, _ = _pack_slot(
            remaining,
            bands,
            offset1 & 0xFFFF,
            0,
            cap1,
            row_cache=row_cache0 if same_bank else None,
            plane_cache=plane_cache0 if same_bank else None,
        )
        if not payload1:
            payload1 = bytearray(b"\x00")
    else:
        offset1, _ = min(remaining_windows, key=lambda item: (item[1], item[0]))
        payload1 = bytearray(b"\x00")
        addresses1 = {}
        unpacked = []

    addresses = dict(addresses0)
    for key, root in addresses1.items():
        addresses[key] = 0x8000 | root
    for offset, reference in by_offset.items():
        for back in (False, True):
            pack_into("<H", payload0, (offset >> 1) + 2*back, addresses.get((references[reference], back), 0))
    lines = (
        f"WALK_HALFSPACE_CODE_BYTES = {CODE_BYTES}",
        f"WALK_HALFSPACE_INDEX_BYTES = {directory_len}",
        f"WALK_HALFSPACE_STORAGE_0 = ${0xC00000 + offset0:06X}",
        f"WALK_HALFSPACE_STORAGE_1 = ${0xC00000 + offset1:06X}",
    )
    stats = dict(
        packedPlanes=len(addresses),
        totalPlanes=len(bands),
        unpackedPlanes=len(unpacked),
        slot0Offset=offset0,
        slot0Bytes=used0,
        slot1Offset=offset1,
        slot1Bytes=len(payload1),
    )
    return ("\n".join(lines) + "\n").encode("ascii"), ((offset0, bytes(payload0)), (offset1, bytes(payload1))), stats


def build_walk_impact_halfspace_dynamic(data, free_windows):
    """Build dynamically placed halfspace tables from cached Q4 certificates."""
    return encode_walk_impact_halfspace_dynamic(
        load_walk_impact_halfspace_certificates(data), free_windows
    )


def _produce(data):
    by_offset, references, bands = _produce_certificates(data)
    directory = bytearray((max(by_offset) >> 1) + 4)
    payloads = [bytearray(directory), bytearray()]
    sizes = {key: len(_encode(shape, 0)[1]) for key, shape in bands.items()}
    addresses = {}
    for key, size in sorted(sizes.items(), key=lambda item: (-item[1], item[0])):
        for index, (_, _, offset, capacity) in enumerate(SLOTS):
            at = len(payloads[index]) + (CODE_BYTES if index == 0 else 0)
            if at + size <= capacity:
                root, blob = _encode(bands[key], (offset & 0xFFFF) + at)
                addresses[key] = (index << 15) | (at + root)
                payloads[index].extend(blob)
                break
        else:
            raise ValueError("authored Q4 halfspace certificates exceed their two ROM slots")
    for offset, reference in by_offset.items():
        for back in (False, True):
            pack_into("<H", payloads[0], (offset >> 1) + 2*back, addresses.get((references[reference], back), 0))
    lines = (
        f"WALK_HALFSPACE_CODE_BYTES = {CODE_BYTES}",
        f"WALK_HALFSPACE_INDEX_BYTES = {len(directory)}",
        *(f"WALK_HALFSPACE_STORAGE_{i} = ${0xC00000+slot[2]:06X}" for i, slot in enumerate(SLOTS)),
    )
    return ("\n".join(lines) + "\n").encode("ascii"), tuple(map(bytes, payloads))


def build_walk_impact_halfspace(data):
    """Cache only the bound authored geometry and current certificate producer."""
    workspace = primary_checkout(Workspace.discover().root)
    source = Path(__file__).resolve()
    empty_source = source.with_name("quake_walk_empty_atlas.py")
    identity = dict(schema="quake-e1m1-walk-halfspace-v1", python=list(version_info[:3]),
                    inputs={name: sha256((data / name).read_bytes()).hexdigest() for name in INPUTS},
                    generator=code_identity([source, empty_source], source.parents[2]))

    def produce(folder):
        include, blobs = _produce(data)
        (folder / INCLUDE).write_bytes(include)
        for slot, blob in zip(SLOTS, blobs, strict=True):
            (folder / slot[1]).write_bytes(blob)

    folder = CaptureCache(workspace / "tmp/cache/quake-playable-walk-halfspace").get_or_create(identity, produce)["directory"]
    return (folder / INCLUDE).read_bytes(), tuple((folder / slot[1]).read_bytes() for slot in SLOTS)
