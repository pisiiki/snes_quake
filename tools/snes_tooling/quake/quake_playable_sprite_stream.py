"""Mandatory MSU pixel chunks behind virtual QBA sprite pointer tags."""
import struct

from snes_tooling.quake.quake_alias_format import HEADER, SPRITE_DIRECTORY
from snes_tooling.quake.quake_playable_layout import (
    GSU_ROM_BYTES, HALFBANK, Placement, RomAllocationError, gsu_address, gsu_offset,
)
from snes_tooling.quake.quake_playable_maps import id_for

PREFIX = "BSP_ALIAS_"
VIRTUAL_BANK = 0x80
CACHE_BYTES = 0x600


def cache_bytes(module):
    return 0xe00 if module == id_for("e1m2") else CACHE_BYTES


def source_spans(layout, module):
    return sorted((int(name[len(PREFIX):]), span) for (owner, name), span in layout.spans.items()
                  if owner == module and name.startswith(PREFIX) and name[len(PREFIX):].isdigit())


def plan_castle_sprite_copies(layout, module, data):
    """Prefer the Ogre running cycle over infrequent teleport effects."""
    import json
    from snes_tooling.quake.quake_grunt_assets import CASTLE_OGRE

    aliases = json.loads((data / "QuakeBSPAliasAssets.json").read_bytes())
    ogre = aliases["instrumentation"]["modelNames"].index("progs/ogre.mdl")
    return plan_sprite_copies(layout, module, max_bytes=768,
                              long_poses={(ogre, frame) for frame in CASTLE_OGRE[2]})


def plan_sprite_copies(layout, module, *, max_bytes=224, long_poses=()):
    """Fit complete small models and selected over-limit poses into free ROM gaps."""
    spans = source_spans(layout, module)
    control = spans[0][1].payload
    header = HEADER.unpack_from(control)
    models = {}
    selected = []
    for i in range(header[4]):
        row = SPRITE_DIRECTORY.unpack_from(control, header[10] + i * SPRITE_DIRECTORY.size)
        frame = gsu_offset(row[0], row[2]), row[3] * row[4]
        models.setdefault(row[1], []).append(frame)
        # Match SPRITE_WRAM_ADMISSION_BYTES. A demand miss won't keep this raster.
        if (row[1], row[7]) in long_poses and frame[1] > 0x740:
            selected.append(frame)
    chunks = [(i, s.original_offset) for i, s in spans
              if i and layout.placements[s.key].storage == "msu" and len(s.payload) == HALFBANK]
    rasters = {}
    for frames in models.values():
        if all(0 < size <= max_bytes for _, size in frames):
            selected.extend(frames)
    for offset, size in selected:
        for index, base in chunks:
            if base <= offset and offset + size <= base + HALFBANK:
                key = (module, index, offset - base)
                if rasters.setdefault(key, size) != size:
                    raise ValueError("inconsistent sprite raster sizes")
                break
    copies = {}
    previous = layout.allocator.intervals.copy()
    try:
        for key in sorted(rasters, key=lambda k: (-rasters[k], k)):
            size = rasters[key]
            target = layout.allocator.allocate(size, ("sprite", *key), low=0, high=GSU_ROM_BYTES)
            copies[key] = Placement(target, size, "gsu")
    except RomAllocationError:
        layout.allocator.intervals[:] = previous
        return {}
    return copies


def pixel_mapper(layout, module):
    """Only QBA sprite pixels may acquire a virtual tag; control stays in ROM."""
    tail = getattr(layout, "sprite_tails", {}).get(module)
    if tail is not None:
        first = layout.spans[module, "BSP_ALIAS_0"]
        tail_start = first.original_offset + len(first.payload)
        tail_bank = VIRTUAL_BANK + len(source_spans(layout, module))
        if tail_bank > 0xff:
            raise ValueError("sprite tail virtual bank exceeds one byte")

    def pointer(bank, address):
        offset = gsu_offset(bank, address)
        if tail is not None and tail_start <= offset < tail_start + len(tail[1]):
            return tail_bank, offset - tail_start
        matches = [span for span in layout.spans.values() if span.module == module
                   and span.original_offset <= offset < span.original_offset + len(span.payload)]
        if len(matches) != 1:
            raise ValueError("sprite pixel pointer lacks one original alias span")
        span = matches[0]
        suffix = span.name.removeprefix(PREFIX)
        if not span.name.startswith(PREFIX) or not suffix.isdigit():
            raise ValueError("sprite pixel pointer leaves its original QBA family")
        index = int(suffix)
        placement = layout.placements[span.key]
        if placement.storage == "msu":
            if not 1 <= index < VIRTUAL_BANK or len(span.payload) != HALFBANK:
                raise ValueError("invalid virtual sprite pixel chunk")
            relative = offset - span.original_offset
            copy = getattr(layout, "sprite_copies", {}).get((module, index, relative))
            return gsu_address(copy.offset) if copy else (VIRTUAL_BANK + index, relative)
        if placement.storage != "gsu":
            raise ValueError("resident sprite pixel chunk must be GSU-readable")
        return layout.relocate(module, bank, address)
    return pointer


