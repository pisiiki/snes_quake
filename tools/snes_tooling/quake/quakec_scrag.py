"""Include the stock wizard state machine in E1M2."""

SCRAG_SOUNDS = tuple(f"wizard/{name}.wav" for name in (
    "wsight", "widle1", "widle2", "wpain", "wdeath", "wattack", "hit",
))
SCRAG_TRACK_FIRST = 32
SCRAG_FLAG_OPS = {15490}


def cover_scrag(program, trace):
    """Keep attack decisions, sidestepping, pain and ordinary falling death."""
    helpers = {"WizardCheckAttack", "WizardAttackFinished", "Wiz_idlesound",
               "Wiz_Pain", "Wiz_Missile", "ai_run_slide"}
    # E1M2 uses native movers. Drop the E1M1 template's mover callbacks to
    # keep the combined monster program inside its bytecode bank.
    for index, name in enumerate(program.names):
        wizard = name.startswith("wiz_") or name in helpers
        mover = name.startswith(("door_", "button_")) or name in {"SUB_CalcMove", "SUB_CalcMoveDone"}
        if not (wizard or mover):
            continue
        start = program.functions[index][0]
        stop = min(row[0] for row in program.functions if row[0] > start)
        if wizard:
            trace.stats[name] += 1
            trace.pcs.update(range(start, stop))
        else:
            trace.stats.pop(name, None)
            trace.pcs.difference_update(range(start, stop))
    trace.pcs.update((*range(853, 860), 1178, 1179, 1301, 1302))
    # monster_death_use clears FL_FLY before the first falling pose.
    trace.pcs.update(range(8390, 8394))
    if (program.statements[15431] != (51, program.globals["Wiz_StartFast"], 0, 0)
            or program.statements[15490] != (64, 9169, 223, 9170)):
        raise ValueError("stock Scrag attack or death paths moved")
    # Death velocity uses Q3 coordinates.
    return {
        (15474, 0): 400 * 8, (15479, 0): 400 * 8,
        (15475, 0): (-200 * 8) & 0xffff, (15480, 0): (-200 * 8) & 0xffff,
        (15484, 0): 100 * 8, (15485, 0): 100 * 8,
        (15490, 1): 512,
    }
