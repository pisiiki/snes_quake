"""Compile the authored START flames and their MDL group animation clocks."""
from bisect import bisect_right
from collections import Counter
from dataclasses import dataclass
from hashlib import sha256
from math import isfinite
from pathlib import Path

from snes_tooling.quake.quake_alias_billboards import _locate_leaf, _origin_q2, _parse_spatial_bsp
from snes_tooling.quake.quake_assets import parse_mdl
from snes_tooling.quake.quake_snes_realtime_sound import resample_wave_pcm
from snes_tooling.quake.quake_snes_soundtrack import encode_brr, parse_quake_wave


TORCH_INCLUDE = Path("QuakeBSPTorches.i")
TORCH_AUDIO = Path("QuakeBSPStartFire.brr")
TORCH_AUDIO_INCLUDE = Path("QuakeBSPStartFire.i")
TORCH_WAVE = "ambience/fire1.wav"
TORCH_TICKS_PER_SECOND = 60
TORCH_HEARING_Q4 = 5344  # ATTN_STATIC = 3, nominal clip distance of 1000 Quake units.
TORCH_TYPES = (
    ("light_torch_small_walltorch", "progs/flame.mdl", 0, 31, 6),
    ("light_flame_large_yellow", "progs/flame2.mdl", 1, 10, 11),
)
CASTLE_FLAMES = (
    ("light_torch_small_walltorch", "progs/flame.mdl", 0, 8, 6),
    ("light_flame_small_yellow", "progs/flame2.mdl", 0, 16, 6),
)


@dataclass(frozen=True)
class TorchAudio:
    payload: bytes
    include: bytes
    report: dict


def torch_roster(archive, bsp, entities, models, *, families=TORCH_TYPES):
    """Preserve entity identifiers and positions, grouped by the two MDL families."""
    spatial = _parse_spatial_bsp(bsp)
    center = tuple((models[0][axis] + models[0][axis + 3]) * 0.5 for axis in range(3))
    eye_origin = (*center[:2], center[2] - 22)
    actors = []
    for classname, model_name, spawn_frame, expected_actors, expected_frames in families:
        model = parse_mdl(archive.read(model_name))
        if spawn_frame >= len(model.frame_groups):
            raise ValueError(f"{model_name} lacks its original spawn frame")
        group = model.frame_groups[spawn_frame]
        intervals = group.interval_ends
        if len(intervals) != expected_frames or not all(isfinite(end) for end in intervals):
            raise ValueError(f"{model_name} requires its original animated MDL group")
        ends = [round(end * TORCH_TICKS_PER_SECOND) for end in intervals]
        if ends != list(range(6, 6 * expected_frames + 1, 6)):
            raise ValueError(f"{model_name} animation intervals changed")
        frames = list(range(group.first_frame, group.first_frame + expected_frames))
        for number, entity in enumerate(entities, 1):
            if entity["classname"] != classname:
                continue
            if entity.get("angle") or int(entity.get("spawnflags", "0")):
                raise ValueError(f"unexpected torch facing or spawn flags for entity {number}")
            origin = tuple(map(float, entity["origin"].split()))
            if spatial.leaves[_locate_leaf(origin, spatial)].contents == -2:
                raise ValueError(f"torch {number} lies in a solid render leaf")
            actors.append(dict(entityNumber=number, model=model_name, frame=frames[0],
                               views=1, animationFrames=frames, animationEndTicks=ends,
                               origin=list(origin), yaw=0,
                               originQ3=[round((value - base) * 8)
                                         for value, base in zip(origin, eye_origin, strict=True)],
                               renderOriginQ2=list(_origin_q2(origin, center))))
        if sum(actor["model"] == model_name for actor in actors) != expected_actors:
            raise ValueError(f"{model_name} actor roster changed")
    return actors


def torch_frame(actor, video_tick):
    ends = actor["animationEndTicks"]
    return actor["animationFrames"][bisect_right(ends, video_tick % ends[-1])]


