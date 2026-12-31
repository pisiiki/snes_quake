"""Compile the authored E1M2 route, underwater passage and Quad chamber."""

from dataclasses import replace
from math import ceil
from pathlib import Path

from snes_tooling.quake.quake_e1m1_exit_assets import _eye_bounds
from snes_tooling.quake.quake_mover_lanes import collision_lanes
from snes_tooling.quake.quake_start_hub import _trigger_bounds
from snes_tooling.quake.quakec_grunt import GruntReference
from snes_tooling.quake.quakec_shell_pickups import pickup_eye_bounds


E1M2_MOVER_MODELS = (2, 3, 11, 10, 49, 50, 39, 40, 16, 23, 24, 25, 26, 27, 13, 14, 15, 19, 17, 18,
                     33, 34, 58, 59, 9, 42, 5, 6, 31, 32, 37, 44)
E1M2_MOVER_AXES = (2, 2, 1, 1, 0, 0, 0, 0, 2, 0, 0, 0, 0, 2, 2, 2, 0, 0, 2, 2, 1, 1, 0, 2, 2, 2, 2, 2, 1, 1, 2, 2)
E1M2_TRAINS = (17, 18)
E1M2_EXTRA_AXES = tuple((model, axis) for model in E1M2_TRAINS for axis in (0, 1))
E1M2_SHOT_BUTTON = 56
E1M2_EXCLUDED_MODELS = (61,)
E1M2_MACHINERY_INCLUDE = Path("QuakeBSPE1M2Machinery.i")
POSE_COUNT = 4


def _stock_trip(program, archive, models, world, drop, entity, axis):
    """Run one pusher without advancing its team or firing another target."""
    vm = GruntReference(program, models, archive, drop)
    vm.add(0, world)
    vm.add(1, {"classname": "player", "health": 100})
    vm.add(2, entity)
    vm.event(2, entity["classname"])
    vm.pusher_slots = (2,)
    vm.set(2, "nextthink", 0)
    vm.set(2, "owner", 2)
    vm.set(2, "enemy", 2)
    vm.event(2, "button_fire" if entity["classname"] == "func_button" else "door_go_up", 1)
    path = [round(vm.get(2, "origin")[axis] * 16)]
    while vm.get(2, "state") == 2 and len(path) <= 1024:
        vm.step(1 / 64)
        path.append(round(vm.get(2, "origin")[axis] * 16))
    if vm.get(2, "state") != 0:
        raise ValueError(f"E1M2 {entity['model']} failed to finish its stock trip")
    return path


def _visual_path(path):
    """Sample the renderer's four-unit grid and preserve both exact stops."""
    start, end = path[0], path[-1]
    sign = 1 if end > start else -1
    stops = [*range(start, end, sign * 64), end]
    samples = [min(stops, key=lambda x: abs(x - q)) for q in path]
    used = list(dict.fromkeys(samples))
    return used, [used.index(q) for q in samples]


