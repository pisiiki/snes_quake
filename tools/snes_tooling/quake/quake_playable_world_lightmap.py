"""Keep canonical packed world-lightmap samples in the playable MSU sidecar."""
from __future__ import annotations

from dataclasses import dataclass
from pathlib import Path
from struct import Struct

import numpy as np

from snes_tooling.quake.quake_lightmap_packing import (
    lightmap_location_sample_offset, unpack_six_bit_samples,
)
from snes_tooling.quake.quake_playable_relocation import LIGHTMAP, integer_definitions


RESIDENT_GRIDS = "BSP_WORLD_LIGHTMAP_RESIDENT"
EXPANDED_PREFIX = "BSP_WORLD_LIGHTMAP_EXPANDED_"
RESIDENT_ORIGINALS = "BSP_WORLD_LIGHTMAP_RESIDENT_ORIGINALS"
RESIDENT_BANK_TAG = 0x80
RESIDENT_NIBBLE_WIDTH_TAG = 0x80
RESIDENT_BANK_NIBBLE_WIDTH_TAG = 0xE0
ORIGINAL_NIBBLE_TAG = 0x80
LIGHTMAP_POINTER = Struct("<BH")
ORIGINAL_POINTER = Struct("<HBH")
COMPACT_LIGHTMAP = Struct("<BHBbb")
GROUP_LIGHTMAP = Struct("<HBbb")
GROUP_FIRST_BANK = 0x37
GROUP_STRIDE = 0x3000


def compact_stream_directory(directory, *, groups=False):
    """Pack biased dimensions and move per-face format flags into the bank.

    Streams retain $00..7F. Plain and nibble residents share a physical
    $60..6F bank, encoded in $80..8F and $90..9F respectively. Castle pairs
    use $A0..DF for low ROM banks and $E0..EF for the upper ROM window.
    """
    packed = bytearray()
    for bank, address, width, height, s, t in LIGHTMAP.iter_unpack(directory):
        if bank == 0xff and width == height == 0:
            dimensions = 0
        else:
            if 0x80 <= bank < 0xc0 and width & 0x40:
                bank += 0x20
                width ^= 0x40
            elif 0xe0 <= bank < 0xf0:
                if width & 0x40:
                    width ^= 0x40
                else:
                    bank = (0x90 if width & RESIDENT_NIBBLE_WIDTH_TAG else 0x80) | (bank & 15)
                    width &= ~RESIDENT_NIBBLE_WIDTH_TAG
            elif bank >= 0x80:
                raise ValueError("unrepresentable lightmap bank")
            if not (2 <= width <= 17 and 2 <= height <= 17):
                raise ValueError("unrepresentable streamed lightmap record")
            dimensions = (width - 2) | ((height - 2) << 4)
        if groups:
            # Five streamed halfbanks fit one word at three bytes per group.
            # The final $Fxxx range preserves the unlit palette index.
            if bank == 0xff and address < 256:
                word = 0xf000 + address
            elif GROUP_FIRST_BANK <= bank < GROUP_FIRST_BANK + 5 and address >= 0x8000 and not (address - 0x8000) % 3:
                word = (bank - GROUP_FIRST_BANK) * GROUP_STRIDE + (address - 0x8000) // 3
            else:
                raise ValueError("unrepresentable lightmap group")
            packed.extend(GROUP_LIGHTMAP.pack(word, dimensions, s, t))
        else:
            packed.extend(COMPACT_LIGHTMAP.pack(bank, address, dimensions, s, t))
    return bytes(packed)


