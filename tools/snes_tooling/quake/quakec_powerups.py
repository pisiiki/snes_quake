"""Derive E1M1 timed artifact pickup behavior from the shareware program."""

from array import array
from dataclasses import replace
from hashlib import sha256
from itertools import zip_longest
import sys

from snes_tooling.quake.quake_e1m2_audio import AMBIENT_TRACKS, CASTLE_TRACKS
from snes_tooling.quake.quake_e1m2_secret import PANEL_TRACKS
from snes_tooling.quake.quake_e1m2_trap import SPIKE_CUE, SPIKE_TRACK
from snes_tooling.quake.quake_snes_realtime_sound import resample_wave_pcm
from snes_tooling.quake.quake_snes_soundtrack import parse_quake_wave
from snes_tooling.quake.quake_start_ambient import key_actor
from snes_tooling.quake.quakec_fiend import FIEND_SOUNDS, FIEND_TRACK_FIRST
from snes_tooling.quake.quakec_scrag import SCRAG_SOUNDS, SCRAG_TRACK_FIRST
from snes_tooling.quake.quakec_patrol import OGRE_PATROL_CUES
from snes_tooling.quake.quakec_gibs import CASTLE_GIB_TRACK, DEATH_SOUND
from snes_tooling.quake.quakec_knight import KNIGHT_IDLE_TRACK, KNIGHT_SOUNDS
from snes_tooling.quake.quakec_grunt import GruntReference
from snes_tooling.quake.quakec_reference import asi
from snes_tooling.quake.quakec_shell_pickups import floor_drop, pickup_eye_bounds


def stock_powerups(archive, bsp, entities, models, program, first_row, *, drop=None):
    castle = drop is not None
    drop = drop or floor_drop(bsp, models[0][10], supporting_roots=(models[3][10], models[4][10]))
    vm = GruntReference(program, models, archive, drop)
    vm.add(0, {"classname": "worldspawn"})
    fields = {"item_artifact_super_damage": ("quad", "super_damage_finished"),
              "item_artifact_envirosuit": ("suit", "radsuit_finished")}
    powerups = []
    for entity_number, entity in enumerate(entities, 1):
        if entity["classname"] not in fields:
            continue
        if int(entity.get("spawnflags", 0)) or any(entity.get(k) for k in ("target", "killtarget")):
            raise ValueError("unexpected stock E1M1 artifact spawn flags or targets")
        vm.t = 0
        vm.add(2, {**entity, "origin": tuple(map(float, entity["origin"].split()))})
        vm.event(2, entity["classname"])
        vm.t = vm.get(2, "nextthink")
        vm.set(2, "nextthink", 0)
        vm.event(2, "think")
        model, origin = vm.get(2, "model"), vm.get(2, "origin")
        props = key_actor(dict(entityNumber=entity_number, model=model, origin=origin), models)
        lower, upper = pickup_eye_bounds(origin, vm.get(2, "mins"), vm.get(2, "maxs"))
        vm.add(1, {"classname": "player", "max_health": 100, "health": 100})
        vm.t = 9
        vm.event(2, "touch", 1)
        kind, deadline = fields[entity["classname"]]
        powerups.append(dict(**props, kind=kind, bit=int(vm.get(1, "items")), sound=vm.events[-1][3],
                             duration=int(vm.get(1, deadline) - vm.t),
                             spriteRow=first_row + len(powerups), triggerEyeMinQ4=lower, triggerEyeMaxQ4=upper))
    if [(p["model"], p["bit"], p["duration"], p["sound"]) for p in powerups] != [
            ("progs/quaddama.mdl", 1 << 22, 30, "items/damage.wav"),
            ("progs/suit.mdl", 1 << 21, 30, "items/suit.wav")][:1 if castle else 2]:
        raise ValueError("unexpected stock E1M1 artifact inventory")
    return powerups


