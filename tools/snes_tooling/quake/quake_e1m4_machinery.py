"""Compile stock doors, the silver key and the lifts on E1M4's normal route."""

from snes_tooling.quake.quake_e1m1_exit_assets import _eye_bounds
from snes_tooling.quake.quake_e1m3_machinery import excluded_singleplayer_models
from snes_tooling.quake.quake_start_hub import _trigger_bounds
from snes_tooling.quake.quakec_grunt import GruntReference
from snes_tooling.quake.quakec_shell_pickups import pickup_eye_bounds


E1M4_AXIAL_MOVERS = (
    (7, 0), (8, 0), (24, 0), (25, 0), (23, 1), (15, 1), (16, 1), (34, 2),
    (19, 0), (20, 0), (1, 0), (2, 0), (3, 0), (4, 0), (17, 2), (18, 2),
)


def build_e1m4_machinery(program, archive, models, entities, drop):
    authored = {
        int(entity["model"][1:]): (number, entity)
        for number, entity in enumerate(entities, 1)
        if entity.get("model", "").startswith("*")
    }
    origin = tuple((models[0][axis] + models[0][axis + 3]) * .5 for axis in range(3))
    vm = GruntReference(program, models, archive, drop)
    vm.add(0, entities[0])
    vm.add(1, {"classname": "player", "health": 100})
    vm.drop_slot = 32
    movers = []

    def mover(model, kind, axis):
        number, entity = authored[model]
        if entity["classname"] != kind:
            raise ValueError(f"E1M4 route mover *{model} must be {kind}")
        index = len(movers)
        slot = index + 2
        vm.add(slot, entity)
        vm.event(slot, kind)
        start, end = (tuple(round(value * 16) for value in vm.get(slot, field))
                      for field in ("pos1", "pos2"))
        if [i for i in range(3) if start[i] != end[i]] != [axis]:
            raise ValueError(f"E1M4 route mover *{model} changed its axis")
        # A non-targeted plat spawns down (pos2) and first moves up (pos1).
        if kind == "func_plat":
            start, end = end, start
        lo, hi = start[axis], end[axis]
        speed = vm.get(slot, "speed")
        ticks = max(6, round(abs(hi - lo) * 4 / speed))
        positions = [round(lo + (hi - lo) * pose / 3) for pose in range(4)]
        if kind == "func_button":
            positions[1:3] = [lo, lo]
        record = dict(
            inlineModel=model, renderEntity=number, axis=axis, speed=speed,
            positionsQ4=positions, positionsQ3=[value // 2 for value in positions],
            ticksQ6=ticks, delayQ6=0,
            poseThresholds=[(ticks * (2 * pose - 1) + 5) // 6 for pose in range(1, 4)],
        )
        movers.append(record)
        return index

    def contact(slots):
        lo = [min(vm.get(slot, "absmin")[i] for slot in slots) for i in range(3)]
        hi = [max(vm.get(slot, "absmax")[i] for slot in slots) for i in range(3)]
        return _eye_bounds(lo, hi, origin, touch=True)

    def tripwire(model, target):
        number, entity = authored[model]
        if (entity["classname"], entity.get("target")) != ("trigger_once", target):
            raise ValueError(f"E1M4 tripwire *{model} no longer triggers {target}")
        bounds = _trigger_bounds(entity, models, origin)
        return number, dict(eyeMinQ4=bounds["triggerEyeMinQ4"], eyeMaxQ4=bounds["triggerEyeMaxQ4"])

    def team(models, axis, *, target="", items=0):
        indices = tuple(mover(model, "func_door", axis) for model in models)
        first, second = (index + 2 for index in indices)
        vm.set(first, "nextthink", 0)
        vm.event(first, "LinkDoors")
        if (vm.get(first, "enemy"), vm.get(second, "enemy"),
                vm.get(first, "targetname"), vm.get(first, "items")) != (second, first, target, items):
            raise ValueError(f"E1M4 door team {models} changed its stock links")
        return indices

    def group(name, selected, source, wait=-1):
        number, bounds = source
        return dict(
            id=name, triggerEntity=number, trigger=bounds, movers=list(selected),
            waitQ6=-1 if wait < 0 else round(wait * 64),
            durationQ6=max(movers[i]["delayQ6"] + movers[i]["ticksQ6"] for i in selected),
        )

    def automatic(models, axis):
        # LinkDoors creates a larger touch volume than either leaf.
        index = vm.drop_slot
        selected = team(models, axis)
        first = selected[0] + 2
        if vm.get(first, "trigger_field") != index or vm.get(index, "owner") != first:
            raise ValueError(f"E1M4 door team {models} lost its automatic touch trigger")
        return group(f"door-{models[0]}", selected, (movers[selected[0]]["renderEntity"], contact((index,))),
                     vm.get(first, "wait"))

    entrance = team((7, 8), 0, target="t23")
    groups = [group("t23", entrance, tripwire(21, "t23")), automatic((24, 25), 0)]

    button = mover(23, "func_button", 1)
    if vm.get(button + 2, "target") != "t29" or vm.get(button + 2, "wait") != -1:
        raise ValueError("the E1M4 silver-key passage button changed")
    passage = team((15, 16), 1, target="t29")
    monster_gate = mover(34, "func_door", 2)
    if vm.get(monster_gate + 2, "targetname") != "t29":
        raise ValueError("the linked E1M4 t29 gate changed")
    for index in (*passage, monster_gate):
        movers[index]["delayQ6"] = movers[button]["ticksQ6"]
    groups.append(group("t29", (button, *passage, monster_gate),
                        (movers[button]["renderEntity"], contact((button + 2,)))))

    locked = team((19, 20), 0, items=131072)
    groups.append(group("silver", locked, (movers[locked[0]]["renderEntity"],
                                           contact(tuple(index + 2 for index in locked)))))
    groups.append(automatic((1, 2), 0))
    exit_doors = team((3, 4), 0, target="t1")
    groups.append(group("t1", exit_doors, tripwire(5, "t1")))

    def platform(model):
        trigger = vm.drop_slot
        index = mover(model, "func_plat", 2)
        record = movers[index]
        slot = index + 2
        if vm.get(trigger, "enemy") != slot or vm.get(slot, "state") != 1:
            raise ValueError(f"E1M4 lift *{model} must start down with a center trigger")
        # Capture stock motion and think deadlines with this lift as the
        # only pusher so other route teams do not advance during the bake.
        center = contact((trigger,))
        vm.pusher_slots = (slot,)
        vm.event(trigger, "touch", 1)

        def movement(state):
            poses = [round(vm.get(slot, "origin")[2] * 16)]
            while vm.get(slot, "state") == state and len(poses) < 256:
                vm.step(1 / 64)
                poses.append(round(vm.get(slot, "origin")[2] * 16))
            return poses

        ascent = movement(2)
        if vm.get(slot, "state") != 0:
            raise ValueError(f"E1M4 lift *{model} did not reach its upper stop")
        wait = round((vm.get(slot, "nextthink") - vm.get(slot, "ltime")) * 64)
        vm.event(trigger, "touch", 1)
        occupied = round((vm.get(slot, "nextthink") - vm.get(slot, "ltime")) * 64)
        for _ in range(occupied):
            vm.step(1 / 64)
        descent = movement(3)
        if (vm.get(slot, "state") != 1 or len(descent) != len(ascent)
                or ascent[0] != descent[-1] or ascent[-1] != descent[0]):
            raise ValueError(f"E1M4 lift *{model} did not complete its stock cycle")
        ticks = len(ascent) - 1
        thresholds = [(ticks * pose + 2) // 3 for pose in range(1, 4)]
        poses = [ascent[age] for age in (0, *thresholds)]
        mins, maxs = (vm.get(slot, field) for field in ("mins", "maxs"))
        rider = dict(
            eyeMinQ4=[round((mins[i] - 16 - origin[i]) * 16) for i in range(2)],
            eyeMaxQ4=[round((maxs[i] + 16 - origin[i]) * 16) for i in range(2)],
            floorQ4=round((maxs[2] + 46 - origin[2]) * 16),
        )
        record.update(
            positionsQ4=poses, positionsQ3=[value // 2 for value in poses],
            ticksQ6=ticks, poseThresholds=thresholds,
            trajectoryQ4=ascent, descentQ4=descent, centerTouch=center, rider=rider,
            platformWaitQ6=wait, occupiedWaitQ6=occupied,
            moveSound=vm.get(slot, "noise"), stopSound=vm.get(slot, "noise1"),
        )
        return index

    platforms = [platform(17), platform(18)]
    if tuple((row["inlineModel"], row["axis"]) for row in movers) != E1M4_AXIAL_MOVERS:
        raise ValueError("E1M4 route movers disagree with the collision hull order")
    for index, record in enumerate(movers):
        record["poseSlot"] = index

    (key_number, key_entity), = ((i, entity) for i, entity in enumerate(entities, 1)
                                 if entity["classname"] == "item_key1")
    key_slot = vm.drop_slot
    vm.add(key_slot, {**key_entity, "origin": tuple(map(float, key_entity["origin"].split()))})
    vm.event(key_slot, "item_key1")
    vm.t = vm.get(key_slot, "nextthink")
    vm.set(key_slot, "nextthink", 0)
    vm.event(key_slot, "think")
    key_origin, mins, maxs = (vm.get(key_slot, field) for field in ("origin", "mins", "maxs"))
    lo, hi = pickup_eye_bounds(tuple(a - b for a, b in zip(key_origin, origin, strict=True)), mins, maxs)
    if vm.get(key_slot, "items") != 131072 or vm.get(key_slot, "solid") != 1:
        raise ValueError("E1M4 key did not become the stock silver key")
    key = dict(entityNumber=key_number, model=vm.get(key_slot, "model"), origin=key_origin,
               trigger=dict(eyeMinQ4=lo, eyeMaxQ4=hi))
    return dict(movers=movers, groups=groups, silverKey=key, platforms=platforms,
                excludedModels=excluded_singleplayer_models(entities))