def expand_stream_directory(directory, face_count):
    """Recover canonical records before checking source identity or traffic."""
    if len(directory) == face_count * LIGHTMAP.size:
        return directory
    if len(directory) == face_count * GROUP_LIGHTMAP.size:
        expanded = bytearray()
        for word, dimensions, s, t in GROUP_LIGHTMAP.iter_unpack(directory):
            chunk, group = divmod(word, GROUP_STRIDE)
            if chunk == 5 and group < 256 and not dimensions:
                row = (0xff, group, 0, 0)
            elif chunk < 5 and group * 3 < 0x8000:
                row = (GROUP_FIRST_BANK + chunk, 0x8000 + group * 3, 2 + (dimensions & 15), 2 + (dimensions >> 4))
            else:
                raise ValueError("invalid lightmap group")
            expanded.extend(LIGHTMAP.pack(*row, s, t))
        return bytes(expanded)
    if len(directory) != face_count * COMPACT_LIGHTMAP.size:
        raise ValueError("lightmap directory length differs from face count")
    expanded = bytearray()
    for bank, address, dimensions, s, t in COMPACT_LIGHTMAP.iter_unpack(directory):
        if bank == 0xff and not dimensions:
            width = height = 0
        elif bank < 0xf0:
            width, height = (dimensions & 15) + 2, (dimensions >> 4) + 2
            if 0x80 <= bank < 0xa0:
                if bank >= 0x90:
                    width |= RESIDENT_NIBBLE_WIDTH_TAG
                bank = 0xe0 | (bank & 15)
            elif bank >= 0xa0:
                width |= 0x40
                if bank < 0xe0:
                    bank -= 0x20
        else:
            raise ValueError("invalid compact streamed lightmap record")
        expanded.extend(LIGHTMAP.pack(bank, address, width, height, s, t))
    return bytes(expanded)


@dataclass(frozen=True)
class ResidentLightmaps:
    payload: bytes
    pointers: tuple[tuple[int, int, int, int], ...]
    nibble_offsets: frozenset[int]

    @property
    def originals(self):
        return b"".join(
            ORIGINAL_POINTER.pack(face, bank | ORIGINAL_NIBBLE_TAG if offset in self.nibble_offsets else bank, address)
            for face, bank, address, offset in self.pointers
        )

    def relocate(self, directory, bank, address):
        min_address = 0x8000 if bank < 0x40 else 0
        if not 0 <= bank < 0x70 or not min_address <= address < address + len(self.payload) <= 0x10000:
            raise ValueError("Resident lightmaps must fit one GSU ROM bank")
        result = bytearray(directory)
        for face, original_bank, original_address, offset in self.pointers:
            at = face * LIGHTMAP.size
            if LIGHTMAP_POINTER.unpack_from(result, at) != (original_bank, original_address):
                raise ValueError("Resident lightmap directory changed after selection")
            LIGHTMAP_POINTER.pack_into(result, at, bank | RESIDENT_BANK_TAG, address + offset)
            if offset in self.nibble_offsets:
                result[at + LIGHTMAP_POINTER.size] |= RESIDENT_NIBBLE_WIDTH_TAG
        return bytes(result)


def resident_nibble_grid(raw, count):
    """Encode a six-bit grid whose exact range fits in four-bit deltas."""
    samples = unpack_six_bit_samples(raw, 0, count)
    base = min(samples)
    if max(samples) - base > 15:
        return None
    deltas = bytes(sample - base for sample in samples)
    output = bytearray((base | 0xc0,))
    for index in range(0, count - 1, 2):
        output.append(deltas[index] | deltas[index + 1] << 4)
    if count & 1:
        output.append(deltas[-1])
    return bytes(output)


