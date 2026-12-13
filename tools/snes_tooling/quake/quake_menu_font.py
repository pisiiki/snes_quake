"""Build the authentic Quake CONCHARS pause-menu font, highlight font, and palettes."""

from struct import pack

from snes_tooling.quake.quake_bsp_assets import PakArchive, locate_quake_pak
from snes_tooling.quake.quake_pickup_notice import console_font

RUNTIME_MENU_ASCII_FIRST = 32
RUNTIME_MENU_ASCII_LAST = 90
RUNTIME_MENU_FONT_TILE_COUNT = RUNTIME_MENU_ASCII_LAST - RUNTIME_MENU_ASCII_FIRST + 1
RUNTIME_MENU_GLYPH_CHARS = " -1234ABCDEFGHIKLMNOPRSTUVWXY"

# Map raw CONCHARS 0..127 palette indices (0, 2, 4..11) to 4bpp tile indices
# matching CONCHARS_TO_BG2_PAL0 so BG2 centerprints (START/E1M1) and the OBJ
# pause menu share one tile atlas and both render authentic multi-tone shading.
CONCHARS_TO_MENU_NORMAL = {
    0: 0,
    2: 8,
    4: 1,
    5: 2,
    6: 3,
    7: 4,
    8: 5,
    9: 6,
    10: 7,
    11: 7,
}

# 7-shade beveled Quake gold ramp for OBJ palette 6 (indices 1..7), matching
# CONCHARS luminance steps scaled to Quake's gold menu highlight RGB5(31,30,18).
HIGHLIGHT_GOLD_RGB5 = (
    (12, 10, 4),
    (15, 13, 5),
    (19, 16, 7),
    (22, 20, 9),
    (25, 23, 12),
    (28, 27, 15),
    (31, 30, 18),
)
HIGHLIGHT_SHADOW_RGB5 = (2, 0, 0)
HIGHLIGHT_BAR_RGB5 = (13, 0, 0)


def _bgr555(r: int, g: int, b: int) -> int:
    return (r & 31) | ((g & 31) << 5) | ((b & 31) << 10)


def encode_menu_glyph_4bpp(font: bytes, code: int, *, background: int = 0) -> bytes:
    """Encode one 8x8 CONCHARS glyph into SNES 4bpp planar OBJ format."""
    origin = (code // 16) * 8 * 128 + (code % 16) * 8
    planes = [[0] * 8 for _ in range(4)]
    for y in range(8):
        for x in range(8):
            raw = font[origin + 128 * y + x]
            if raw == 0:
                color = background
            else:
                color = CONCHARS_TO_MENU_NORMAL.get(raw)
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


def build_menu_conchars_palette(quake_palette: bytes) -> bytes:
    """Build 64-byte CGRAM payload for OBJ palette 6 (selected) and OBJ palette 7 (normal)."""
    if len(quake_palette) != 768:
        raise ValueError("unexpected Quake palette.lmp size")
    pal6 = [0] * 16
    for index, rgb5 in enumerate(HIGHLIGHT_GOLD_RGB5, start=1):
        pal6[index] = _bgr555(*rgb5)
    pal6[8] = _bgr555(*HIGHLIGHT_SHADOW_RGB5)
    pal6[15] = _bgr555(*HIGHLIGHT_BAR_RGB5)

    pal7 = [0] * 16
    for raw_index, slot in CONCHARS_TO_MENU_NORMAL.items():
        if raw_index in (0, 11):
            continue
        r = quake_palette[raw_index * 3] >> 3
        g = quake_palette[raw_index * 3 + 1] >> 3
        b = quake_palette[raw_index * 3 + 2] >> 3
        pal7[slot] = _bgr555(r, g, b)
    return pack("<32H", *pal6, *pal7)


def build_runtime_menu_font(pak_path=None) -> tuple[bytes, bytes, bytes]:
    """Return (normal_font_1888B, highlight_font_928B, palette_64B) from shareware PAK."""
    archive = PakArchive(locate_quake_pak(pak_path))
    font = console_font(archive.read("gfx.wad"))
    quake_palette = archive.read("gfx/palette.lmp")
    normal = b"".join(
        encode_menu_glyph_4bpp(font, code, background=0)
        for code in range(RUNTIME_MENU_ASCII_FIRST, RUNTIME_MENU_ASCII_LAST + 1)
    )
    highlight = b"".join(
        encode_menu_glyph_4bpp(font, ord(ch), background=15)
        for ch in RUNTIME_MENU_GLYPH_CHARS
    )
    palette = build_menu_conchars_palette(quake_palette)
    return normal, highlight, palette
