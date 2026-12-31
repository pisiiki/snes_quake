"""MSU-backed castle attack, pain and death poses omitted from the base QBA."""

from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
from fractions import Fraction
from hashlib import sha256
from pathlib import Path
from struct import Struct
import json

from snes_tooling.quake.quake_assets import parse_mdl
from snes_tooling.quake.quake_billboard_assets import _density_output_extent, rasterize_model_variants
from snes_tooling.quake.quake_grunt_assets import CASTLE_SPRITES, KNIGHT_FRAMES, KNIGHT_MODEL
from snes_tooling.quake.quake_mdl_bakes import MdlBakeContext
from snes_tooling.quake.quake_playable_layout import HALFBANK
from snes_tooling.quake.quake_playable_maps import id_for
from snes_tooling.quake.quake_playable_sprite_stream import VIRTUAL_BANK, cache_bytes
from snes_tooling.quake.quake_weapon_obj import permute_alias_pixels

# Half-open ranges cover each stock combat sequence. Leave walking,
# running and idle cycles on the existing per-family pose reductions.
COMBAT = (
    (17, 53, 76, 97),  # Knight: run attack, two pain sets, attacks, two deaths
    (8, 73, 81, 90),   # Soldier: two deaths, load, three pain sets, shoot
    (33, 136),          # Ogre: swing, smash, shoot, five pain sets, two deaths
    (27, 69),           # Fiend: leap, pain, death, attack
    (29, 54),           # Scrag: ranged attack, pain, death
)
MODELS = ((KNIGHT_MODEL, KNIGHT_FRAMES), *CASTLE_SPRITES[:4])
# 7-bit virtual bank and 9-bit offset in 64-byte units, world w/h, signed left/top.
# Appending the density table to the actor bases saves two bytes in every view.
RECORD = Struct("<HBBbb")
ALIGNMENT = 64
EXTENTS = 256
FIRST_EXTRA = 128
VIEWS = 8


def raster_sizes(density):
    scale = Fraction(str(density))
    return bytes(_density_output_extent(i, scale) for i in range(EXTENTS))


def frame_groups():
    for (model, retained), ranges in zip(MODELS, COMBAT, strict=True):
        frames = tuple(i for lower, upper in zip(ranges[::2], ranges[1::2], strict=True)
                       for i in range(lower, upper) if i not in retained)
        if FIRST_EXTRA + len(frames) > 254:
            raise ValueError(f"{model} overlaps the single-view pose selector")
        yield model, frames


@dataclass(frozen=True)
class CastleSprites:
    directory: bytes
    pixels: bytes
    frames: bytes
    first_bank: int
    actors: int

    def binding(self):
        return sha256(self.directory + self.pixels + self.frames).digest()


def make_castle_sprites(archive, directory, palette=None):
    """Reuse the production master and reduction for all eight camera directions."""
    module = id_for("e1m2")
    directory = Path(directory)
    source = json.loads((directory / "QuakeBSPAliasAssets.json").read_bytes())
    gameplay = json.loads((directory / "QuakeBSPQuakeCGameplay.json").read_bytes())
    names = source["instrumentation"]["modelNames"]
    density = source["rasterDensity"]["mdlWorldUnitsPerTexel"]
    sizes = raster_sizes(density)
    ctx = MdlBakeContext.from_palette(archive.read("gfx/palette.lmp"))
    groups = tuple(frame_groups())
    first_bank = source["format"]["chunkCount"] + 1  # Includes the split QBA0 pixel tail.
    frame_map = bytearray((directory / "QuakeBSPGruntFrames.bin").read_bytes())

    def bake(group):
        model, frames = group
        mdl = parse_mdl(archive.read(model))
        requests = tuple((frame, view) for frame in frames for view in range(VIEWS))
        sprites = rasterize_model_variants((mdl, names.index(model), density, requests, ctx))
        if tuple((sprite.frame, sprite.view) for sprite in sprites) != requests:
            raise ValueError(f"{model} combat poses lost their directional order")
        return len(mdl.frames), sprites

    frame_offset = 0
    bases = {}
    records = bytearray()
    pixels = bytearray()
    with ThreadPoolExecutor(len(groups)) as pool:
        for (model, frames), (length, sprites) in zip(groups, pool.map(bake, groups), strict=True):
            bases[model] = len(records) // (VIEWS * RECORD.size)
            for index, frame in enumerate(frames):
                frame_map[frame_offset + frame] = FIRST_EXTRA + index
            frame_offset += length
            for sprite in sprites:
                raster = sprite.encoded_pixels
                if not 0 < len(raster) == sprite.width * sprite.height <= cache_bytes(module):
                    raise ValueError(f"{model} pose {sprite.frame} exceeds the selected-sprite cache")
                w, h = sprite.projected_width, sprite.projected_height
                if (sizes[w], sizes[h]) != (sprite.width, sprite.height):
                    raise ValueError(f"{model} pose {sprite.frame} has the wrong storage density")
                pixels.extend(bytes(-len(pixels) % ALIGNMENT))
                if len(pixels) % HALFBANK + len(raster) > HALFBANK:
                    pixels.extend(bytes(-len(pixels) % HALFBANK))
                chunk, offset = divmod(len(pixels), HALFBANK)
                bank = first_bank + chunk
                if bank >= VIRTUAL_BANK:
                    raise ValueError("castle sprite tags exceed the virtual bank field")
                pointer = (bank * HALFBANK + offset) // ALIGNMENT
                records.extend(RECORD.pack(pointer, w, h, sprite.left, sprite.top))
                pixels.extend(raster)
    if frame_offset != len(frame_map):
        raise ValueError("castle pose map does not match the stock frame counts")
    if palette is not None:
        pixels = permute_alias_pixels(bytes(pixels), [(0, len(pixels))], palette)
    actors = bytes(bases[actor["model"]] for actor in gameplay["stockGrunts"])
    return CastleSprites(actors + sizes + records, bytes(pixels), bytes(frame_map), first_bank, len(actors))