def select_general_resident_lightmaps(
    directory,
    streamed,
    *,
    max_bytes: int,
    nibbles: bool = True,
    visibility=None,
    excluded=(),
) -> tuple[int, ...]:
    """Select lit faces for resident GSU ROM storage using pure authored BSP geometry.

    Groups all lit faces by their canonical encoded grid (nibble-packed when
    lossless and smaller) and greedily selects highest value-per-byte density
    grids up to ``max_bytes``. When ``visibility`` is supplied, each face is
    weighted by the number of non-fallback BSP PVS leaves that can see it
    (pure authored BSP visibility, never gameplay recordings or route state).
    """
    if not 0 < max_bytes <= 0x10000:
        raise ValueError("resident lightmap budget must fit one ROM bank")
    leaf_counts = None
    if visibility is not None:
        rows = np.frombuffer(
            visibility.payload,
            dtype=np.uint8,
            count=visibility.row_count * visibility.stride,
        ).reshape(visibility.row_count, visibility.stride)
        masks = rows[1:, 4:4 + visibility.row_bytes]
        leaf_counts = np.unpackbits(masks, axis=1, bitorder="little")[:, :streamed.face_count].sum(axis=0)
    by_grid: dict[tuple[bool, bytes], list[int]] = {}
    for face in range(streamed.face_count):
        if face in excluded:
            continue
        at = face * LIGHTMAP.size
        bank, address, width, height, _, _ = LIGHTMAP.unpack_from(directory, at)
        if bank == 0xFF:
            continue
        if not streamed.first_bank <= bank < streamed.first_bank + len(streamed.chunks):
            raise ValueError(f"Resident lightmap face {face} has no canonical grid")
        start = address - 0x8000
        count = width * height
        size = (3 * count + 3) // 4
        raw = streamed.chunks[bank - streamed.first_bank][start:start + size]
        if len(raw) != size or not size:
            raise ValueError(f"Resident lightmap face {face} escapes its source carrier")
        compact = resident_nibble_grid(raw, count) if nibbles and width < RESIDENT_NIBBLE_WIDTH_TAG else None
        if compact is not None and len(compact) < len(raw):
            key = (True, compact)
        else:
            key = (False, raw)
        by_grid.setdefault(key, []).append(face)

    if leaf_counts is not None:
        ordered = sorted(
            by_grid.items(),
            key=lambda item: (
                -sum(int(leaf_counts[face]) for face in item[1]) / len(item[0][1]),
                len(item[0][1]),
                item[1][0],
            ),
        )
    else:
        ordered = sorted(
            by_grid.items(),
            key=lambda item: (len(item[0][1]) / len(item[1]), len(item[0][1]), item[1][0]),
        )
    # Raw grids are emitted in first-face order, not score order. Only
    # the last raw grid can omit padding before the byte-aligned nibbles.
    padded_bytes = tail_padding = 0
    last_raw_face = -1
    selected: list[int] = []
    for (is_nibble, grid), faces in ordered:
        padding = 0 if is_nibble else -len(grid) % 3
        last = not is_nibble and faces[0] > last_raw_face
        size = padded_bytes + len(grid) + padding
        if size - (padding if last else tail_padding) > max_bytes:
            continue
        if last:
            last_raw_face, tail_padding = faces[0], padding
        padded_bytes = size
        selected.extend(faces)
    return tuple(sorted(selected))


def build_resident_lightmaps(directory, streamed, faces, *, nibbles=False):
    if not faces or any(type(face) is not int or not 0 <= face < streamed.face_count for face in faces):
        raise ValueError("Resident lightmap selection has an invalid face index")
    if len(set(faces)) != len(faces):
        raise ValueError("Resident lightmap selection contains a repeated face")
    grids = {False: [], True: []}
    for face in sorted(faces):
        at = face * LIGHTMAP.size
        bank, address, width, height, _, _ = LIGHTMAP.unpack_from(directory, at)
        start = address - 0x8000
        count = width * height
        size = (3 * count + 3) // 4
        if not streamed.first_bank <= bank < streamed.first_bank + len(streamed.chunks):
            raise ValueError(f"Resident lightmap face {face} has no canonical grid")
        raw = streamed.chunks[bank - streamed.first_bank][start:start + size]
        if len(raw) != size or not size:
            raise ValueError(f"Resident lightmap face {face} escapes its source carrier")
        if nibbles and width >= RESIDENT_NIBBLE_WIDTH_TAG:
            raise ValueError(f"Resident lightmap face {face} uses the reserved nibble width bit")
        compact = resident_nibble_grid(raw, count) if nibbles else None
        if compact is not None and len(compact) < len(raw):
            grids[True].append((face, bank, address, compact))
        else:
            grids[False].append((face, bank, address, raw))

    payload = bytearray()
    pointers = []
    nibble_offsets = set()
    for compact, rows in grids.items():
        offsets = {}
        for face, bank, address, raw in rows:
            if raw not in offsets:
                if not compact:
                    payload.extend(bytes(-len(payload) % 3))
                offset = len(payload)
                offsets[raw] = offset
                if compact:
                    nibble_offsets.add(offset)
                payload.extend(raw)
            pointers.append((face, bank, address, offsets[raw]))
    if len(payload) > 0x10000:
        raise ValueError("Resident lightmap selection exceeds one ROM bank")
    return ResidentLightmaps(bytes(payload), tuple(sorted(pointers)), frozenset(nibble_offsets))


