"""Compile the START world leaf ambience and its two complete stock loops."""

from pathlib import Path

from snes_tooling.quake.quake_alias_billboards import _locate_leaf, _parse_spatial_bsp
from snes_tooling.quake.quake_bsp_assets import LUMP_LEAVES, lump_data, lump_ranges, unpack_records
from snes_tooling.quake.quake_snes_realtime_sound import resample_wave_pcm
from snes_tooling.quake.quake_snes_soundtrack import encode_brr, parse_quake_wave


LAYERS = (("WATER", "ambience/water1.wav"), ("WIND", "ambience/wind2.wav"))
ENCODE_RATE = 4000
AUDIBLE_GAIN = 76  # floor(255 * the stock ambient_level setting of 0.3).


def leaf_masks(bsp, world_leaf_count):
    lumps = lump_ranges(bsp)
    records = unpack_records(lump_data(bsp, lumps, LUMP_LEAVES), "<ii6hHH4B")
    if not 0 < world_leaf_count <= len(records):
        raise ValueError("START ambience world leaf count escapes the source BSP")
    flags = []
    for record in records[:world_leaf_count]:
        water, wind = record[-4:-2]
        if water not in (0, 255) or wind not in (0, 255):
            raise ValueError("START ambient bytes no longer fit the binary leaf masks")
        flags.append((int(bool(wind)) << 1) | int(bool(water)))
    return flags


def leaf_audio_outputs(archive, bsp, entities):
    spatial = _parse_spatial_bsp(bsp)
    flags = leaf_masks(bsp, spatial.vis_leaf_count + 1)
    spawn = next(entity for entity in entities if entity["classname"] == "info_player_start")
    x, y, z = map(float, spawn["origin"].split())
    spawn_mask = flags[_locate_leaf((x, y, z + 22), spatial)]
    outputs = {}
    include = [f"START_LEAF_AMBIENT_COUNT = {len(flags)}", f"START_LEAF_AMBIENT_SPAWN = {spawn_mask}",
               f"START_LEAF_AMBIENT_GAIN = {AUDIBLE_GAIN}"]
    for label, sound in LAYERS:
        wave = parse_quake_wave(archive.read("sound/" + sound), sound)
        if wave.loop_start != 0:
            raise ValueError(f"START ambience {sound} requires its original sample-zero loop")
        samples = resample_wave_pcm(wave, output_rate_hz=ENCODE_RATE, bandlimit=True)
        loop = bytearray(encode_brr(samples, initial_silence=False, first_filter_zero=True))
        loop[-9] |= 3
        encoded_samples = len(loop) // 9 * 16
        pitch = round(encoded_samples * wave.sample_rate_hz * 4096 / (len(wave.samples) * 32000))
        outputs[Path(f"QuakeBSPStart{label.title()}.brr")] = bytes(loop)
        include.extend((f"START_{label}_BRR_BYTES = {len(loop)}", f"START_{label}_PITCH = {pitch}"))
    packed = bytearray((len(flags) + 3) // 4)
    for index, flag in enumerate(flags):
        packed[index // 4] |= flag << (2 * (index % 4))
    outputs[Path("QuakeBSPStartLeafAudio.i")] = ("\n".join(include) + "\n").encode("ascii")
    outputs[Path("QuakeBSPStartLeafAudio.bin")] = bytes(packed) + b"\x00"
    return outputs
