"""Compile the two triggered E1M2 teleport pairs from their original spawn functions."""

from math import cos, radians, sin


def compile_ambushes(vm, entities, actors, origin, constants):
    """Keep the original linked volume, destination offset and two fog emitters."""
    def q3(point):
        return [round((v - c) * 8) for v, c in zip(point, origin, strict=True)]

    portals = []
    for index, src in enumerate(entities, 1):
        if src["classname"] != "trigger_teleport" or not src.get("targetname"):
            continue
        target = src["targetname"]
        if target not in ("t53", "t143") or src.get("spawnflags") != "2":
            raise ValueError("unexpected switched castle teleporter")
        dest, = [n for n, e in enumerate(entities, 1) if e["classname"] == "info_teleport_destination"
                 and e["targetname"] == src["target"]]
        marker = entities[dest - 1]
        vm.add(index, src)
        vm.event(index, "trigger_teleport")
        vm.add(dest, {**marker, "origin": tuple(map(float, marker["origin"].split()))})
        vm.event(dest, "info_teleport_destination")
        vm.event(index, "use", 1)
        if round((vm.get(index, "nextthink") - vm.t) * 64) != 13:
            raise ValueError("unexpected teleport activation interval")
        low, high = vm.get(index, "absmin"), vm.get(index, "absmax")
        occupant, = [a for a in actors if a["targetname"] == target and all(
            hi >= lo and mi <= ma for hi, lo, mi, ma in zip(vm.get(a["slot"], "absmax"), low,
                                                            vm.get(a["slot"], "absmin"), high, strict=True))]
        position = vm.get(dest, "origin")
        yaw = vm.get(dest, "mangle")[1]
        fog = (position[0] + 32*cos(radians(yaw)), position[1] + 32*sin(radians(yaw)), position[2])
        portals.append(dict(trigger=index, target=target, occupant=occupant["entityNumber"],
                            slot=occupant["slot"], destination=dest, minQ3=q3(low), maxQ3=q3(high),
                            originQ3=q3(position), yawQ6=round(yaw * 64), fogQ3=q3(fog)))
    if [p["target"] for p in portals] != ["t53", "t53", "t143", "t143"]:
        raise ValueError("the castle requires two paired ambushes")
    relay, = [a for a in actors if a.get("target") == "t143"]
    if relay["authoredSpawnflags"] != 768:
        raise ValueError("expected a Hard/Nightmare-only death relay")
    constants.update(QC_CASTLE_AMBUSH=400, QC_AMBUSH_RELAY=relay["slot"] * 512,
                     QC_AMBUSH_KILLED=vm.program.function_ids["Killed"])
    return portals
