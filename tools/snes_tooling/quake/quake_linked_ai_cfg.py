"""Compile bounded stock E1M1 AI paths around the original QuakeC call ABI."""

from dataclasses import dataclass


MIN_RESERVATION = 5000
REGIONS = (
    ("FoundTarget", 972, 984),
    ("FindTarget", 998, 1026),
    ("AIForward", 1069, 1075),
    ("AIBack", 1078, 1083),
    ("AIWalk", 1083, 1096),
    ("AIStand", 1096, 1106),
    ("FacingIdeal", 1134, 1146),
    ("AIFace", 1147, 1159),
    ("AIRunPrefix", 1228, 1244),
    ("AIRun", 1252, 1306),
    ("WeaponFrame3702", 3702, 3730),
    ("SoldierCheckAttack", 16000, 16038),
)
COND = (49, 50)
GOTO = 61
RETURNS = (0, 43)
UNRECORDED = 0x7FFF


@dataclass(frozen=True)
class Region:
    name: str
    start: int
    end: int
    blocks: tuple

    def label(self, index):
        return f"QCCfg{self.name}_{index}"


def prove_regions(records, source, literal_calls, existing_scripts):
    """Bind stock statement order, exact native callees and local branch edges."""
    source_by_offset = {int(offset) // 8: statement for offset, statement in source.items()}
    regions = {}
    for name, first, following in REGIONS:
        original = [offset for offset, stock in sorted(source_by_offset.items()) if first <= stock < following]
        start = original[0]
        end = original[-1] + 1
        if original != list(range(start, end)) or source_by_offset[start] != first:
            raise ValueError(f"stock {name} region no longer occupies consecutive linked records")
        if any(start * 8 < entry < end * 8 for entry in existing_scripts):
            raise ValueError(f"script entry crosses the stock {name} region")
        leaders = {start, end}
        for index in original:
            token, a, branch, _ = records[index]
            op = token // 2
            if op in (*COND, GOTO, *RETURNS, UNRECORDED) or 51 <= op <= 59:
                leaders.add(index + 1)
            if op in COND:
                if branch % 8 or branch <= index * 8:
                    raise ValueError(f"stock {name} branch lost its forward linked target")
                if start <= branch // 8 < end:
                    leaders.add(branch // 8)
            if op == GOTO:
                if a % 8:
                    raise ValueError(f"stock {name} goto lost its aligned linked target")
                if start <= a // 8 < end:
                    leaders.add(a // 8)
            if 51 <= op <= 59 and index not in literal_calls:
                raise ValueError(f"stock {name} call target can change at runtime")
        ordered = sorted(leaders)
        blocks = tuple((lo, hi) for lo, hi in zip(ordered, ordered[1:]) if records[lo][0] != 0xFFFF)
        regions[start] = Region(name, start, end, blocks)
    return regions


def render_regions(regions, entries, records, fields, globals_bytes, literal_calls, statement_code,
                   direct_builtins=None, empty0_scripts=None, empty1_scripts=None):
    if not regions:
        return (), ()
    direct_builtins = direct_builtins or {}
    empty0_scripts = empty0_scripts or {}
    empty1_scripts = empty1_scripts or {}
    used_builtins: list[str] = []
    used_far_invoke = False
    used_empty0 = False
    used_empty1 = False
    near = []
    code = []
    for region in regions.values():
        near.extend((f"QCCfgEntry{region.start}:", f"        jml {region.label(region.start)}"))
        begins = {start for start, _ in region.blocks}

        def forward(index, fallthrough=None):
            if index == fallthrough:
                return ()
            if index in begins:
                return (f"jmp {region.label(index)}",)
            return (f"lda #${index * 8:04X}", "jml QuakeCDispatchTarget")

        # Hoist budget-underflow checks to region entry and post-call blocks
        # when every intra-region edge is strictly forward (DAG).
        block_by_start = {s: idx for idx, (s, _) in enumerate(region.blocks)}
        is_dag = True
        post_call_starts = {region.start}
        for s, e in region.blocks:
            op = records[e - 1][0] // 2
            if op == GOTO:
                tgt = records[e - 1][1] // 8
                if tgt in block_by_start and tgt <= s:
                    is_dag = False
            elif 51 <= op <= 59 and e in block_by_start:
                post_call_starts.add(e)
        max_steps = {}
        if is_dag:
            for s, e in reversed(region.blocks):
                cnt = e - s
                op = records[e - 1][0] // 2
                if op in RETURNS or 51 <= op <= 59:
                    max_steps[s] = cnt
                elif op in COND:
                    max_steps[s] = cnt + max(max_steps.get(records[e - 1][2] // 8, 0), max_steps.get(e, 0))
                elif op == GOTO:
                    max_steps[s] = cnt + max_steps.get(records[e - 1][1] // 8, 0)
                else:
                    max_steps[s] = cnt + max_steps.get(e, 0)

        for block_idx, (start, end) in enumerate(region.blocks):
            next_start = region.blocks[block_idx + 1][0] if block_idx + 1 < len(region.blocks) else None
            first_charged = start == region.start
            count = end - start
            charge = count - first_charged
            if not is_dag or start in post_call_starts:
                guard = (max_steps[start] if is_dag else count) + 1
                slow = (f"jml {entries[start]}",) if first_charged else (
                    f"lda #${start * 8:04X}", "jml QuakeCDispatchTarget")
                instructions = ["lda z:qc_budget", f"cmp #{guard}", "bcs :+", *slow, ":"]
                if charge:
                    instructions.extend((f"sbc #{charge}", "sta z:qc_budget"))
            else:
                if charge == 1:
                    instructions = ["dec z:qc_budget"]
                elif charge == 2:
                    instructions = ["dec z:qc_budget", "dec z:qc_budget"]
                elif charge > 2:
                    instructions = ["lda z:qc_budget", "sec", f"sbc #{charge}", "sta z:qc_budget"]
                else:
                    instructions = []
            for index in range(start, end - 1):
                instructions.extend(_plain(records[index], fields.get(index), globals_bytes, statement_code))
            index = end - 1
            token, a, b, _ = records[index]
            op = token // 2
            if op in COND:
                if a % 2 or not 0 <= a <= globals_bytes - 2:
                    raise ValueError("stock AI condition crosses the globals extent")
                skip = "beq" if op == 49 else "bne"
                cond_addr = f"a:qcg+${a:04X}"
                flags_live = (
                    len(instructions) >= 2
                    and instructions[-1] == f"sta {cond_addr}"
                    and (
                        instructions[-2].startswith(("lda ", "adc ", "sbc ", "and ", "ora ", "eor ", "txa", "tya"))
                        or (instructions[-2] == ":" and len(instructions) >= 3
                            and instructions[-3] in ("lda #0", "lda #$0040"))
                    )
                )
                if not flags_live:
                    instructions.append(f"lda {cond_addr}")
                instructions.extend((f"{skip} :+", *forward(b // 8), ":", *forward(end, next_start)))
            elif op == GOTO:
                instructions.extend(forward(a // 8, next_start))
            elif op in RETURNS:
                if a % 2 or not 0 <= a <= globals_bytes - 6:
                    raise ValueError("stock AI return crosses the globals extent")
                if a == 0:
                    instructions.extend((f"lda #${end * 8:04X}", "sta z:qc_pc", "jml QCOpReturnGlobalZero"))
                else:
                    instructions.extend((f"lda #${end * 8:04X}", "sta z:qc_pc", f"ldx #${a:04X}",
                                         "jml QCOpReturnCopy"))
            elif 51 <= op <= 59:
                desc = literal_calls[index]
                builtin = direct_builtins.get(desc)
                if builtin is not None:
                    if builtin not in used_builtins:
                        used_builtins.append(builtin)
                    instructions.extend((f"jsl QCCfgBuiltin_{builtin}", *forward(end, next_start)))
                elif desc in empty0_scripts:
                    used_empty0 = True
                    instructions.extend((f"lda #${end * 8:04X}", f"ldy #${empty0_scripts[desc]:04X}",
                                         "jsr QCCfgCallEmpty0", *forward(end, next_start)))
                elif desc in empty1_scripts:
                    used_empty1 = True
                    entry_pc, first_local = empty1_scripts[desc]
                    instructions.extend((f"lda #${end * 8:04X}", f"ldx #${first_local:04X}",
                                         f"ldy #${entry_pc:04X}", "jsr QCCfgCallEmpty1", *forward(end, next_start)))
                else:
                    used_far_invoke = True
                    instructions.extend((f"lda #${end * 8:04X}", f"ldx #${desc:04X}",
                                         "jsr QCCfgCallDesc", *forward(end, next_start)))
            else:
                instructions.extend((*_plain(records[index], fields.get(index), globals_bytes, statement_code),
                                     *forward(end, next_start)))
            code.append(f"{region.label(start)}:")
            code.extend(line if line == ":" else "        " + line for line in instructions)
    if used_far_invoke or used_empty0 or used_empty1:
        code.extend(("QCCfgCallTail:", "        pla", "        sta z:qc_pc",
                     "        lda a:.loword(quakec_fault)", "        bne :+", "        rts",
                     ":", "        pla", "        jml QuakeCDispatchDone"))
    if used_far_invoke:
        code.extend(("QCCfgCallDesc:", "        sta z:qc_pc", "        pha",
                     "        jsl QCInvokeAIFromFar", "        bra QCCfgCallTail"))
        near.extend(("QCInvokeAIFromFar:", "        jsr QuakeCInvokeDescriptor", "        rtl"))
    if used_empty0:
        code.extend(("QCCfgCallEmpty0:", "        sta z:qc_pc", "        pha",
                     "        jsl QCInvokeEmpty0FromFar", "        bra QCCfgCallTail"))
        near.extend(("QCInvokeEmpty0FromFar:", "        jsr QuakeCInvokeEmpty0", "        rtl"))
    if used_empty1:
        code.extend(("QCCfgCallEmpty1:", "        sta z:qc_pc", "        pha",
                     "        jsl QCInvokeEmpty1FromFar", "        bra QCCfgCallTail"))
        near.extend(("QCInvokeEmpty1FromFar:", "        lda a:qcg+8", "        sta a:qcg,x",
                     "        jsr QuakeCInvokeEmpty0", "        rtl"))
    for builtin in used_builtins:
        near.extend((f"QCCfgBuiltin_{builtin}:", f"        jsr {builtin}", "        rtl"))
    return near, code


def _plain(record, field, globals_bytes, statement_code):
    token, a, b, c = record
    op = token // 2
    if op not in (23, 44, 47):
        return statement_code(op, a, b, c, field, globals_bytes)
    if any(offset % 2 or not 0 <= offset <= globals_bytes - 2 for offset in (a, c)):
        raise ValueError("stock AI negation crosses the globals extent")
    if op == 23:
        if b % 2 or not 0 <= b <= globals_bytes - 2:
            raise ValueError("stock AI comparison crosses the globals extent")
        return (f"lda a:qcg+${a:04X}", "sec", f"sbc a:qcg+${b:04X}", "beq :++",
                "bvc :+", "eor #$8000", ":", "bmi :+", "lda #$0040", "bra :++", ":", "lda #0", ":",
                f"sta a:qcg+${c:04X}")
    return (f"lda a:qcg+${a:04X}", "beq :+", "lda #0", "bra :++", ":", "lda #$0040", ":",
            f"sta a:qcg+${c:04X}")
