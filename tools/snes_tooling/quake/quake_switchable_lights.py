"""Build the stock switchable light styles in the playable renderer's palette."""
from __future__ import annotations

from dataclasses import dataclass, replace
import json
from pathlib import Path
from struct import Struct

import numpy as np

from snes_tooling.quake import quake_bsp_assets as bsp
from snes_tooling.quake import quake_bsp_brush_assets as brush
from snes_tooling.quake.evaluate_quake_bsp_precomposed_surfaces import (
    Lightmap, TEXTURE_COORDINATE_RECORD, load_assets,
)
from snes_tooling.quake.quake_face_colors import face_color
from snes_tooling.quake.quake_lightmap_packing import pack_six_bit_samples, unpack_six_bit_samples
from snes_tooling.quake.quake_playable_layout import GSU_ROM_BYTES, RomAllocationError, gsu_address, gsu_offset
from snes_tooling.quake.quake_playable_world_lightmap import (
    COMPACT_LIGHTMAP, RESIDENT_BANK_NIBBLE_WIDTH_TAG, compact_stream_directory, expand_stream_directory,
)
from snes_tooling.quake.quake_uniform_brush_materials import load_materials


STYLE_32_OFF = 16  # The five lamps named t3 start lit. The other four styles start dark.
FLUORESCENT_OFF = 32
FLUORESCENT_PATTERN = b"mmamammmmammamamaaamammma"
ALL_ON = 15
MASK_COUNT = 64
COLOR_PAGE_SPLIT = 2048
COLOR_ROW_BYTES = 512
GRID_TAG = 0xFE
GRID_POINTER = Struct("<BH")
GRID_DESCRIPTOR = Struct("<HHBB")
GRID_DARK_FALLBACK = 0x80
GRID_WIDTH_MASK = 0x1F
GRID_UNCHANGED = 7
GRID_ALTERNATE = 8
GRID_RESIDENT_CHECKED = 9
GRID_CHECKED_HEADER = 0x80
GRID_TWO_LAMP = 10
GRID_PAIR = 11
GRID_PAIR_WIDTH_TAG = 0x40
GRID_TWO_LAMP_HEADER = 0xC0
GRID_VARIANT_POINTERS = Struct("<3H")
REPAIR = Struct("<BHH3s")
STREAM_SEGMENT = "BSP_E1M1_LIGHT_STYLES_64"
FIVE_STYLE_SEGMENT = "BSP_E1M1_LIGHT_STYLES_32"
FOUR_STYLE_SEGMENT = "BSP_E1M1_LIGHT_STYLES"
REPAIR_SEGMENT = "BSP_E1M1_LIGHT_STYLE_POINTERS"
DIRECTORY_SEGMENT = "BSP_E1M1_SWITCHED_GRID_DIRECTORY"
REFERENCE_COLORS = "QuakeBSPSwitchedFaceColors.bin"


