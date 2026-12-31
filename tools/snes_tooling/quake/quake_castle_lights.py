"""Two resident variants for the castle's single switched style, shared by both scales."""

from dataclasses import dataclass

from snes_tooling.quake.quake_bsp_brush_assets import LIGHTMAP_RECORD
from snes_tooling.quake.quake_lightmap_packing import pack_six_bit_samples
from snes_tooling.quake.quake_playable_layout import GSU_ROM_BYTES, gsu_address
from snes_tooling.quake.quake_switchable_lights import (
    GRID_PAIR, GRID_PAIR_WIDTH_TAG, GRID_POINTER, REPAIR, STYLE_32_OFF, SwitchableLights,
)

CASTLE_LIGHTS = "BSP_E1M2_SWITCHED_LIGHTS"
CASTLE_COLORS = 64


@dataclass(frozen=True)
class CastleLights(SwitchableLights):
    cartridge: bytes
    rom_offset: int
    grid_stride: int
    grid_offsets: dict[tuple[int, int], int]

    def replace_pointers(self, buffer, table, grids, *, local_records=None, local_payloads=None):
        """Mark both world and brush grids after ordinary directory relocation."""
        result = bytearray(buffer)
        repairs = bytearray()
        for face, _ in self.faces[table]:
            at = face * LIGHTMAP_RECORD.size
            old = bytes(result[at:at + GRID_POINTER.size])
            bank, _, width, height, _, _ = LIGHTMAP_RECORD.unpack_from(result, at)
            if bank >= 0x80 or width >= GRID_PAIR_WIDTH_TAG or not 1 <= width * height <= 512:
                raise ValueError("castle light conflicts with an existing grid tag")
            bank, address = gsu_address(self.rom_offset + self.grid_offsets[table, face])
            if bank != gsu_address(self.rom_offset)[0] or address + self.grid_stride >= 0x10000:
                raise ValueError("castle light pair escapes its fixed ROM bank")
            # World grids normally stream, while brush grids are already resident.
            GRID_POINTER.pack_into(result, at, bank | (0 if table else 0x80), address)
            result[at + GRID_POINTER.size] |= GRID_PAIR_WIDTH_TAG
            repairs.extend(REPAIR.pack(table | (GRID_PAIR << 1), face, address, old))
        return bytes(result), bytes(repairs)


def place_castle_lights(lights, layout, module):
    """Keep the color pairs and both six-bit grid banks at one fixed displacement."""
    dark = STYLE_32_OFF * lights.stride
    colors = bytearray(2 * CASTLE_COLORS)
    slots = {}
    tokens = []
    for faces, original in zip(lights.faces, layout.face_colors[module], strict=True):
        by_face = dict(faces)
        indices = bytearray()
        for face, lit in enumerate(original):
            off = lit
            if face in by_face:
                start = by_face[face]
                if lit != lights.payload[start]:
                    raise ValueError("castle lit Flat color differs from its original")
                off = lights.payload[dark + start]
            slot = slots.setdefault((lit, off), len(slots))
            if slot >= CASTLE_COLORS:
                raise ValueError("castle lamp colors exceed their Flat row")
            colors[slot], colors[CASTLE_COLORS + slot] = lit, off
            indices.append(slot)
        tokens.append(bytes(indices))

    offsets = {}
    banks = (bytearray(), bytearray())
    for key, offset, count in lights.grid_spans():
        offsets[key] = len(colors) + len(banks[0])
        for base, bank in zip((0, dark), banks, strict=True):
            start = base + offset + 1
            samples = lights.payload[start:start + count]
            bank.extend(pack_six_bit_samples(bytes(sample & 63 for sample in samples)))
    cartridge = bytes(colors) + b"".join(banks)
    address = layout.allocator.allocate(len(cartridge), (module, CASTLE_LIGHTS), low=0, high=GSU_ROM_BYTES,
                                        alignment=2)
    layout.face_colors[module] = tuple(tokens)
    return CastleLights(lights.stride, lights.payload, lights.faces, lights.brush_directory,
                        cartridge, address, len(banks[0]), offsets)