def stream_files(layout, module):
    """Emit actual encoded MSU file seek bases, not GSU or CPU mirror addresses."""
    spans = source_spans(layout, module)
    tail = getattr(layout, "sprite_tails", {}).get(module)
    if not spans or [index for index, _ in spans] != list(range(len(spans))):
        raise ValueError("streamed QBA chunks must be a zero-based source family")
    if len(spans) > VIRTUAL_BANK:
        raise ValueError("sprite virtual bank tag exceeds one byte")
    header = HEADER.unpack_from(spans[0][1].payload)
    if header[:3] != (b"QBA1", 6, HEADER.size) or header[8] != len(spans):
        raise ValueError("streamed sprite header disagrees with its source spans")
    mapper = pixel_mapper(layout, module)
    capacity = cache_bytes(module)
    for sprite in range(header[4]):
        row = SPRITE_DIRECTORY.unpack_from(spans[0][1].payload, header[10] + sprite * SPRITE_DIRECTORY.size)
        bank, address = mapper(row[0], row[2])
        extent = len(tail[1]) if tail is not None and bank == VIRTUAL_BANK + len(spans) else HALFBANK
        if bank >= VIRTUAL_BANK and (not 0 < row[3] * row[4] <= capacity
                                    or address + row[3] * row[4] > extent):
            raise ValueError("streamed sprite raster exceeds its fixed cache/source extent")
    table = bytearray()
    for index, span in spans:
        placement = layout.placements[span.key]
        if not index:
            if placement.storage != "gsu":
                raise ValueError("sprite control chunk zero must remain resident")
            seek = 0
        elif placement.storage == "gsu":
            seek = 0
        else:
            if placement.storage != "msu" or placement.size != HALFBANK:
                raise ValueError("sprite pixel chunks must be complete mandatory MSU images")
            seek = 64 + 2 * placement.offset
            if not 0 <= seek <= 0xFFFFFFFF:
                raise ValueError("encoded sprite MSU seek exceeds uint32")
        table += struct.pack("<I", seek)
    if tail is not None:
        table += struct.pack("<I", 64 + 2 * tail[0])
    extra_files = {}
    pose_include = ""
    if module in getattr(layout, "castle_poses", {}):
        from snes_tooling.quake.quake_playable_layout import gsu_address
        poses, offset = layout.castle_poses[module]
        if len(table) != poses.first_bank * 4:
            raise ValueError("castle pose chunks must follow the base QBA tail")
        for chunk in range(0, len(poses.pixels), HALFBANK):
            table += struct.pack("<I", 64 + 2 * (offset + chunk))
        bank, address = gsu_address(layout.castle_pose_address)
        pose_include = (f"CASTLE_POSE_DIRECTORY_BANK = {bank}\n"
                        f"CASTLE_POSE_DIRECTORY_ADDRESS = {address}\n")
        extra_files["Data/PlayableCastlePoseRows.bin"] = poses.frames
    include = ("; Generated final-module sprite stream binding; source baselines omit it.\n"
        ".ifndef __QUAKE_PLAYABLE_SPRITE_STREAM_I__\n"
        "__QUAKE_PLAYABLE_SPRITE_STREAM_I__ = 1\n"
        + ("PLAYABLE_SPRITE_STREAM = 1\n" if any(
            layout.placements[span.key].storage == "msu" for _, span in spans
        ) else "")
        +
        f"SPRITE_STREAM_BANK_COUNT = {len(table) // 4}\n"
        "SPRITE_STREAM_BANK_RECORD_BYTES = 4\n"
        + pose_include +
        ".endif\n").encode("ascii")
    return {**extra_files, "Data/QuakeBSPPlayableSpriteStream.i": include,
            "Data/QuakeBSPPlayableSpriteStream.bin": bytes(table)}
