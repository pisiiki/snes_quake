"""One native 256x224 panel shared by both mosaic scales.

BG2 carries the warm ink. Large OBJ cells add dark strokes using the
weapon palette. No CGRAM changes, so the moving world keeps all its colors.
"""
from functools import lru_cache
from struct import pack, pack_into

from snes_tooling.quake.quake_bsp_assets import snes_color
from snes_tooling.quake.quake_intermission import pictures
from snes_tooling.quake.quake_status_hud import planar_tile

# Original indices retained in the same banks by all playable palettes.
TITLE = (24, 25, 26, 27, 28, 30)
INK = (94, 99, 100, 101, 102, 103, 104, 105)
SHADOW = (2, 16, 17, 18, 19, 20, 21, 141, 168, 169, 170, 171, 172, 173, 174)
WIDTHS = (192, 144, 144, 144, 16, 16) + (24,) * 10
# Preserve the WinQuake layout in a centered 200-line canvas. The tilemap
# keeps its original aligned coordinates. BG2 scroll moves it with the OBJ.
SCREEN_HEIGHT = 224
PANEL_Y_OFFSET = (SCREEN_HEIGHT - 200) // 2
STATIC = ((0, 32, 24), (1, 0, 64), (2, 0, 104), (3, 0, 144),
          (4, 184, 64), (5, 184, 104), (5, 184, 144))
# Right-align the current value at x=184 and totals at x=248. Skip
# unreachable leading digits in the two counters bounded by map totals.
# Each slot identifies the original IntermissionThree digit, then x and y.
SLOTS = ((0, 112, 64), (1, 136, 64), (2, 160, 64), (3, 200, 64), (4, 224, 64),
         (7, 160, 104), (10, 224, 104),
         (11, 112, 144), (12, 136, 144), (13, 160, 144), (15, 200, 144), (16, 224, 144))
MAP_BYTES = 2048
OAM_BYTES = 544
META_BYTES = MAP_BYTES + OAM_BYTES + 10 * 32 + 4 * len(SLOTS)


def native_pictures(archive):
    """Remap the palette without resampling any original picture pixels."""
    raw = archive.read("gfx/palette.lmp")

    def rgb(i):
        word = snes_color(tuple(raw[i * 3:i * 3 + 3]))
        return tuple(round((word >> shift & 31) * 255 / 31) for shift in (0, 5, 10))

    colors = [rgb(i) for i in range(256)]

    @lru_cache(None)
    def shade(v, title):
        if v == 255 and not title:
            return v
        r, g, b = colors[v]
        # Raise highlights slightly to distinguish the lettering from dark stone.
        lift = 0 if title else 25 * min(1, max(0, (r - 55) / 60))

        def distance(k):
            red, green, blue = colors[k]
            return ((r + lift - red)**2 + 1.3 * (g + lift * .58 - green)**2
                    + (b + lift * .38 - blue)**2)

        return min((TITLE if title else INK) + SHADOW, key=distance)

    title, labels, *symbols = pictures(archive)
    if (title[:2] != (192, 24) or labels[:2] != (160, 144)
            or [pic[:2] for pic in symbols] != [(16, 24)] * 2 + [(24, 24)] * 10):
        raise ValueError("unexpected intermission artwork dimensions")
    yield bytes(shade(v, True) for v in title[2])
    for top in (8, 48, 88):
        for y in range(top, top + 24):
            row = labels[2][160*y:160*y+160]
            if any(v != 255 for v in row[:4] + row[148:]):
                raise ValueError("intermission label would lose ink")
        yield bytes(shade(v, False) for y in range(top, top + 24)
                    for v in labels[2][160*y + 4:160*y + 148])
    for _, _, pixels in symbols:
        yield bytes(shade(v, False) for v in pixels)


def source_graphics(archive):
    return b"QIM3" + b"".join(native_pictures(archive))