def torch_assembly(actors):
    """Emit generated per-family clock lookup tables for the native stager."""
    counts = Counter(actor["model"] for actor in actors)
    families = [(name, count) for _, name, _, count, _ in TORCH_TYPES]
    if counts != dict(families) or [actor["model"] for actor in actors] != [
            name for name, count in families for _ in range(count)]:
        raise ValueError("START torch slots must be grouped by their authored model")
    constants, tables = [], []
    cursor = 0
    for stem, (_, count) in zip(("Small", "Large"), families, strict=True):
        group = actors[cursor:cursor + count]
        first = group[0]
        fields = ("frame", "animationFrames", "animationEndTicks", "views")
        if any(any(actor[key] != first[key] for key in fields) for actor in group):
            raise ValueError("START torch family has inconsistent frames or timing")
        ends = first["animationEndTicks"]
        if not 0 < ends[-1] < 128:
            raise ValueError("START torch cycle must fit the packed native clock")
        constants.extend((f"QC_START_TORCH_{stem.upper()}_COUNT = {count}",
                          f"QC_START_TORCH_{stem.upper()}_TICKS = {ends[-1]}"))
        tables.append(f"StartTorch{stem}Offsets:")
        for begin in range(0, ends[-1], 12):
            values = [str(torch_frame(first, tick) - first["frame"])
                      for tick in range(begin, min(begin + 12, ends[-1]))]
            tables.append("        .byte " + ", ".join(values))
        tables.append("        .byte 0 ; Pad final 16-bit lookup.")
        cursor += count
    return ("\n".join([*constants, ".macro START_TORCH_PHASE_TABLES", *tables, ".endmacro", ""])
            .encode("ascii"))


def torch_audio(archive, actors, zombies=()):
    """Encode the shared fire loop and index its original emitters by Y band."""
    source = archive.read("sound/" + TORCH_WAVE)
    wave = parse_quake_wave(source, TORCH_WAVE)
    if wave.loop_start != 0 or not actors:
        raise ValueError("START fire1.wav requires its stock cue and torch positions")
    rate = 4000
    samples = resample_wave_pcm(wave, output_rate_hz=rate, bandlimit=True)
    loop = bytearray(encode_brr(samples, initial_silence=False, first_filter_zero=True))
    loop[-9] |= 3
    payload = bytes(loop)
    pitch = round(len(samples) * wave.sample_rate_hz * 4096 / (len(wave.samples) * 32000))
    emitters, bands = [], [[] for _ in range(16)]
    radius = TORCH_HEARING_Q4 - 1
    def origin_q4(actor):
        x, y, z = actor["originQ3"]
        position = (2 * x, 2 * y, 2 * z - 22 * 16)
        if any(not -32768 <= coordinate < 32768 for coordinate in position):
            raise ValueError("START sound emitter escapes its native coordinates")
        return position

    for index, actor in enumerate(actors):
        position = origin_q4(actor)
        if index * 6 > 255:
            raise ValueError("START fire emitter escapes its native coordinates or byte table")
        emitters.append(dict(entityNumber=actor["entityNumber"], origin=actor["origin"], positionQ4=position))
        for band in range((position[1] - radius) // 4096, (position[1] + radius) // 4096 + 1):
            bands[band & 15].append(index * 6)
    rows = [f"START_TORCH_BRR_BYTES = {len(payload)}", "START_TORCH_LOOP_BYTE = 0",
            f"START_TORCH_PITCH = {pitch}", f"START_TORCH_HEARING_Q4 = {TORCH_HEARING_Q4}",
            ".macro START_TORCH_SOUND_TABLES", "StartTorchSoundPositions:"]
    rows.extend("        .word " + ", ".join(f"${n & 65535:04x}" for n in actor["positionQ4"])
                for actor in emitters)
    rows.append("StartZombieSoundPositions:")
    rows.extend("        .word " + ", ".join(f"${n & 65535:04x}" for n in origin_q4(actor)) for actor in zombies)
    rows.append("StartTorchSoundBandOffsets:")
    rows.extend(f"        .word {sum(map(len, bands[:band]))}" for band in range(17))
    rows.append("StartTorchSoundCandidates:")
    rows.extend("        .byte " + ", ".join(map(str, band)) for band in bands if band)
    rows.extend(("        .byte 0 ; Pad final 16-bit lookup.", ".endmacro", ""))
    return TorchAudio(payload, "\n".join(rows).encode("ascii"), {
        "wave": TORCH_WAVE, "inputSha256": sha256(source).hexdigest(), "inputRate": wave.sample_rate_hz,
        "inputSamples": len(wave.samples), "inputLoopSample": wave.loop_start, "pitch": pitch,
        "outputSamples": len(samples), "outputLoopSample": 0,
        "brrBytes": len(payload), "loopByte": 0, "brrSha256": sha256(payload).hexdigest(),
        "emitters": emitters, "gain": 128, "attenuation": 192,
    })