@dataclass(frozen=True)
class ResidentBankLightmaps:
    chunks: tuple[bytes, ...]
    pointers: tuple[tuple[int, int, int, int, int, bool], ...]

    def relocate(self, directory: bytes, locations: tuple[tuple[int, int], ...]) -> bytes:
        if len(locations) != len(self.chunks):
            raise ValueError("Resident bank lightmap locations disagree with chunk count")
        for (bank, address), chunk in zip(locations, self.chunks, strict=True):
            min_address = 0x8000 if bank < 0x40 else 0
            if not 0 <= bank < 0x70 or not min_address <= address < address + len(chunk) <= 0x10000:
                raise ValueError("Resident bank lightmap chunk exceeds its GSU ROM bank")
        result = bytearray(directory)
        for face, original_bank, original_address, chunk_index, offset, is_nibble in self.pointers:
            at = face * LIGHTMAP.size
            if LIGHTMAP_POINTER.unpack_from(result, at) != (original_bank, original_address):
                raise ValueError("Resident bank lightmap directory changed after packing")
            bank, address = locations[chunk_index]
            LIGHTMAP_POINTER.pack_into(result, at, bank, address + offset)
            if is_nibble:
                width = result[at + LIGHTMAP_POINTER.size]
                if width > 31:
                    raise ValueError(f"Nibble bank lightmap face {face} width exceeds 5-bit tag mask")
                result[at + LIGHTMAP_POINTER.size] = width | RESIDENT_BANK_NIBBLE_WIDTH_TAG
        return bytes(result)


def pack_resident_lightmap_banks(
    directory: bytes,
    plan: WorldLightmapPlan,
    *,
    excluded_faces: frozenset[int] | set[int] = frozenset(),
    max_bank_bytes: int = 0x8000,
    nibbles: bool = True,
) -> ResidentBankLightmaps:
    """Deduplicate and optionally nibble-pack multi-bank resident lightmaps."""
    if not 0 < max_bank_bytes <= 0x8000:
        raise ValueError("resident lightmap bank budget must fit one ROM halfbank")
    rows: list[tuple[int, int, int, bytes, bool]] = []
    for face in range(plan.face_count):
        at = face * LIGHTMAP.size
        bank, address, width, height, _, _ = LIGHTMAP.unpack_from(directory, at)
        if bank == 0xFF:
            continue
        if not plan.first_bank <= bank < plan.first_bank + len(plan.chunks):
            raise ValueError(f"Resident lightmap face {face} has no canonical grid")
        start = address - 0x8000
        count = width * height
        size = (3 * count + 3) // 4
        raw = plan.chunks[bank - plan.first_bank][start:start + size]
        if len(raw) != size or not size:
            raise ValueError(f"Resident lightmap face {face} escapes its source carrier")
        can_nibble = nibbles and face not in excluded_faces and width <= 31
        compact = resident_nibble_grid(raw, count) if can_nibble else None
        if compact is not None and len(compact) < len(raw):
            rows.append((face, bank, address, compact, True))
        else:
            rows.append((face, bank, address, raw, False))

    # Pack 6-bit grids first (3-byte aligned for canonical group reads) and
    # nibble grids with byte alignment, deduplicating across all chunks.
    chunks: list[bytearray] = [bytearray()]
    placed: dict[tuple[bool, bytes], tuple[int, int]] = {}
    pointers: list[tuple[int, int, int, int, int, bool]] = []
    for is_nibble in (False, True):
        for face, orig_bank, orig_addr, payload, flag in rows:
            if flag != is_nibble:
                continue
            key = (flag, payload)
            if key not in placed:
                pad = 0 if is_nibble else (-len(chunks[-1]) % 3)
                if len(chunks[-1]) + pad + len(payload) > max_bank_bytes:
                    chunks.append(bytearray())
                    pad = 0
                if pad:
                    chunks[-1].extend(bytes(pad))
                offset = len(chunks[-1])
                chunks[-1].extend(payload)
                placed[key] = (len(chunks) - 1, offset)
            chunk_index, offset = placed[key]
            pointers.append((face, orig_bank, orig_addr, chunk_index, offset, is_nibble))
    if len(chunks) > len(plan.chunks):
        raise ValueError("Packed resident lightmaps exceed original chunk count")
    return ResidentBankLightmaps(tuple(bytes(c) for c in chunks), tuple(sorted(pointers)))