def powerup_constants(powerups, program):
    constants = {"QC_POWERUP_COUNT": len(powerups),
                 "QC_FIELD_RADSUIT_FINISHED": 2 * program.fields["radsuit_finished"][1],
                 "QC_FIELD_SUPER_SOUND": 2 * program.fields["super_sound"][1],
                 "QC_FIELD_SUPER_DAMAGE_FINISHED": 2 * program.fields["super_damage_finished"][1]}
    for index, p in enumerate(powerups):
        key = f"QC_POWERUP_{index}_"
        constants.update({key + "SPRITEROW": p["spriteRow"], key + "ITEM_HIGH": p["bit"] >> 16,
                          key + "SECONDS": p["duration"]})
        for axis, lo, hi, pos in zip("XYZ", p["triggerEyeMinQ4"], p["triggerEyeMaxQ4"], p["renderOriginQ2"], strict=True):
            constants.update({key + axis + "_MIN": lo, key + axis + "_MAX": hi, key + axis: pos})
    return constants

def cover_quad_damage(trace, program, models, archive):
    """Retain the real T_Damage multiplier branch in the cartridge program."""
    vm = GruntReference(program, models, archive, None)
    vm.t, vm.combat = 7, True
    vm.add(0, {"classname": "worldspawn"})
    for active, expected in ((False, 95), (True, 80)):
        vm.add(1, {"classname": "player", "health": 100, "super_damage_finished": 37 if active else 0})
        vm.add(2, {"classname": "monster_army", "health": 100, "takedamage": 1})
        vm.g[4], vm.g[7], vm.g[10], vm.g[13] = 2, 1, 1, asi(5)
        vm.event(1, "T_Damage")
        if vm.get(2, "health") != expected:
            raise ValueError("stock Quad damage multiplier changed")
    for tick, plays in ((7, True), (8, False), (8.015625, True), (37, False)):
        vm.t = tick
        first = len(vm.events)
        vm.event(1, "SuperDamageSound")
        if vm.events[first:] != ([("sound", 1, 4, "items/damage3.wav", 1, 1)] if plays else []):
            raise ValueError("stock Quad attack sound cadence changed")
    trace.pcs.update(vm.pcs)
    trace.stats.update(vm.stats)


# Match the playable DSP master change from $7f to $30 on both channels.
# Even with 1.25x Hermite overshoot on both buses, their sum fits signed
# 16-bit output. Keep the full MSU volume register for positional fades.
PLAYABLE_PCM_GAIN = 48 / 127

ARTIFACT_TRACKS = {
    **PANEL_TRACKS,
    **CASTLE_TRACKS,
    SPIKE_TRACK: SPIKE_CUE,
    1: "items/damage.wav", 2: "items/damage2.wav", 3: "items/health1.wav",
    4: "items/suit.wav", 5: "items/suit2.wav",
    6: "buttons/airbut1.wav", 7: "doors/doormv1.wav", 8: "doors/drclos4.wav",
    9: "misc/trigger1.wav",
    10: "weapons/guncock.wav",
    11: "player/inh2o.wav", 12: "player/slimbrn2.wav", 13: "misc/outwater.wav",
    14: "items/r_item1.wav", 15: "weapons/r_exp3.wav", 21: "ambience/hum1.wav",
    **{15 + i: f"misc/r_tele{i}.wav" for i in range(1, 6)},
    22: "weapons/shotgn2.wav",
    23: "weapons/rocket1i.wav",
    24: "items/armor1.wav",
    25: "player/inlava.wav",
    **dict(enumerate(FIEND_SOUNDS, FIEND_TRACK_FIRST)),
    **dict(enumerate(SCRAG_SOUNDS, SCRAG_TRACK_FIRST)),
    **OGRE_PATROL_CUES,
    CASTLE_GIB_TRACK: DEATH_SOUND,
    KNIGHT_IDLE_TRACK: KNIGHT_SOUNDS[-1],
    61: "plats/medplat1.wav", 62: "plats/medplat2.wav",
    40: "doors/medtry.wav", 41: "doors/meduse.wav",
    42: "doors/stndr1.wav", 43: "doors/stndr2.wav", 44: "doors/doormv1.wav",
    48: "misc/medkey.wav",
}


