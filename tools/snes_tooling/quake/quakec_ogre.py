"""Castle extensions to the shareware monster callback slice."""

from snes_tooling.quake.quakec_reference import asi


OGRE_SOUNDS = ("ogre/ogsawatk.wav", "ogre/ogpain1.wav", "ogre/ogdth.wav")


def castle_audio(samples, starts, encode):
    """Use the absent idle Knight and four motor slots for complete Ogre cues.

    The explosion spans two motor slots. Its V4 key-on can overlap V7 pain,
    V5 death and V6 equipment cues under the shared SPC directory.
    """
    saw, pain, death = OGRE_SOUNDS
    names = (pain, None, saw, "weapons/r_exp3.wav", "weapons/grenade.wav", None, death)
    if len(samples) != starts[-2]:
        raise ValueError("castle Quad sample must end at the gib slot")
    samples.extend(bytes(starts[-1] - len(samples)))
    cues = {}
    for name, start, end in zip(names, starts[:-1], starts[1:], strict=True):
        if name is None:  # Existing armor and Quad waveforms remain at shared offsets.
            continue
        cue = cues[name] = dict(name=name)
        payload = encode(name, cue, rate=2000)
        if len(payload) > end - start:
            raise ValueError(f"{name} exceeds its castle audio slot")
        samples[start:start + len(payload)] = payload
    return cues


def cover_castle_combat(program, trace):
    """Include every animation branch, including ones hidden by random pain rolls."""
    helpers = {"OgreCheckAttack", "chainsaw", "FacingIdeal", "ai_run_melee",
               "ai_run_missile", "anglemod", "ai_forward", "T_RadiusDamage"}
    trace.stats["findradius"] += 1
    for index, name in enumerate(program.names):
        if name.startswith("ogre_") or name in helpers:
            start = program.functions[index][0]
            stop = min(row[0] for row in program.functions if row[0] > start)
            trace.stats[name] += 1
            trace.pcs.update(range(start, stop))
    # Ogre sight sound, CheckAnyAttack, ranged/melee dispatch, Killed's
    # health clamp, and early returns from target, pain and visibility tests.
    trace.pcs.update((*range(813, 820), 1158, 1159, 1288, 1289, 1293, 1294,
                      1387, 1388, 493, 516, 1006, 1058, 1059, 1060, 14762))
    # The stock saw damage precedes the optional spray.
    if (program.statements[12429] != (51, program.globals["OgreFireGrenade"], 0, 0)
            or program.statements[12052] != (50, 7663, 23, 0)
            or program.statements[12036] != (23, 1, 1869, 7682)):
        raise ValueError("stock Ogre attack paths moved")
    # The caller computes the contact origin, sideways velocity, and its own
    # random multiplier before entering the native SpawnMeatSpray helper.
    if (any(program.statements[pc] != (53, program.globals["SpawnMeatSpray"], 0, 0)
            for pc in (12066, 12074)) or program.string(program.initial[2713]) != "progs/zom_gib.mdl"
            or tuple(program.initial[i] for i in (1844, 2212, 2707, 2708, 2709))
            != tuple(map(asi, (250, 50, 3000, 1000, 2000)))):
        raise ValueError("stock SpawnMeatSpray changed")
    operands = {(12036, 1): 100 * 8, (12059, 1): 16 * 8, (12069, 1): 16 * 8}
    for pc, limit in ((14380, -40), (14889, -35), (12656, -80)):
        op, _, bound, _ = program.statements[pc]
        if op != 22 or program.initial[bound] != asi(limit):
            raise ValueError(f"stock overkill threshold changed at {pc}")
    return operands
