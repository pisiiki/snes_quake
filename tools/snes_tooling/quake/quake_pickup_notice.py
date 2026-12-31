"""Build the console rows and mixed-case font used by campaign pickups."""

from struct import pack, unpack_from
from textwrap import wrap

from snes_tooling.quake.quake_bsp_assets import PakArchive, locate_quake_pak

# IDs follow PickupNotice.s. The Super Shotgun wraps into two rows.
MESSAGES = (
    "You got the shells", "You got the nails", "You got the nailgun", "You got armor",
    "You receive 15 health", "You receive 25 health", "You receive 100 health",
    "You got the Quad Damage", "You got the Biosuit", "You get 5 shells",
    "You got the Double-barrelled Shotgun",
    "You get 2 rockets",
)
MAP_VRAM = 0xBA00
FONT_VRAM = 0xBB00


def console_font(wad):
    count, directory = unpack_from("<II", wad, 4)
    for i in range(count):
        offset, stored, size, kind, compression, _, name = unpack_from(
            "<IIIBBH16s", wad, directory + 32 * i)
        if name.rstrip(bytes(1)).upper() == b"CONCHARS":
            if (kind, compression, stored, size) != (68, 0, 16384, 16384):
                raise ValueError("unexpected shareware console font format")
            return wad[offset:offset + size]
    raise ValueError("missing shareware CONCHARS")


# Map CONCHARS palette indices (0, 2, 4..10) to BG2 subpalette 0 indices so
# subtracting COLDATA RGB5(10,10,10) reproduces shades 4..10 (RGB5 7..19)
# bit-exactly and turns shade 2 (RGB5 3,3,3) into a crisp black outline.
CONCHARS_TO_BG2_PAL0 = {
    0: 0,
    2: 8,
    4: 1,
    5: 2,
    6: 3,
    7: 4,
    8: 5,
    9: 6,
    10: 7,
}


def encode_pickup_glyph_4bpp(font, origin):
    """Encode one 8x8 CONCHARS glyph into SNES 4bpp planar format using BG2 pal 0."""
    planes = [[0] * 8 for _ in range(4)]
    for y in range(8):
        for x in range(8):
            raw = font[origin + 128 * y + x]
            color = CONCHARS_TO_BG2_PAL0.get(raw)
            if color is None:
                color = 8 if raw <= 3 else min(7, max(1, raw - 3))
            bit = 1 << (7 - x)
            for p in range(4):
                if color & (1 << p):
                    planes[p][y] |= bit
    tile = bytearray(32)
    for y in range(8):
        tile[y * 2] = planes[0][y]
        tile[y * 2 + 1] = planes[1][y]
        tile[16 + y * 2] = planes[2][y]
        tile[16 + y * 2 + 1] = planes[3][y]
    return bytes(tile)


def build_pickup_display(pak_path=None):
    font = console_font(PakArchive(locate_quake_pak(pak_path)).read("gfx.wad"))
    rows = [""] + [row for message in MESSAGES for row in wrap(message, width=30, break_on_hyphens=False)]
    if len(rows) != 14 or rows[12] != "Shotgun":
        raise ValueError("pickup message IDs disagree with the client console width")
    chars = sorted(set("".join(rows)) - {" "})
    graphics = bytearray()
    tiles = {" ": 0xC0}
    for char in chars:
        tiles[char] = 0x2000 + (FONT_VRAM - 0x6000 + len(graphics)) // 32
        origin = (ord(char) // 16) * 8 * 128 + (ord(char) % 16) * 8
        graphics.extend(encode_pickup_glyph_4bpp(font, origin))
    if FONT_VRAM + len(graphics) > 0xC000:
        raise ValueError("pickup glyphs overlap the HUD atlas tail")
    maps = b"".join(pack("<32H", *(tiles[c] for c in (" " + row).ljust(32))) for row in rows)
    return maps, bytes(graphics)


def build_pickup_blend():
    """One small component table covers all scene palettes, flash ages and artifacts."""
    channels = bytearray()
    for channel, target in enumerate((215, 186, 69)):
        for artifact, power in (((0, 0, 0), 0), ((0, 0, 255), 30), ((0, 255, 0), 20)):
            for remaining in range(1, 31):
                strength = 50 * remaining // 30
                for value in range(32):
                    source = value * 8
                    bonus = source + ((target - source) * strength // 256)
                    final = bonus + ((artifact[channel] - bonus) * power // 256)
                    channels.append(final >> 3)
    # A16 reads one byte of lookahead. Keep it in the same bank, too.
    return bytes(channels) + bytes(1)


def pack_pickup_blend(channels):
    """Encode each 32-color row as a starting color and 31 one-bit increments."""
    if len(channels) != 3 * 90 * 32 + 1:
        raise ValueError("unexpected pickup blend table size")
    rows = bytearray()
    for start in range(0, len(channels) - 1, 32):
        row = channels[start:start + 32]
        steps = [b - a for a, b in zip(row, row[1:])]
        if any(step not in (0, 1) for step in steps):
            raise ValueError("pickup blend row is not monotone in unit steps")
        rows.extend(pack("<BI", row[0], sum(step << i for i, step in enumerate(steps))))
    return bytes(rows)