def _castle_lift(program, archive, models, entities, drop, origin, number, entity):
    """Sample both legs and the center trigger created by the original func_plat."""
    vm = GruntReference(program, models, archive, drop)
    vm.add(0, entities[0])
    vm.add(1, {"classname": "player", "health": 100})
    vm.add(2, entity)
    vm.drop_slot = 3
    vm.event(2, "func_plat")
    if vm.get(3, "enemy") != 2 or vm.get(2, "state") != 1 or vm.get(2, "speed") != 150:
        raise ValueError("the E1M2 lift must start down with its stock center trigger")
    trigger = _eye_bounds(vm.get(3, "absmin"), vm.get(3, "absmax"), origin, touch=True)
    vm.pusher_slots = (2,)

    def travel(state):
        path = [round(vm.get(2, "origin")[2] * 16)]
        while vm.get(2, "state") == state and len(path) < 256:
            vm.step(1 / 64)
            path.append(round(vm.get(2, "origin")[2] * 16))
        return path

    vm.event(3, "touch", 1)
    up = travel(2)
    wait = round((vm.get(2, "nextthink") - vm.get(2, "ltime")) * 64)
    vm.event(3, "touch", 1)
    occupied = round((vm.get(2, "nextthink") - vm.get(2, "ltime")) * 64)
    for _ in range(occupied):
        vm.step(1 / 64)
    down = travel(3)
    if (vm.get(2, "state") != 1 or (up[0], up[-1], len(up), wait, occupied) != (-3392, 0, 92, 192, 64)
            or down != [up[0] - z for z in up]):
        raise ValueError("unexpected E1M2 lift cycle")
    mins, maxs = (vm.get(2, key) for key in ("mins", "maxs"))
    sweep = _eye_bounds(mins, maxs, origin, touch=True)
    sweep["eyeMinQ4"][2] += up[0]
    sweep["floorQ4"] = round((maxs[2] + 46 - origin[2]) * 16)
    stops, visual = _visual_path(up)
    return dict(inlineModel=44, renderEntity=number, axis=2, sweep=sweep,
                positionsQ4=stops, positionsQ3=[z // 2 for z in stops], visualSteps=visual,
                ticksQ6=len(up) - 1, delayQ6=0, trajectoryQ4=up, descentQ4=down, centerTouch=trigger,
                platformWaitQ6=wait, occupiedWaitQ6=occupied, speed=vm.get(2, "speed"), damage=1,
                moveSound=vm.get(2, "noise"), stopSound=vm.get(2, "noise1"))


def _castle_train(program, archive, models, entities, drop, origin, model, number, entity):
    vm = GruntReference(program, models, archive, drop)
    vm.add(0, entities[0])
    vm.add(1, {"classname": "player", "health": 100})
    vm.add(2, entity)
    for i, corner in enumerate(entities, 3):
        if corner["classname"] == "path_corner":
            vm.add(i, {**corner, "origin": tuple(map(float, corner["origin"].split()))})
    vm.event(2, "func_train")
    vm.set(2, "nextthink", 0)
    vm.event(2, "think")
    route = [entity["target"], vm.get(2, "target")]
    vm.event(2, "use")
    route.append(vm.get(2, "target"))
    vm.pusher_slots = (2,)
    path = []
    while len(path) < 1024:
        path.append(tuple(round(v * 16) for v in vm.get(2, "origin")))
        if vm.get(2, "nextthink") < vm.get(2, "ltime"):
            break
        vm.step(1 / 64)
    else:
        raise ValueError(f"unbounded E1M2 train trip on *{model}")
    # Quantize the long legs to the same four-unit render grid as doors.
    # Keep both exact corner poses and the one-unit X/Z drift at the stop.
    first = max(range(len(path)), key=lambda t: path[t][2])
    poses = []
    for a, b, axis in ((0, first, 2), (first, len(path) - 1, 1)):
        for value in range(path[a][axis], path[b][axis], 64):
            point = list(path[a])
            point[axis] = value
            poses.append(tuple(point))
    poses.append(path[-1])
    steps = [min(range(len(poses)), key=lambda i: sum((a-b)**2 for a, b in zip(poses[i], p)))
             for p in path]
    mins, maxs = (vm.get(2, field) for field in ("mins", "maxs"))
    sweep = _eye_bounds(mins, maxs, origin, touch=True)
    sweep["floorQ4"] = round((maxs[2] + 46 - origin[2]) * 16)
    lanes = []
    for axis in (2, 0, 1):
        values = [point[axis] for point in path]
        sweep["eyeMinQ4"][axis] += min(values)
        sweep["eyeMaxQ4"][axis] += max(values)
        lanes.append(dict(inlineModel=model, axis=axis, trajectoryQ4=values,
                          positionsQ4=[p[axis] for p in poses], positionsQ3=[p[axis] // 2 for p in poses]))
    return dict(**lanes[0], extraAxes=lanes[1:], renderEntity=number, route=route, sweep=sweep,
                visualSteps=steps, ticksQ6=len(path)-1, delayQ6=0, speed=vm.get(2, "speed"),
                damage=int(vm.get(2, "dmg")), wait=-1)


def build_e1m2_machinery(program, archive, models, entities, drop):
    authored = {e.get("model"): (i, e) for i, e in enumerate(entities, 1) if "model" in e}

    def brush(model, classname, **fields):
        number, entity = authored[f"*{model}"]
        if entity["classname"] != classname or any(entity.get(key) != value for key, value in fields.items()):
            raise ValueError(f"E1M2 route brush *{model} changed")
        return number, entity

    mover_classes = tuple("func_button" if model in (11, 16, 58) else "func_door"
                          for model in E1M2_MOVER_MODELS)
    expected_targets = {2: "t50", 3: "t50", 5: "t53", 6: "t53", 10: "t58", 15: "t73",
                        **dict.fromkeys(range(23, 28), "t73"),
                        13: "t73", 14: "t73", 33: "t110", 37: "t120", 49: "t122", 59: "t144", 9: "t61", 42: "t123"}
    origin = tuple((models[0][i] + models[0][i + 3]) * .5 for i in range(3))
    vm = GruntReference(program, models, archive, drop)
    vm.add(0, entities[0])
    vm.add(1, {"classname": "player", "health": 100})
    movers, slots = [], {}
    for slot, (model, classname, axis) in enumerate(zip(E1M2_MOVER_MODELS, mover_classes, E1M2_MOVER_AXES,
                                                        strict=True), 2):
        if model == 44:
            number, entity = brush(model, "func_plat")
            movers.append(_castle_lift(program, archive, models, entities, drop, origin, number, entity))
            continue
        if model in E1M2_TRAINS:
            number, entity = brush(model, "func_train", targetname="t65")
            movers.append(_castle_train(program, archive, models, entities, drop, origin, model, number, entity))
            continue
        fields = {"targetname": expected_targets[model]} if model in expected_targets else {}
        if model in (11, 16, 58):
            fields["target"] = {11: "t58", 16: "t65", 58: "t144"}[model]
        number, entity = brush(model, classname, **fields)
        slots[model] = slot
        vm.add(slot, entity)
        vm.event(slot, classname)
        start, end = (tuple(round(v * 16) for v in vm.get(slot, field)) for field in ("pos1", "pos2"))
        axes = [i for i, (a, b) in enumerate(zip(start, end, strict=True)) if a != b]
        if axes != [axis] or any(start[i] for i in range(3) if i != axis):
            raise ValueError(f"E1M2 route mover *{model} must translate on one axis")
        lo, hi = start[axis], end[axis]
        path = _stock_trip(program, archive, models, entities[0], drop, entity, axis)
        if (path[0], path[-1]) != (lo, hi):
            raise ValueError(f"E1M2 *{model} did not travel between its authored stops")
        positions, visual = _visual_path(path)
        mins, maxs = (vm.get(slot, field) for field in ("mins", "maxs"))
        sweep = _eye_bounds(mins, maxs, origin, touch=True)
        sweep["eyeMinQ4"][axis] += min(lo, hi)
        sweep["eyeMaxQ4"][axis] += max(lo, hi)
        sweep["floorQ4"] = round((maxs[2] + 46 - origin[2]) * 16)
        movers.append(dict(inlineModel=model, renderEntity=number, axis=axis, positionsQ4=positions,
                           positionsQ3=[q // 2 for q in positions], ticksQ6=len(path) - 1, delayQ6=0,
                           trajectoryQ4=path, visualSteps=visual, sweep=sweep,
                           damage=int(vm.get(slot, "dmg")), speed=vm.get(slot, "speed"), wait=vm.get(slot, "wait")))

    def trigger(model, target):
        number, entity = brush(model, "trigger_once", target=target)
        bounds = _trigger_bounds(entity, models, origin)
        return number, dict(eyeMinQ4=bounds["triggerEyeMinQ4"], eyeMaxQ4=bounds["triggerEyeMaxQ4"])

    def solid_touch(models):
        return contact([slots[model] for model in models])

    def contact(team):
        bounds = [(vm.get(slot, "absmin"), vm.get(slot, "absmax")) for slot in team]
        lo = [min(a[i] for a, _ in bounds) for i in range(3)]
        hi = [max(b[i] for _, b in bounds) for i in range(3)]
        return _eye_bounds(lo, hi, origin, touch=True)

    def linked_door(models, *, automatic=False):
        first, second = (slots[model] for model in models)
        vm.drop_slot = len(movers) + 2
        vm.set(first, "nextthink", 0)
        vm.event(first, "LinkDoors")
        if (vm.get(first, "enemy") != second or vm.get(second, "enemy") != first
                or vm.get(first, "trigger_field") != (vm.drop_slot if automatic else 0)):
            raise ValueError(f"E1M2 route door team changed: {models}")
        if automatic:
            if vm.get(vm.drop_slot, "owner") != first:
                raise ValueError("castle door field has the wrong owner")
            return contact((vm.drop_slot,))
        return solid_touch(models)

    def group(name, indices, source, *, wait=-1):
        trigger_entity, bounds = source
        return dict(id=name, triggerEntity=trigger_entity, trigger=bounds,
                    waitQ6=-1 if wait < 0 else round(wait * 64), movers=list(indices),
                    durationQ6=max(movers[i]["delayQ6"] + movers[i]["ticksQ6"] for i in indices))

    key_number, key_entity = 115, entities[114]
    if (key_entity.get("classname"), key_entity.get("target"), key_entity.get("spawnflags")) != (
            "item_key1", "t122", "2048"):
        raise ValueError("E1M2 silver key changed")
    key_slot = len(movers) + 3
    vm.add(key_slot, {**key_entity, "origin": tuple(map(float, key_entity["origin"].split()))})
    vm.event(key_slot, "item_key1")
    vm.t = vm.get(key_slot, "nextthink")
    vm.set(key_slot, "nextthink", 0)
    vm.event(key_slot, "think")
    key_origin, key_mins, key_maxs = (vm.get(key_slot, field) for field in ("origin", "mins", "maxs"))
    key_lo, key_hi = pickup_eye_bounds(tuple(a - b for a, b in zip(key_origin, origin, strict=True)), key_mins, key_maxs)
    if vm.get(key_slot, "items") != 131072 or vm.get(key_slot, "solid") != 1:
        raise ValueError("E1M2 key did not become the stock silver key pickup")
    key = dict(entityNumber=key_number, model=vm.get(key_slot, "model"), origin=key_origin,
               trigger=dict(eyeMinQ4=key_lo, eyeMaxQ4=key_hi))

    _, delayed = brush(20, "trigger_once", target="t73", targetname="t65")
    brush(61, "func_wall", spawnflags="1792")
    bridge_button, bridge = movers[2:4]
    floorplate = movers[8]
    if bridge["positionsQ4"][0] == 0 or bridge["positionsQ4"][-1] != 0:
        raise ValueError("E1M2 bridge must start at its stock translated pose")
    bridge["delayQ6"] = bridge_button["ticksQ6"]
    movers[23]["delayQ6"] = movers[22]["ticksQ6"]
    for mover in movers[9:18]:
        mover["delayQ6"] = floorplate["ticksQ6"] + round(float(delayed["delay"]) * 64)
    for i, mover in enumerate(movers[18:20]):
        mover["delayQ6"] = floorplate["ticksQ6"]
        mover["extraOffset"] = len(movers) + i * 2
    # The button stays in the static hull. Stock still schedules button_wait
    # through SUB_CalcMove even when pos1 and pos2 are identical.
    number, switch = brush(E1M2_SHOT_BUTTON, "func_button", health="1", wait="-1", target="t53")
    slot = key_slot + 1
    vm.add(slot, switch)
    vm.event(slot, "func_button")
    if vm.get(slot, "pos1") != vm.get(slot, "pos2"):
        raise ValueError("the E1M2 damage switch must be stationary")
    vm.set(slot, "health", 0)
    vm.event(slot, "button_killed", 1)
    callback = ceil((vm.get(slot, "nextthink") - vm.get(slot, "ltime")) * 64)
    if (vm.get(slot, "health"), vm.get(slot, "takedamage"), callback) != (1, 0, 7):
        raise ValueError("unexpected E1M2 switch callback")
    switch_box = _eye_bounds(vm.get(slot, "mins"), vm.get(slot, "maxs"), origin, touch=True)
    shot = group("t53", (26, 27), (number, switch_box))
    shot.update(shotModel=E1M2_SHOT_BUTTON, callbackQ6=callback, sound=vm.get(slot, "noise"),
                moveSound=vm.get(slots[5], "noise2"), stopSound=vm.get(slots[5], "noise1"),
                recipients=[i for i, e in enumerate(entities, 1) if e.get("targetname") == "t53"])
    groups = [
        group("t50", range(0, 2), trigger(4, "t50")),
        group("bridge", range(2, 4), (bridge_button["renderEntity"], solid_touch((11,)))),
        group("shortcut", range(4, 6), (key_number, key["trigger"])),
        group("silver", range(6, 8), (movers[6]["renderEntity"], linked_door((39, 40)))),
        group("t73", range(8, 20), (floorplate["renderEntity"], solid_touch((16,)))),
        group("exit", range(20, 22), trigger(35, "t110")),
        group("t144", range(22, 24), (movers[22]["renderEntity"], solid_touch((58,)))),
        group("t61", (24,), trigger(12, "t61")),
        group("t123", (25,), trigger(43, "t123")),
        shot,
        group("t120", (30,), trigger(38, "t120")),
    ]
    # The automatic pair has independent reversal and return clocks. It never
    # consumes a bit from the one-shot trigger mask.
    field = linked_door((31, 32), automatic=True)
    automatic = group("door-31", (28, 29), (movers[28]["renderEntity"], field), wait=movers[28]["wait"])
    automatic["cooldownQ6"] = 64
    for i, sign in ((28, 1), (29, -1)):
        m = movers[i]
        if (m["speed"], m["wait"], m["trajectoryQ4"][-1]) != (100, 3, sign * 896):
            raise ValueError("E1M2 automatic door stroke changed")
    shortcut = linked_door((49, 50))
    linked_door((33, 34))
    linked_door((15, 19))
    groups[4]["alertDelayQ6"] = movers[9]["delayQ6"]
    return dict(movers=movers, groups=groups, silverKey=key, excludedModels=list(E1M2_EXCLUDED_MODELS),
                automaticDoor=automatic, shortcutTouch=shortcut, independentMotion=True,
                lift=E1M2_MOVER_MODELS.index(44))


def add_e1m2_alerts(machinery, entities, models, actors):
    """Join touch volumes to live edicts in BSP order, independent of sprite packing."""
    origin = tuple((models[0][i] + models[0][i + 3]) * .5 for i in range(3))
    slots = {actor["entityNumber"]: actor["slot"] for actor in actors}
    groups = machinery["groups"]
    for group in groups:
        if "alertDelayQ6" in group or "shotModel" in group:
            group["excludeSkills"] = 0
            group["alertSlots"] = [slots[n] for n, entity in enumerate(entities, 1)
                                   if n in slots and entity.get("targetname") == group["id"]]
    by_trigger = {group["triggerEntity"]: group for group in groups}
    for number, entity in enumerate(entities, 1):
        if entity["classname"] != "trigger_once" or entity.get("targetname"):
            continue
        target = entity.get("target")
        if not target:
            continue
        recipients = [slots[n] for n, actor in enumerate(entities, 1)
                      if n in slots and actor.get("targetname") == target]
        if not recipients:
            continue
        if any(key in entity for key in ("delay", "angle", "killtarget")):
            raise ValueError(f"unsupported E1M2 monster trigger {number}")
        group = by_trigger.get(number)
        if group is None:
            box = _trigger_bounds(entity, models, origin)
            group = dict(id=target, triggerEntity=number, waitQ6=-1, durationQ6=0, movers=[],
                         trigger=dict(eyeMinQ4=box["triggerEyeMinQ4"], eyeMaxQ4=box["triggerEyeMaxQ4"]))
            groups.append(group)
        group.update(alertSlots=recipients, excludeSkills=int(entity.get("spawnflags", 0)) & 0x700)
    if len(groups) > 16:
        raise ValueError("E1M2 target groups exceed the one-shot mask")


def _posed(source, mover, pose):
    origin = [0.] * 3
    origin[mover["axis"]] = mover["positionsQ3"][pose] / 8
    for lane in mover.get("extraAxes", ()):
        origin[lane["axis"]] = lane["positionsQ3"][pose] / 8
    if "secondAxis" in mover:
        origin[mover["secondAxis"]] = mover["secondPositionsQ3"][pose] / 8
    return replace(source, origin=tuple(origin))


def e1m2_signon_brushes(brushes, machinery):
    """Use the stock initial mover transforms in the visual baseline."""
    by_model = {m["inlineModel"]: m for m in machinery["movers"]}
    return tuple(_posed(state, by_model[state.inline_model], 0) if state.inline_model in by_model else state
                 for state in brushes if state.inline_model not in machinery["excludedModels"])


def add_e1m2_pose_rows(rows, brushes, machinery):
    """Add shared pose rows whose individual variants remain independently selectable."""
    by_model = {state.inline_model: state for state in brushes}
    movers = machinery["movers"]
    if len(rows) != 1:
        raise ValueError("E1M2 route mover rows require one basic gameplay row")
    base = rows[0]
    for mover in movers:
        mover["poseRows"] = list(range(len(mover["positionsQ3"])))
    count = max(len(m["poseRows"]) for m in movers)
    return tuple(replace(base, index=pose, brushes=tuple(sorted((
        *base.brushes, *(_posed(by_model[m["inlineModel"]], m, min(pose, len(m["poseRows"]) - 1))
                         for m in movers),
    )))) for pose in range(count))


def e1m2_machinery_constants(machinery):
    movers, groups = machinery["movers"], machinery["groups"]
    gold_key = "goldKey" in machinery
    key_group = "gold" if gold_key else "silver"
    lines = [
        f"QC_E1M2_GROUP_COUNT = {len(groups)}", f"QC_EXIT_MOVER_COUNT = {len(movers)}",
        f"QC_EXIT_VARIANT_SLOTS = {(max(m['inlineModel'] for m in movers) + 2) & ~1}",
        f"QC_E1M2_SILVER_GROUP = {next(i for i, group in enumerate(groups) if group['id'] == key_group)}",
    ]
    if "platforms" in machinery:
        first, second = machinery["platforms"]
        if (first, second) != (len(movers) - 2, len(movers) - 1):
            raise ValueError("the E1M4 lifts must occupy the final two mover slots")
        lines.extend(("QC_E1M4_LIFTS = 1", f"QC_E1M4_PLATFORM_FIRST = {first}"))
    if gold_key:
        lines.append("QC_E1M3_GOLD_KEY = 1")
        lines.append(f"QC_E1M3_PLATFORM = {next(i for i, m in enumerate(movers) if 'useTriggers' in m)}")
        lines.append(f"QC_E1M3_SHOT_GROUP = {next(i for i, group in enumerate(groups) if group['id'] == 't12')}")
        from snes_tooling.quake.quake_e1m3_machinery import E1M3_STAIR_BUTTON
        lines.append(f"QC_E1M3_SHOT_TERMINAL = {65536 - E1M3_STAIR_BUTTON}")
    if machinery.get("independentMotion"):
        lines.append("QC_E1M2_MOTION = 1")
        if panel := machinery.get("secretPanel"):
            model = movers[panel["slot"]]["inlineModel"]
            lines.extend((f"QC_CASTLE_PANEL = {panel['slot']}", f"QC_CASTLE_PANEL_TERMINAL = {65536 - model}",
                          f"QC_PANEL_STOP = {panel['firstStopQ6']}", f"QC_PANEL_RESUME = {panel['resumeQ6']}"))
        if trap := machinery.get("spikeTrap"):
            from snes_tooling.quake.quake_e1m2_trap import SPIKE_TRACK, WALL_RETRACT
            lines.extend((f"QC_TRAP_WALL = {trap['wallSlot']}", f"QC_TRAP_OFF_Q4 = {WALL_RETRACT * 16}",
                          f"QC_TRAP_WAIT = {trap['waitSteps']}", f"QC_TRAP_TRACK = {SPIKE_TRACK}"))
        lines.append(f"QC_CASTLE_OFFSET_COUNT = {len(collision_lanes(movers))}")
        lift = movers[machinery["lift"]]
        lines.extend((f"QC_CASTLE_LIFT = {machinery['lift']}",
                      f"QC_LIFT_BOTTOM_Q4 = {lift['trajectoryQ4'][0]}",
                      f"QC_LIFT_STEP_Q5 = {int(lift['speed']) // 2}",
                      f"QC_LIFT_WAIT = {lift['platformWaitQ6']}",
                      f"QC_LIFT_OCCUPIED = {lift['occupiedWaitQ6']}"))
        auto = machinery["automaticDoor"]
        lines.extend((f"QC_CASTLE_AUTO_FIRST = {auto['movers'][0]}",
                      f"QC_CASTLE_AUTO_WAIT = {auto['waitQ6']}",
                      f"QC_CASTLE_AUTO_REPEAT = {auto['cooldownQ6']}"))
        for i, group in enumerate(groups):
            if "alertDelayQ6" in group:
                lines.extend((f"QC_CASTLE_PLATE_GROUP = {i}", f"QC_CASTLE_RELAY_TICKS = {group['alertDelayQ6']}"))
            if group.get("shotModel") == E1M2_SHOT_BUTTON:
                lines.extend((f"QC_CASTLE_SHOT_GROUP = {i}", f"QC_CASTLE_SHOT_TERMINAL = {65536 - E1M2_SHOT_BUTTON}",
                              f"QC_CASTLE_SHOT_TICKS = {group['callbackQ6']}"))
    elif len(movers) > 16:
        for slot in range(16):
            i = next(i for i, mover in enumerate(movers) if mover["poseSlot"] == slot)
            lines.append(f"QC_E1M3_PACKED_MOVER_{slot} = {i}")
    return ("\n".join(lines) + "\n").encode("ascii")


def e1m2_machinery_outputs(machinery):
    """Pack native S-CPU table rows in stock group order, with signed Q4 bounds."""
    movers, groups = machinery["movers"], machinery["groups"]
    lines = []

    def words(name, values):
        lines.append(name + ":")
        values = tuple(values)
        if any(type(value) is not int or not -32768 <= value <= 65535 for value in values):
            raise ValueError(f"E1M2 route table {name} exceeds a native word")
        for i in range(0, len(values), 8):
            lines.append("        .word " + ", ".join(f"${value & 0xffff:04X}" for value in values[i:i+8]))

    def bounds(trigger):
        return (value + 32768 for pair in zip(trigger["eyeMinQ4"], trigger["eyeMaxQ4"], strict=True)
                for value in pair)

    if trap := machinery.get("spikeTrap"):
        lines += ['        .pushseg', '        .segment "BSP_QUAKEC_MOVER_PATHS"']
        words("QCTrapBounds", (*bounds(trap["plate"]), *bounds(trap["switch"])))
        words("QCTrapSpikes", (value for shooter in trap["shooters"]
                               for value in (*shooter["originQ3"], *shooter["deltaQ5"],
                                             shooter["yaw"] | (512 if shooter["superSpike"] else 256))))
        lines.append("        .popseg")
    words("QCE1M2GroupBounds", (value for group in groups for value in bounds(group["trigger"])))
    words("QCE1M2GroupWait", (group["waitQ6"] for group in groups))
    words("QCE1M2GroupDuration", (group["durationQ6"] for group in groups))
    words("QCE1M2GroupFirst", (group["movers"][0] if group["movers"] else 0 for group in groups))
    words("QCE1M2GroupCount", (len(group["movers"]) for group in groups))
    if any("alertSlots" in group for group in groups):
        words("QCE1M2ExcludeSkills", (group.get("excludeSkills", 0) for group in groups))
        lines.append("QCE1M2Alerts:")
        for i, group in enumerate(groups):
            for slot in group.get("alertSlots", ()):
                lines.append(f"        .word ${1 << i:04X}, {slot} * QC_ENTITY_STRIDE")
        lines.append("QCE1M2AlertsEnd:")
    words("QCE1M2MoverDelay", (mover["delayQ6"] for mover in movers))
    words("QCE1M2MoverAxis", (mover["axis"] for mover in movers))
    if machinery.get("independentMotion"):
        words("QCE1M2KeyBounds", bounds(machinery["silverKey"]["trigger"]))
        words("QCCastleAutomatic", bounds(machinery["automaticDoor"]["trigger"]))
        words("QCCastleShortcut", bounds(machinery["shortcutTouch"]))
        words("QCCastleLiftCenter", bounds(movers[machinery["lift"]]["centerTouch"]))
        words("QCE1M2Duration", (m["ticksQ6"] for m in movers))
        words("QCE1M2Damage", (m["damage"] * 64 for m in movers))
        words("QCE1M2Floor", (m["sweep"]["floorQ4"] for m in movers))
        words("QCE1M2Sweep", (value for m in movers for value in bounds(m["sweep"])))
        # A given trajectory is reusable, including for mirrored travelling teams.
        index, paths, poses = {}, [], []
        lanes = collision_lanes(movers)
        words("QCE1M2ExtraOffset", (m.get("extraOffset", 0) * 2 for m in movers))
        owners = {m["inlineModel"]: i for i, m in enumerate(movers)}
        words("QCE1M2LaneOwner", (owners[m["inlineModel"]] * 2 for m in lanes))
        for mover in lanes:
            path = tuple(mover["trajectoryQ4"])
            if path not in index:
                index[path] = len(paths)
                paths.extend(path)
                if "visualSteps" in mover:
                    poses.extend(mover["visualSteps"])
            elif "visualSteps" in mover and poses[index[path]:index[path] + len(path)] != mover["visualSteps"]:
                raise ValueError("shared E1M2 trajectory has inconsistent visual samples")
        words("QCE1M2PathIndex", (index[tuple(m["trajectoryQ4"])] for m in lanes))
        lines += ['        .pushseg', '        .segment "BSP_QUAKEC_MOVER_PATHS"']
        portals = machinery.get("ambushes", [])
        if portals:
            for name in ("minQ3", "maxQ3", "originQ3", "fogQ3"):
                for axis, key in enumerate("XYZ"):
                    words("CastlePortal_" + name + key, (p[name][axis] for p in portals))
            words("CastlePortal_yaw", (p["yawQ6"] for p in portals))
            words("CastlePortal_actor", (p["slot"] * 512 for p in portals))
        words("QCE1M2Path", paths)
        lines.append("QCE1M2PathPoses:")
        for i in range(0, len(poses), 16):
            lines.append("        .byte " + ", ".join(map(str, poses[i:i+16])))
        lines.append("        .popseg")
        return {E1M2_MACHINERY_INCLUDE: ("\n".join(lines) + "\n").encode("ascii")}
    for i in range(POSE_COUNT - 1):
        words(f"QCE1M2MoverThreshold{i + 1}", (mover["poseThresholds"][i] for mover in movers))
    for fraction in (4, 3):
        words(f"QCE1M2MoverPositionsQ{fraction}",
              (value for mover in movers for value in mover[f"positionsQ{fraction}"]))
    key = machinery["goldKey"] if "goldKey" in machinery else machinery["silverKey"]
    words("QCE1M2KeyBounds", bounds(key["trigger"]))
    if len(movers) > 16 and "goldKey" not in machinery:
        words("QCE1M3VisualShift", (mover["poseSlot"] * 2 for mover in movers))
    if "goldKey" in machinery:
        offsets, index, secondary = [], [], []
        pooled = {}

        def trajectory(values):
            values = tuple(values)
            if values not in pooled:
                pooled[values] = len(offsets) * 2
                offsets.extend(values)
            return pooled[values]

        for mover in movers:
            ticks = mover["ticksQ6"]
            start, end = mover["positionsQ4"][::3]
            values = mover.get("trajectoryQ4") or [start + (end - start) * step // ticks for step in range(ticks + 1)]
            index.append(trajectory(values))
            secondary.append(trajectory(mover["secondTrajectoryQ4"]) if "secondTrajectoryQ4" in mover else -1)
        platform, = (m for m in movers if "useTriggers" in m)
        words("QCE1M3PlatformUseAbove", bounds(platform["useTriggers"][0]))
        words("QCE1M3PlatformUseBelow", bounds(platform["useTriggers"][1]))
        words("QCE1M3PlatformCenterTouch", bounds(platform["centerTouch"]))
        lines += ['        .pushseg', '        .segment "BSP_QUAKEC_MOVER_PATHS"']
        words("QCE1M3MoverDuration", (m["ticksQ6"] for m in movers))
        words("QCE1M3MoverReturnAt", (m["ticksQ6"] + m["returnWaitQ6"] if "returnWaitQ6" in m else 0
                                    for m in movers))
        words("QCE1M3MoverOffsetIndex", index)
        words("QCE1M3MoverSecondaryIndex", secondary)
        words("QCE1M3MoverOffsetQ4", offsets)
        words("QCE1M3VisualShift", (mover["poseSlot"] * 2 for mover in movers))
        for field, axis in (("eyeMinQ4", 0), ("eyeMaxQ4", 0), ("eyeMinQ4", 1), ("eyeMaxQ4", 1)):
            label = ("Min" if field == "eyeMinQ4" else "Max") + "XY"[axis]
            words("QCE1M3Rider" + label, (m["rider"][field][axis] + 32768 if "rider" in m else 0
                                         for m in movers))
        words("QCE1M3RiderFloor", (m["rider"]["floorQ4"] if "rider" in m else 0 for m in movers))
        lines.append("        .popseg")
    if "platforms" in machinery:
        platforms = [movers[index] for index in machinery["platforms"]]
        lines.append("QCE1M4CenterOffsets:")
        lines.extend(f"        .word QCE1M4Center{slot}-QCE1M2GroupBounds" for slot in range(len(platforms)))
        for slot, platform in enumerate(platforms):
            words(f"QCE1M4Center{slot}", bounds(platform["centerTouch"]))
        for label, key in (("Duration", "ticksQ6"), ("Wait", "platformWaitQ6"),
                           ("OccupiedWait", "occupiedWaitQ6")):
            words("QCE1M4" + label, (platform[key] for platform in platforms))
        words("QCE1M4RiderBounds", (value for platform in platforms for lo, hi in
              zip(platform["rider"]["eyeMinQ4"], platform["rider"]["eyeMaxQ4"], strict=True)
              for value in (lo, hi - lo + 1)))
        words("QCE1M4RiderFloor", (platform["rider"]["floorQ4"] for platform in platforms))
        path_q4 = []
        for label, key in (("Ascent", "trajectoryQ4"), ("Descent", "descentQ4")):
            offsets = []
            for platform in platforms:
                offsets.append(len(path_q4) * 2)
                path_q4.extend(platform[key])
            words(f"QCE1M4{label}Offsets", offsets)
        lines += ['        .pushseg', '        .segment "BSP_QUAKEC_MOVER_PATHS"']
        words("QCE1M4PathQ4", path_q4)
        lines.append("        .popseg")
    return {E1M2_MACHINERY_INCLUDE: ("\n".join(lines) + "\n").encode("ascii")}