def restore_resident_lightmaps(directory, originals, bank, address, payload, canonical_banks):
    restored = bytearray(directory)
    entries = tuple(LIGHTMAP.iter_unpack(directory))
    marked = {face for face, (source, *_rest) in enumerate(entries)
              if source != 0xff and source & RESIDENT_BANK_TAG}
    if not marked:
        raise ValueError("Resident world lightmap archive contains no marked faces")
    for face, source_bank, source_address in ORIGINAL_POINTER.iter_unpack(originals):
        packed_nibbles = bool(source_bank & ORIGINAL_NIBBLE_TAG)
        source_bank &= ~ORIGINAL_NIBBLE_TAG
        if face not in marked or source_bank not in canonical_banks:
            raise ValueError("Resident lightmap repair names an unexpected face or bank")
        current_bank, current_address, width, height, _, _ = entries[face]
        if packed_nibbles:
            if not width & RESIDENT_NIBBLE_WIDTH_TAG:
                raise ValueError(f"Resident lightmap face {face} is missing its nibble width tag")
            width &= RESIDENT_NIBBLE_WIDTH_TAG - 1
        count = width * height
        size = (3 * count + 3) // 4
        offset = current_address - address
        source = source_address - 0x8000
        canonical = canonical_banks[source_bank]
        if (current_bank != bank | RESIDENT_BANK_TAG
                or not 0 <= source < source + size <= len(canonical)):
            raise ValueError(f"Resident lightmap face {face} has an invalid canonical range")
        expected = canonical[source:source + size]
        if packed_nibbles:
            expected = resident_nibble_grid(expected, count)
        if (expected is None or not 0 <= offset < offset + len(expected) <= len(payload)
                or payload[offset:offset + len(expected)] != expected):
            raise ValueError(f"Resident lightmap face {face} differs from its canonical packed grid")
        at = face * LIGHTMAP.size
        LIGHTMAP_POINTER.pack_into(restored, at, source_bank, source_address)
        restored[at + LIGHTMAP_POINTER.size] = width
        marked.remove(face)
    if marked:
        raise ValueError("Resident lightmap repair is missing marked faces")
    return bytes(restored)


