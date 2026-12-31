"""Compile the E1M2 shootable panel's permanent two-leg path from progs.dat."""

from snes_tooling.quake.quake_e1m1_exit_assets import _eye_bounds
from snes_tooling.quake.quakec_reference import ReferenceVM


PANEL_AXIS = (48, 1)
PANEL_EXTRA = (48, 0)
PANEL_TRACKS = {63: "doors/basesec1.wav", 64: "doors/basesec2.wav"}


def add_castle_panel(machinery, entities, models, program):
    model, primary = PANEL_AXIS
    entity = entities[460]
    if (entity["classname"], entity["model"], entity.get("spawnflags")) != ("func_door_secret", f"*{model}", "1"):
        raise ValueError("unexpected E1M2 secret panel")
    vm = ReferenceVM(program, models)
    vm.pusher_slots = (2,)
    vm.add(0, {"classname": "worldspawn"})
    vm.add(1, {"classname": "player", "health": 100})
    vm.add(2, entity)
    vm.event(2, "func_door_secret")
    if vm.get(2, "takedamage") != 1 or vm.get(2, "th_pain") != vm.get(2, "use"):
        raise ValueError("the E1M2 panel must activate on the first hit")
    vm.events.clear()
    vm.event(2, "th_pain", 1)
    path, sounds = [], []
    while len(path) < 256:
        sounds.extend((len(path), event[3]) for event in vm.events if event[0] == "sound")
        vm.events.clear()
        path.append(tuple(round(value * 16) for value in vm.get(2, "origin")))
        if vm.get(2, "nextthink") < 0:
            break
        vm.step(1 / 64)
    else:
        raise ValueError("secret panel did not reach its permanent stop")
    if [sound for _, sound in sounds] != [PANEL_TRACKS[k] for k in (64, 63, 64, 63, 64)]:
        raise ValueError("unexpected secret panel callback order")
    first, resume, end = [tick for tick, _ in sounds[2:]]
    if (resume - first != 64 or path[first] != (-256, 0, 0) or path[-1] != (-256, -1280, 0)
            or vm.get(2, "takedamage") or end != len(path) - 1):
        raise ValueError("unexpected secret panel travel")
    # Keep the four-unit render grid for both legs, sharing the corner pose.
    poses = [(x, 0) for x in range(0, -256, -64)] + [(-256, y) for y in range(0, -1281, -64)]
    steps = [min(range(len(poses)), key=lambda i: (poses[i][0]-x)**2 + (poses[i][1]-y)**2)
             for x, y, _ in path]
    center = tuple((models[0][i] + models[0][i + 3]) * .5 for i in range(3))
    mins, maxs = (vm.get(2, field) for field in ("mins", "maxs"))
    sweep = _eye_bounds(mins, maxs, center, touch=True)
    sweep["floorQ4"] = round((maxs[2] + 46 - center[2]) * 16)

    def lane(axis):
        values = [point[axis] for point in path]
        sweep["eyeMinQ4"][axis] += min(values)
        sweep["eyeMaxQ4"][axis] += max(values)
        return dict(inlineModel=model, axis=axis, trajectoryQ4=values,
                    positionsQ4=[point[axis] for point in poses], positionsQ3=[point[axis] // 2 for point in poses])

    movers = machinery["movers"]
    extra = len(movers) + 1
    for mover in movers:
        if "extraOffset" in mover:
            mover["extraOffset"] += 1
            extra += len(mover["extraAxes"])
    machinery["secretPanel"] = dict(slot=len(movers), firstStopQ6=first, resumeQ6=resume, cues=sounds)
    movers.append(dict(**lane(primary), extraAxes=[lane(PANEL_EXTRA[1])], extraOffset=extra, renderEntity=461,
                       sweep=sweep, visualSteps=steps, ticksQ6=end, delayQ6=0, speed=vm.get(2, "speed"),
                       damage=int(vm.get(2, "dmg")), wait=-1))