def fluorescent_color_patch(colors: bytes) -> bytes:
    """Encode word index + XOR only if the phase change is independent of every other lamp."""
    if len(colors) != MASK_COUNT * COLOR_ROW_BYTES:
        raise ValueError("invalid switched Flat color table")
    half = FLUORESCENT_OFF * COLOR_ROW_BYTES
    change = bytes(a ^ b for a, b in zip(colors[:half], colors[half:], strict=True))
    delta = change[:COLOR_ROW_BYTES]
    if delta * FLUORESCENT_OFF != change:
        return b""
    records = bytearray()
    for offset in range(0, COLOR_ROW_BYTES, 2):
        pair = delta[offset:offset + 2]
        if any(pair):
            records.append(offset // 2)
            records.extend(pair)
    return bytes(records)


def style_bit(style):
    if style == 10:
        return FLUORESCENT_OFF
    if style == 32:
        return STYLE_32_OFF
    return 1 << (style - 33) if 33 <= style <= 36 else 0


def style_mask(styles):
    return sum(style_bit(style) for style in styles)


def sample_levels(lighting, face, count, active):
    """Use the 'a' and 'm' values (0 and 264) passed to Quake lightstyle."""
    total = np.zeros(count, dtype=np.int32)
    for plane, style in enumerate(face.light_styles):
        if style == 255:
            break
        bit = style_bit(style)
        if bit and not (active ^ (STYLE_32_OFF | FLUORESCENT_OFF)) & bit:
            continue
        start = face.light_offset + plane * count
        total += np.frombuffer(lighting, dtype=np.uint8, count=count, offset=start)
    levels = np.clip((255 * 256 - total * bsp.QUAKE_NEUTRAL_LIGHT_STYLE_SCALE) >> 10, 0, 63)
    return levels.astype(np.uint8).tobytes()


@dataclass(frozen=True)
class SwitchableLights:
    stride: int
    payload: bytes
    # For the world and the packed brush tables, (record index, stream offset).
    faces: tuple[tuple[tuple[int, int], ...], tuple[tuple[int, int], ...]]
    brush_directory: tuple[int, int, int]

    @property
    def directory_bytes(self):
        return GRID_DESCRIPTOR.size * sum(map(len, self.faces))

    @property
    def repair_bytes(self):
        return REPAIR.size * sum(map(len, self.faces))

    def grid_rule(self, offset, count):
        authored = ALL_ON * self.stride + offset + 1
        resident = self.payload[authored:authored + count]
        dark = b"\xff" * count
        all_nonresident_dark = True
        matches = set()
        varying = 0
        for mask in range(MASK_COUNT):
            start = mask * self.stride + offset + 1
            samples = self.payload[start:start + count]
            if samples == resident:
                matches.add(mask)
                varying |= mask ^ ALL_ON
            elif samples != dark:
                all_nonresident_dark = False
        required = (MASK_COUNT - 1) ^ varying
        if matches != {mask for mask in range(MASK_COUNT) if not (mask ^ ALL_ON) & required}:
            raise ValueError(f"switched grid {offset:#x} lacks an exact resident style predicate")
        if all_nonresident_dark and len(matches) < MASK_COUNT:
            required |= GRID_DARK_FALLBACK
        return resident, required

    def grid_spans(self):
        faces = [(table, face, offset) for table, rows in enumerate(self.faces) for face, offset in rows]
        if not faces:
            return
        ends = [entry[2] for entry in faces[1:]] + [self.stride]
        for (table, face, offset), end in zip(faces, ends, strict=True):
            count = end - offset - 1
            if not 0 < count <= 512:
                raise ValueError("switchable grid stream offsets are inconsistent")
            yield (table, face), offset, count

    def exact_alternates(self):
        """Yield single-lamp two-state grids that still use the checked stream."""
        for key, offset, count in self.grid_spans():
            resident, mask = self.grid_rule(offset, count)
            if not mask or mask & GRID_DARK_FALLBACK or mask.bit_count() != 1:
                continue
            alternates = {
                self.payload[start:start + count]
                for style in range(MASK_COUNT) if (style ^ ALL_ON) & mask
                for start in (style * self.stride + offset + 1,)
            }
            if len(alternates) != 1:
                continue
            alternate = alternates.pop()
            if alternate == resident or any(level < 0xC0 for level in alternate):
                raise ValueError("unexpected nonresident switched grid data")
            yield key, mask, pack_six_bit_samples(bytes(level & 63 for level in alternate))

    def allocate_grid_records(self, allocator, module):
        local = {}
        # Each placed record saves an entire STOP, so fit more grids first.
        for key, mask, samples in sorted(self.exact_alternates(), key=lambda row: (len(row[2]), row[0])):
            table, face = key
            name = f"BSP_E1M1_SWITCHED_LOCAL_{table}_{face}"
            try:
                offset = allocator.allocate(4 + len(samples), (module, name),
                                            low=0, high=GSU_ROM_BYTES, alignment=1)
            except RomAllocationError:
                continue  # The original checked stream still covers unplaced grids.
            local[key] = offset, name, mask, samples
        # Use complete local variants when two lamp bits describe every
        # authored state. The table and sample payloads share one ROM bank.
        for key, offset, count in self.grid_spans():
            if key in local:
                continue
            _, rule = self.grid_rule(offset, count)
            mask = rule & (MASK_COUNT - 1)
            if not mask or (rule & GRID_DARK_FALLBACK and mask.bit_count() == 1):
                continue
            table, face = key
            variants = self.two_lamp_variants(offset, count, mask) if mask.bit_count() == 2 else None
            if variants is not None:
                name = f"BSP_E1M1_SWITCHED_TWO_LAMP_{table}_{face}"
                size = 4 + GRID_VARIANT_POINTERS.size + sum(map(len, variants))
                try:
                    offset_rom = allocator.allocate(size, (module, name), low=0, high=GSU_ROM_BYTES, alignment=1)
                except RomAllocationError:
                    pass
                else:
                    local[key] = offset_rom, name, mask, variants
                    continue
            # A bounded resident-only record retains the checked fallback.
            name = f"BSP_E1M1_SWITCHED_RESIDENT_{table}_{face}"
            try:
                offset_rom = allocator.allocate(6, (module, name), low=0, high=GSU_ROM_BYTES, alignment=1)
            except RomAllocationError:
                continue
            local[key] = offset_rom, name, mask, None
        return local

    def two_lamp_variants(self, offset, count, mask):
        low = mask & -mask
        variants = {}
        for style in range(MASK_COUNT):
            off = (style ^ ALL_ON) & mask
            start = style * self.stride + offset + 1
            samples = self.payload[start:start + count]
            if variants.setdefault(off, samples) != samples:
                return None
        return tuple(pack_six_bit_samples(bytes(value & 63 for value in variants[off]))
                     for off in (low, mask ^ low, mask))

    def replace_pointers(self, buffer, table, grids, *, local_records=None, local_payloads=None):
        result = bytearray(buffer)
        repairs = bytearray()
        records = tuple(brush.LIGHTMAP_RECORD.iter_unpack(result))
        allowed_tags = (0, RESIDENT_BANK_NIBBLE_WIDTH_TAG) if table == 0 else (0,)
        if any((width & ~GRID_WIDTH_MASK) not in allowed_tags or (bank >= 0x40 and bank != 0xFF)
               for bank, _, width, _, _, _ in records):
            raise ValueError("E1M1 lightmap directory uses reserved bank or width bits")
        for face, offset in self.faces[table]:
            at = face * brush.LIGHTMAP_RECORD.size
            original = bytes(result[at:at + GRID_POINTER.size])
            bank, address, width, height, _, _ = records[face]
            count = width * height
            if width > GRID_WIDTH_MASK or bank >= 0x40 or not 0 < count <= 512 or offset + 1 + count > self.stride:
                raise ValueError("switchable light requires a bounded resident lightmap")
            descriptor = len(grids) * GRID_DESCRIPTOR.size
            resident, rule = self.grid_rule(offset, count)
            lamp = rule & (MASK_COUNT - 1)
            mode = 0
            local = (local_records or {}).get((table, face))
            if local is not None:
                offset_rom, name, mask, samples = local
                if not mask or mask != lamp:
                    raise ValueError("linked local grid disagrees with its authored lamp mask")
                if isinstance(samples, tuple):
                    if mask.bit_count() != 2 or samples != self.two_lamp_variants(offset, count, mask):
                        raise ValueError("linked two-lamp grid changes an authored sample")
                    mode = GRID_TWO_LAMP
                    _, linked_address = gsu_address(offset_rom)
                    first = linked_address + 4 + GRID_VARIANT_POINTERS.size
                    pointers = GRID_VARIANT_POINTERS.pack(first, first + len(samples[0]),
                                                         first + len(samples[0]) + len(samples[1]))
                    payload = original + bytes((mask | GRID_TWO_LAMP_HEADER,)) + pointers + b"".join(samples)
                elif samples is None:
                    mode = GRID_RESIDENT_CHECKED
                    payload = original + bytes((mask | GRID_CHECKED_HEADER,)) + descriptor.to_bytes(2, "little")
                else:
                    if rule & GRID_DARK_FALLBACK or len(samples) != (count * 6 + 7) // 8:
                        raise ValueError("linked alternate grid disagrees with its authored size or rule")
                    other = bytes(level | 0xC0 for level in unpack_six_bit_samples(samples, 0, count))
                    for style in range(MASK_COUNT):
                        start = style * self.stride + offset + 1
                        expected = other if (style ^ ALL_ON) & mask else resident
                        if self.payload[start:start + count] != expected:
                            raise ValueError("linked alternate grid changes an authored sample")
                    mode = GRID_ALTERNATE
                    payload = original + bytes((mask,)) + samples
                pointer_bank, descriptor = gsu_address(offset_rom)
                GRID_POINTER.pack_into(result, at, pointer_bank | 0x80, descriptor)
                local_payloads.append((offset_rom, name, payload))
            elif rule == 0:
                mode = GRID_UNCHANGED
            elif rule & GRID_DARK_FALLBACK and lamp.bit_count() == 1:
                mode = lamp.bit_length()
                if (mode << 5) == RESIDENT_BANK_NIBBLE_WIDTH_TAG:
                    raise ValueError(f"switchable light ordinal {mode} collides with resident nibble tag")
                result[at + GRID_POINTER.size] |= mode << 5
            else:
                GRID_POINTER.pack_into(result, at, GRID_TAG, descriptor)
            grids.append((offset, bank, address, count))
            repairs.extend(REPAIR.pack(table | (mode << 1), face, descriptor, original))
        return bytes(result), bytes(repairs)

    def resident_grid_directory(self, rom, grids):
        """Prove packed cartridge samples agree with the authored resident grid."""
        directory = bytearray()
        for offset, bank, address, count in grids:
            if bank >= 0x40 or not 0 < count <= 512:
                raise ValueError("switchable grid needs group-aligned resident samples")
            start = gsu_offset(bank, address)
            size = (count * 6 + 7) // 8
            if address + size > 0x10000 or offset + 1 + count > self.stride:
                raise ValueError("switchable grid crosses its linked sample range")
            decoded = unpack_six_bit_samples(rom[start:start + size], 0, count)
            resident, required = self.grid_rule(offset, count)
            if bytes(sample | 0xC0 for sample in decoded) != resident:
                raise ValueError("relocated resident grid differs from the authored samples")
            directory.extend(GRID_DESCRIPTOR.pack(offset, address, required, bank))
        if len(directory) != self.directory_bytes:
            raise ValueError("linked switched grid directory differs from its allocation")
        return bytes(directory)

    def color_tables(self, original):
        """One byte per face selects its intensity sequence in the face's page."""
        pages = ({}, {})
        tokens = []
        for table, (rows, colors) in enumerate(zip(self.faces, original, strict=True)):
            offsets = dict(rows)
            result = bytearray()
            for index, color in enumerate(colors):
                if index in offsets:
                    offset = offsets[index]
                    pattern = bytes(self.payload[m * self.stride + offset] for m in range(MASK_COUNT))
                    if pattern[ALL_ON] != color:
                        raise ValueError("fully illuminated Flat face differs from its original color")
                else:
                    pattern = bytes([color]) * MASK_COUNT
                patterns = pages[int(table == 1 or index >= COLOR_PAGE_SPLIT)]
                token = patterns.setdefault(pattern, len(patterns))
                if token >= 256:
                    raise ValueError("E1M1 switchable color page exceeds its byte index")
                result.append(token)
            tokens.append(bytes(result))
        rows = bytearray(MASK_COUNT * COLOR_ROW_BYTES)
        for page, patterns in enumerate(pages):
            for pattern, index in patterns.items():
                rows[256 * page + index::COLOR_ROW_BYTES] = pattern
        return tuple(tokens), bytes(rows)

    def linked_grids(self, module, segment_files, local_records, *, compact_world=False):
        names = [name for name in ("BSP_WORLD_LIGHTMAP_DIRECTORY", "BSP_WORLD_LIGHTMAP_DIRECTORY_TAIL")
                 if (module, name) in segment_files]
        parts = [Path(segment_files[module, name]).read_bytes() for name in names]
        grids = []
        local_payloads = []
        world = b"".join(parts)
        if compact_world:
            world = expand_stream_directory(world, len(world) // COMPACT_LIGHTMAP.size)
        combined, repairs = self.replace_pointers(
            world, 0, grids, local_records=local_records, local_payloads=local_payloads)
        if compact_world:
            combined = compact_stream_directory(combined)
        changed = {}
        cursor = 0
        for name, original in zip(names, parts, strict=True):
            changed[module, name] = combined[cursor:cursor + len(original)]
            cursor += len(original)
        bank, start, size = self.brush_directory
        key = (module, f"BSP_BRUSH_RUNTIME_{bank}")
        payload = Path(segment_files[key]).read_bytes()
        end = start + size
        if end > len(payload):
            raise ValueError("linked brush lightmap directory escapes its runtime bank")
        brush, brush_repairs = self.replace_pointers(
            payload[start:end], 1, grids, local_records=local_records, local_payloads=local_payloads)
        changed[key] = payload[:start] + brush + payload[end:]
        return changed, repairs + brush_repairs, grids, local_payloads


def restore_grid_pointers(files, meta, repairs):
    section = next(r for r in meta["runtime"]["sections"] if r["name"] == "LIGHTDIR")
    names = ("QuakeBSPWorldLightmapDirectory.bin",
             f"QuakeBSPBrushRuntime{section['bank'] - meta['runtime']['firstBank']}.bin")
    buffers = tuple(bytearray(files[name]) for name in names)
    for selector, index, offset, original in REPAIR.iter_unpack(repairs):
        table, mode = selector & 1, selector >> 1
        at = (section["address"] - 0x8000 if table else 0) + index * brush.LIGHTMAP_RECORD.size
        pointer = buffers[table][at:at + GRID_POINTER.size]
        bank, address = GRID_POINTER.unpack(pointer)
        if mode == GRID_PAIR:
            width_at = at + GRID_POINTER.size
            if (address != offset or bool(bank & 0x80) != (table == 0)
                    or not buffers[table][width_at] & GRID_PAIR_WIDTH_TAG):
                raise ValueError("castle light pair does not match its archived face")
            buffers[table][width_at] &= ~GRID_PAIR_WIDTH_TAG
            buffers[table][at:at + GRID_POINTER.size] = original
            continue
        if mode in (0, GRID_ALTERNATE, GRID_RESIDENT_CHECKED, GRID_TWO_LAMP):
            valid = address == offset and (bank == GRID_TAG if mode == 0 else 0x80 <= bank < 0xF0)
            if not valid:
                raise ValueError("linked switchable light does not point to its archived face")
            buffers[table][at:at + GRID_POINTER.size] = original
            continue
        width_at = at + GRID_POINTER.size
        if not 1 <= mode <= GRID_UNCHANGED or pointer != original:
            raise ValueError("linked switchable light does not point to its archived face")
        if buffers[table][width_at] >> 5 != (0 if mode == GRID_UNCHANGED else mode):
            raise ValueError("linked switched grid has a mismatched width tag")
        buffers[table][width_at] &= GRID_WIDTH_MASK
    for name, result in zip(names, buffers, strict=True):
        files[name] = bytes(result)


def build_switchable_lights(data, pak, *, palette_map=None, map_name="e1m1"):
    data = Path(data)
    if b"\0" + FLUORESCENT_PATTERN + b"\0" not in pak.read("progs.dat"):
        raise ValueError("original fluorescent light style is missing")
    source = brush._parse_bsp(pak.read(f"maps/{map_name}.bsp"))
    world = load_assets(data)
    textures, _, _, bindings = load_materials(data)
    colors = np.fromfile(data / "QuakeBSPTexturePalette.bin", dtype="<u2").astype(np.int64)
    palette = (colors[:, None] >> np.array([0, 5, 10])) & 31
    if palette_map is None:
        palette_map = bytes(range(256))
    brush_meta = json.loads(bindings["QuakeBSPBrushAssets.json"])
    runtime = brush_meta["runtime"]
    sections = brush.decode_runtime_sections(tuple(
        bindings[f"QuakeBSPBrushRuntime{i}.bin"] for i in range(runtime["bankCount"])))
    coordinates = sections["TEXCOORD"]
    if "TEXCOORD" in runtime.get("offlineSourceGeometry", {}):
        coordinates = (data / "QuakeBSPBrushBakeTexcoord.bin").read_bytes()
    coordinates = tuple(TEXTURE_COORDINATE_RECORD.iter_unpack(coordinates))
    directory = next(entry for entry in runtime["sections"] if entry["name"] == "LIGHTDIR")
    brush_directory = (directory["bank"] - runtime["firstBank"], directory["address"] - 0x8000,
                       len(sections["LIGHTDIR"]))

    faces = ([], [])
    masks = [bytearray() for _ in range(MASK_COUNT)]

    def add(table, index, face, polygon, texture, light):
        mask = style_mask(face.light_styles)
        if not mask:
            return
        if light.bank == 0xFF or face.light_offset < 0 or not polygon:
            raise ValueError("missing source light samples on a switched face")
        count = light.width * light.height
        choices = {}
        faces[table].append((index, len(masks[0])))
        for active, output in enumerate(masks):
            local = active & mask
            if local not in choices:
                levels = sample_levels(source.lighting, face, count, local)
                color = face_color(polygon, textures[texture], replace(light, samples=levels),
                                   0, world.colormap, palette)
                choices[local] = bytes((palette_map[color],)) + bytes(0xC0 | value for value in levels)
            output.extend(choices[local])

    first_world = source.models[0][14]
    for index, ((first, count), texture, light) in enumerate(zip(
            world.faces, world.face_texture_ids, world.lightmaps, strict=True)):
        add(0, index, source.faces[first_world + index], world.face_texture_coordinates[first:first + count],
            texture, light)
    for index, (face, light) in enumerate(zip(brush.FACE_RECORD.iter_unpack(sections["FACES"]),
                                             brush.LIGHTMAP_RECORD.iter_unpack(sections["LIGHTDIR"]), strict=True)):
        first, count, texture, _, source_id = face
        if source_id >= len(source.faces):
            continue  # Separately sourced brush models have their own lighting lump.
        bank, address, width, height, s, t = light
        add(1, index, source.faces[source_id], coordinates[first:first + count], texture,
            Lightmap(bank, address, width, height, s * 16, t * 16, None))
    stride = len(masks[0])
    if not 0 < stride < 0x8000 or any(len(row) != stride for row in masks):
        raise ValueError("switchable light banks must have equal, word-addressable extents")
    return SwitchableLights(stride, b"".join(masks), tuple(tuple(rows) for rows in faces), brush_directory)
