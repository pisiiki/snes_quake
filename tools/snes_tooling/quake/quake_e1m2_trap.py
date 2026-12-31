"""Compile the E1M2 t121 spikes, skill wall and t137 light switch."""
from snes_tooling.quake.quake_start_hub import _trigger_bounds


WALL_AXIS = (51, 2)
WALL_RETRACT = 64
SPIKE_TRACK = 60
SPIKE_CUE = "weapons/spike2.wav"


def add_castle_trap(machinery, entities, models):
    center = tuple((models[0][i] + models[0][i + 3]) * .5 for i in range(3))

    def trigger(number, **expected):
        entity = entities[number - 1]
        if any(entity.get(k) != v for k, v in expected.items()):
            raise ValueError(f"E1M2 trigger #{number} changed")
        bounds = _trigger_bounds(entity, models, center)
        return dict(entity=number, eyeMinQ4=bounds["triggerEyeMinQ4"], eyeMaxQ4=bounds["triggerEyeMaxQ4"])

    plate = trigger(419, classname="trigger_multiple", model="*41", target="t121", wait=".8")
    switch = trigger(495, classname="trigger_once", model="*52", target="t137", spawnflags="768")
    lamps = [i for i, entity in enumerate(entities, 1)
             if entity.get("targetname") == "t137" and entity["classname"] == "light"
             and entity.get("style") == "32" and entity.get("spawnflags") == "1"]
    if lamps != [494, 498]:
        raise ValueError("unexpected E1M2 switchable lamps")

    shooters = []
    for number, entity in enumerate(entities, 1):
        if entity.get("targetname") != "t121":
            continue
        flags = int(entity["spawnflags"])
        if entity["classname"] != "trap_spikeshooter" or flags not in (1024, 769):
            raise ValueError(f"unexpected E1M2 spike shooter #{number}")
        angle = int(entity["angle"])
        velocity = {90: [0, 800, 0], 180: [-800, 0, 0], 270: [0, -800, 0]}[angle]
        point = tuple(map(float, entity["origin"].split()))
        origin = [round((point[i] - center[i] + (22 if i == 2 else 0)) * 8) for i in range(3)]
        shooters.append(dict(entity=number, originQ3=origin, deltaQ5=velocity, yaw=angle * 256 // 360,
                             superSpike=bool(flags & 1), excludeSkills=flags & 0x700))
    if [(s["entity"], s["superSpike"]) for s in shooters] != [
            (420, False), (421, False), (492, True), (503, True), (504, True)]:
        raise ValueError("unexpected E1M2 t121 target order")

    model, axis = WALL_AXIS
    wall = entities[490]
    if (wall["classname"], wall["model"], wall["spawnflags"]) != ("func_wall", f"*{model}", "768"):
        raise ValueError("unexpected E1M2 skill wall")
    # The inactive pose is wholly in solid BSP leaves (point and expanded
    # player hulls). Select the pose once at signon, outside all mover groups.
    movers = machinery["movers"]
    for mover in movers:
        if "extraOffset" in mover:
            mover["extraOffset"] += 1
    machinery["spikeTrap"] = dict(plate=plate, switch=switch, lamps=lamps, shooters=shooters,
                                  cue=SPIKE_CUE, waitSteps=16, wallSlot=len(movers))
    movers.append(dict(inlineModel=model, renderEntity=491, axis=axis, positionsQ4=[0, WALL_RETRACT * 16],
                       positionsQ3=[0, WALL_RETRACT * 8], trajectoryQ4=[0], visualSteps=[0],
                       ticksQ6=0, delayQ6=0, damage=0, sweep=dict(eyeMinQ4=[0]*3, eyeMaxQ4=[0]*3, floorQ4=0)))
