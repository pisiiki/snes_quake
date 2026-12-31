"""Include the original demon1 state machine in the castle VM."""

FIEND_SOUNDS = tuple(f"demon/{name}.wav" for name in (
    "sight2", "idle1", "dpain1", "ddeath", "djump", "dhit2",
))
FIEND_TRACK_FIRST = 26
FIEND_FLAG_OPS = {12894, 13272}
FIEND_GLOBAL_WORDS = {8003: 250 * 8}  # vertical launch speed in Q3


def cover_fiend(program, trace):
    """Keep all animation branches, including the two alternate jump recoveries."""
    helpers = {"demon_die", "Demon_MeleeAttack", "CheckDemonMelee", "CheckDemonJump",
               "DemonCheckAttack", "Demon_Melee", "Demon_JumpTouch"}
    for index, name in enumerate(program.names):
        if name.startswith("demon1_") or name in helpers:
            start = program.functions[index][0]
            stop = min(row[0] for row in program.functions if row[0] > start)
            trace.stats[name] += 1
            trace.pcs.update(range(start, stop))
    trace.stats["checkbottom"] += 1
    trace.pcs.update((*range(843, 850), 1168, 1169))  # SightSound and CheckAnyAttack
    if (program.statements[12890] != (4, 59, 1023, 7998)
            or program.statements[13045] != (22, 8066, 7928, 8067)
            or program.statements[13245] != (53, program.globals["SpawnMeatSpray"], 0, 0)):
        raise ValueError("stock Fiend attack or death paths moved")
    # Movement and ranges use Q3 units.
    return {
        (12887, 1): 8, (12890, 1): 600 * 8, (12894, 1): 512, (12898, 1): 512,
        (13169, 1): 100 * 8, (13172, 1): 200 * 8,
        (13210, 1): 100 * 8, (13245, 0): program.function_ids["SUB_Null"],
        (13256, 1): 400 * 8, (13272, 1): 512,
    }