def write_artifact_tracks(archive, rom):
    """Build MSU-1 one-shot effects alongside the ROM from the user's original PAK."""
    records = []
    for track, name in ARTIFACT_TRACKS.items():
        source = archive.read("sound/" + name)
        wave = parse_quake_wave(source, name)
        if wave.loop_start is not None and track not in (7, 21, 42, 44, 61, 63, 88, *AMBIENT_TRACKS):
            raise ValueError(f"unexpected looped artifact sound {name}")
        if track == 21 or track in AMBIENT_TRACKS or track == 88:
            if wave.loop_start != 0:
                raise ValueError(f"{name} must loop from the first sample")
            # MSU PCM has no 16-sample BRR block boundary. Keep the original loop period.
            wave = replace(wave, loop_start=None)
        mono = resample_wave_pcm(wave, output_rate_hz=44100)
        extras = {}
        if track == 63:
            # Cover the full 80-unit second leg. Either stop callback cuts the motor.
            loop = round(wave.loop_start * 44100 / wave.sample_rate_hz)
            repeat = mono[loop:]
            if not repeat:
                raise ValueError("empty castle secret door loop")
            while len(mono) < 103 * 44100 / 64:
                mono += repeat
        # medplat1 already covers the entire 91-tick lift trip.
        if track == 61 and len(mono) * 64 < 91 * 44100:
            raise ValueError("castle lift motor sample ends before the landing")
        if track == 42:
            # Carry the motor through the 200-tick bridge trip. Shorter
            # trips replace it with their own stop cue on arrival.
            if wave.loop_start != 0:
                raise ValueError("unexpected castle door motor loop")
            mono *= 3
        if track == 88:
            mono *= 3  # Covers the 289-tick train trip.
        if track == 44:
            loop = round(wave.loop_start * 44100 / wave.sample_rate_hz)
            repeat = mono[loop:]
            if not repeat:
                raise ValueError("empty castle door motor loop")
            while len(mono) * 64 < 308 * 44100:
                mono += repeat
        if track in (7, 8):
            # The relay and door have different emitters but share one MSU channel.
            # Keep the trigger tail under the door stop at the stock 11th Q6 tick.
            relay_name = "misc/trigger1.wav"
            relay_source = archive.read("sound/" + relay_name)
            relay = resample_wave_pcm(parse_quake_wave(relay_source, relay_name), output_rate_hz=44100)
            start = 0 if track == 7 else round(11 * 44100 / 64)
            relay = relay[start:]
            if wave.loop_start is not None:
                loop = round(wave.loop_start * 44100 / wave.sample_rate_hz)
                while len(mono) < len(relay):
                    mono += mono[loop:]
            # The stock additive peak exceeds full scale. Keep both cues at
            # the same gain across the transition, with room for that peak.
            mix_gain = 5 / 8
            mono = tuple(round((motor + trigger) * mix_gain)
                         for motor, trigger in zip_longest(mono, relay, fillvalue=0))
            extras = dict(relaySound=relay_name, relaySourceSha256=sha256(relay_source).hexdigest(),
                          relayStartSample=start, mixGain=mix_gain)
        # Scale the final mix once, including any overlapping relay tail.
        scaled = (round(value * PLAYABLE_PCM_GAIN) for value in mono)
        stereo = array("h", (sample for value in scaled for sample in (value, value)))
        if sys.byteorder != "little":
            stereo.byteswap()
        data = b"MSU1" + bytes(4) + stereo.tobytes()
        target = rom.with_name(f"{rom.stem}-{track}.pcm")
        target.write_bytes(data)
        records.append(dict(track=track, file=target.name, sound=name, bytes=len(data), pcmGain=PLAYABLE_PCM_GAIN,
                            sha256=sha256(data).hexdigest(), sourceSha256=sha256(source).hexdigest(), **extras))
    # A previous build in the same output directory may still have the
    # five separate ambush tracks. Only retire identical generated copies.
    for index in range(16, 21):
        duplicate = rom.with_name(f"{rom.stem}-{index + 50}.pcm")
        if duplicate.is_file() and not duplicate.is_symlink():
            original = rom.with_name(f"{rom.stem}-{index}.pcm")
            if duplicate.read_bytes() == original.read_bytes():
                duplicate.unlink()
    return records