def native_panel(archive, forward, palettes):
    for group, bank in ((TITLE, 0), (INK, 3), (SHADOW, 13)):
        for color in group:
            slot = forward[color]
            if (slot // 16 != bank or not slot % 16 or
                    any(p[2*slot:2*slot+2] != palettes[0][2*slot:2*slot+2] for p in palettes[1:])):
                raise ValueError(f"intermission color {color} is not stable in bank {bank}")
    # Reclaim the inactive HUD and weapon regions. Leave menu, pickup and
    # centerprint fonts and both world tilemaps alone. OBJ tiles use stride 16.
    first, second = bytearray(0x3800), bytearray(0x2000)
    tail = bytearray(0x800)
    backgrounds, objects = {}, {}

    def background(tile):
        n = backgrounds.setdefault(tile, len(backgrounds))
        if n >= 192 + 64 + 32:
            raise ValueError("panel BG2 overlaps HUD map")
        # CHR is packed on disk. Use $A000 and $E800, then the end of the second OBJ page,
        # relative to the PPU tile base at $8000.
        if n < 192:
            buf, off, address = first, 0x2000 + n*32, 0xa000 + n*32
        elif n < 256:
            buf, off, address = tail, (n-192)*32, 0xe800 + (n-192)*32
        else:
            buf, off, address = second, 0x1c00 + (n-256)*32, 0xdc00 + (n-256)*32
        buf[off:off+32] = planar_tile(tile, planes=4)
        return (address - 0x8000) // 32

    def sprite(tile):
        n = objects.setdefault(tile, len(objects))
        if n >= 112:
            raise ValueError("panel sprites overlap the BG2 tail")
        buf = first if n < 64 else second
        # Page B borrows $D400..$D7FF for the final 16 world lines.
        index = (n % 64 // 8 + int(n >= 104))*32 + (n % 8)*2
        for y in (0, 1):
            for x in (0, 1):
                off = (index + 16*y + x) * 32
                pixels = bytes(tile[16*j + 8*x + i] for j in range(8*y, 8*y+8) for i in range(8))
                buf[off:off+32] = planar_tile(pixels, planes=4)
        return 0x3a00 | (0x100 if n >= 64 else 0) | index

    blank = background(bytes(64))
    tilemap = bytearray(pack("<H", blank) * 1024)
    oam = bytearray(bytes((0, 240, 0, 0)) * 128 + bytes(32))
    lines = [0] * SCREEN_HEIGHT
    count = 0

    def place(x, y, tile):
        nonlocal count
        y += PANEL_Y_OFFSET
        if count >= 128 or x + 16 > 256 or y + 16 > SCREEN_HEIGHT:
            raise ValueError("panel OAM exceeds viewport or capacity")
        pack_into("<BBH", oam, count*4, x, y, tile)
        oam[512+count//4] |= 2 << (2*(count%4))
        for line in range(y, y+16):
            lines[line] += 1
        count += 1

    def cells(i, size):
        width = WIDTHS[i]
        pic = art[i]
        for y in range(0, 24, size):
            for x in range(0, width, size):
                tile = bytes((forward[v] & 15) if v != 255 and (v in SHADOW) == (size == 16) else 0
                             for j in range(y, y+size) for k in range(x, x+size)
                             for v in (pic[width*j+k] if j < 24 and k < width else 255,))
                yield x, y, tile

    art = tuple(native_pictures(archive))
    indices = bytearray()
    offsets = bytearray()
    for digit, x, y in SLOTS:
        indices.extend(pack("<H", 2*digit))
        offsets.extend(pack("<H", y*8 + x//4))
        for dy in (0, 16):
            for dx in (0, 16):
                place(x+dx, y+dy, 0)
    for i, ox, oy in STATIC:
        for x, y, tile in cells(i, 8):
            pack_into("<H", tilemap, (oy+y)*8 + (ox+x)//4, (0x2000 if not i else 0x2c00) | background(tile))
        for x, y, tile in cells(i, 16):
            if any(tile):
                place(ox+x, oy+y, sprite(tile))
    glyphs = bytearray()
    for i in range(6, 16):
        glyphs.extend(pack("<13H6x", *(0x2c00 | background(tile) for _, _, tile in cells(i, 8)),
                           *(sprite(tile) for _, _, tile in cells(i, 16))))
    if max(lines) > 32 or 2 * max(lines) > 34:
        raise ValueError("panel exceeds sprite scanline budget")
    meta = bytes(tilemap + oam + glyphs + indices + offsets)
    assert len(meta) == META_BYTES
    end = 0x1c00 + 32*max(0, len(backgrounds)-256)
    return meta, bytes(first + second[:0x1400] + tail + second[0x1800:end])