@dataclass(frozen=True)
class WorldLightmapPlan:
    first_bank: int
    chunks: tuple[bytes, ...]
    face_count: int
    lit_faces: int
    maximum_samples: int
    compact_directory: bytes = b""

    def expanded(self):
        """Group-aligned grids share the same offsets in units of four samples."""
        return tuple(decode_groups(chunk, len(chunk) * 4 // 3) for chunk in self.chunks)

    def include(self, offsets: tuple[int | None, ...]) -> bytes:
        """Expanded QPL1 byte offsets before pairing. Bounds stay in packed bytes."""
        if len(offsets) != len(self.chunks):
            raise ValueError("world lightmap offsets and canonical banks disagree")
        sizes, seeks = [], []
        for chunk, offset in zip(self.chunks, offsets, strict=True):
            if bool(chunk) != (offset is not None):
                raise ValueError("missing nonempty world lightmap MSU extent")
            size = len(chunk)
            seek = 0 if offset is None else 32 + offset
            if offset is not None and not 0x400000 <= offset < offset + size * 4 // 3 <= ((1 << 32) - 64) // 2:
                raise ValueError("world lightmap samples escape the MSU seek range")
            sizes.append(f"${size:04X}")
            seeks.append(f"${seek:08X}")
        return ("PLAYABLE_WORLD_LIGHTMAP_STREAM = 1\n"
                "WORLD_LIGHTMAP_REQUEST_TAG = $4000\n"
                f"WORLD_LIGHTMAP_FIRST_BANK = ${self.first_bank:02X}\n"
                f"WORLD_LIGHTMAP_CHUNK_COUNT = {len(self.chunks)}\n"
                ".macro WORLD_LIGHTMAP_CHUNK_SIZES\n"
                f"        .word {', '.join(sizes)}\n.endmacro\n"
                ".macro WORLD_LIGHTMAP_CHUNK_BASES\n"
                f"        .dword {', '.join(seeks)}\n.endmacro\n").encode("ascii")


def build_world_lightmap_plan(data: Path) -> WorldLightmapPlan:
    fields = integer_definitions((data / "QuakeBSPScene.i").read_text(encoding="utf-8"))
    first = fields["BSP_WORLD_LIGHTMAP_FIRST_GSU_ROM_BANK"]
    faces = fields["BSP_WORLD_FACE_COUNT"]
    count = max(4, fields.get("BSP_WORLD_LIGHTMAP_CHUNK_COUNT", 4))
    chunks = tuple((data / f"QuakeBSPWorldLightmapSamples{index}.bin").read_bytes() for index in range(count))
    directory = (data / "QuakeBSPWorldLightmapDirectory.bin").read_bytes()
    if len(directory) != faces * LIGHTMAP.size or not 0 <= first <= 60:
        raise ValueError("invalid world lightmap face or bank count")
    if any(len(chunk) > 0x8000 for chunk in chunks):
        raise ValueError("world lightmap carrier exceeds its canonical bank")
    lit_faces = 0
    maximum = 0
    for face, (bank, address, width, height, _s, _t) in enumerate(LIGHTMAP.iter_unpack(directory)):
        if bank == 0xff:
            continue
        count = width * height
        index, start = bank - first, address - 0x8000
        size = (3 * count + 3) // 4
        if not 0 <= index < len(chunks) or not 0 < count <= 0x200:
            raise ValueError(f"world lightmap face {face} has invalid bank, phase or dimensions")
        if not 0 <= start < start + size <= len(chunks[index]) or start % 3:
            raise ValueError(f"world lightmap face {face} escapes its group-aligned carrier")
        unpacked = unpack_six_bit_samples(chunks[index], lightmap_location_sample_offset(address, 0), count)
        cpu = decode_groups(chunks[index][start:start + size], count)
        if cpu != bytes(value | 0xc0 for value in unpacked):
            raise AssertionError(f"world lightmap face {face} CPU decoder differs from canonical decoding")
        lit_faces += 1
        maximum = max(maximum, count)
    return WorldLightmapPlan(first, chunks, faces, lit_faces, maximum)


def decode_groups(raw: bytes, count: int) -> bytes:
    """Produce the signed light samples read by the GSU without padding the tail."""
    if len(raw) != (3 * count + 3) // 4 or count < 0:
        raise ValueError("invalid world lightmap group range")
    result = bytearray()
    source = iter(raw)
    while len(result) < count:
        a = next(source)
        result.append(0xc0 | (a & 63))
        if len(result) == count:
            break
        b = next(source)
        result.append(0xc0 | (a >> 6) | ((b & 15) << 2))
        if len(result) == count:
            break
        c = next(source)
        result.append(0xc0 | (b >> 4) | ((c & 3) << 4))
        if len(result) == count:
            break
        result.append(0xc0 | (c >> 2))
    if next(source, None) is not None:
        raise AssertionError("world lightmap CPU decoder left unread bytes")
    return bytes(result)
