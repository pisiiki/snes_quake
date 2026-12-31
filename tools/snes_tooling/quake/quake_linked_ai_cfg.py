"""Compile bounded stock E1M1 AI paths around the original QuakeC call ABI."""

from dataclasses import dataclass
from struct import unpack_from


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
    ("CRandom", 3424, 3429),
    ("SpawnBlood", 3544, 3552),
    ("ClearMultiDamage", 3570, 3573),
    ("ApplyMultiDamage", 3573, 3582),
    ("AddMultiDamage", 3582, 3594),
    ("TraceAttack", 3594, 3638),
    ("FireBullets", 3638, 3679),
    ("W_FireShotgun", 3679, 3702),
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


def prove_regions(records, source, literal_calls, existing_scripts, *, allow_missing=False):
    """Bind stock statement order, exact native callees and local branch edges."""
    source_by_offset = {int(offset) // 8: statement for offset, statement in source.items()}
    regions = {}
    for name, first, following in REGIONS:
        original = [offset for offset, stock in sorted(source_by_offset.items()) if first <= stock < following]
        if not original:
            if allow_missing:
                continue
            raise ValueError(f"stock {name} region missing from linked records")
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


def _prove_crandom(regions, records, literal_calls, direct_builtins, empty0_scripts,
                   globals_bytes, globals_data, writable):
    if globals_data is None:
        return None
    entry_to_desc = {entry_pc: desc for desc, entry_pc in empty0_scripts.items()}
    for region in regions.values():
        if region.name != "CRandom" or region.end - region.start != 4:
            continue
        start = region.start
        desc = entry_to_desc.get(start * 8)
        if desc is None:
            return None
        r0, r1, r2, r3 = records[start:start + 4]
        if r0[0] != 2 * 51 or direct_builtins.get(literal_calls.get(start)) != "ShotgunRandom":
            return None
        if r1[0] != 2 * 8 or r1[1] != 2:
            return None
        half_off, tmp1 = r1[2], r1[3]
        if _immutable_int16(half_off, globals_data, writable) != 32:
            return None
        if r2[0] != 2 * 1:
            return None
        a2, b2, tmp2 = r2[1], r2[2], r2[3]
        if a2 == tmp1 and _immutable_int16(b2, globals_data, writable) == 128:
            pass
        elif b2 == tmp1 and _immutable_int16(a2, globals_data, writable) == 128:
            pass
        else:
            return None
        if r3 != (2 * 43, tmp2, 0, 0):
            return None
        if (tmp1 % 2 or not 0 <= tmp1 <= globals_bytes - 2
                or tmp2 % 2 or not 0 <= tmp2 <= globals_bytes - 6):
            return None
        return desc, start * 8, tmp1, tmp2
    return None


def _immutable_int16(offset, globals_data, writable):
    if globals_data is None or offset in writable or offset % 2 or offset + 2 > len(globals_data):
        return None
    return unpack_from("<h", globals_data, offset)[0]


def _skip_reloads(instructions):
    """STA preserves A and N/Z. Elide an immediate read of the same VM global."""
    for i, line in enumerate(instructions):
        if (i >= 2 and line.startswith("lda a:qcg+$") and instructions[i - 1] == "sta " + line[4:]
                and instructions[i - 2].startswith(("lda ", "adc ", "sbc ", "and ", "ora ", "eor "))):
            continue
        yield line


def _ranges_overlap(a, b, width):
    return not (a + width <= b or b + width <= a)


def _try_fused_vector_store(rec, next_rec, field, globals_bytes, globals_data, writable):
    """Fuse vector op -> tmp followed by STORE_V(tmp -> dst) while keeping both bit-exact."""
    if next_rec[0] != 2 * 32:
        return None
    op = rec[0] // 2
    a, b, c = rec[1], rec[2], rec[3]
    dst = next_rec[2]
    if next_rec[1] != c or c % 2 or dst % 2:
        return None
    if not (0 <= c <= globals_bytes - 6 and 0 <= dst <= globals_bytes - 6):
        return None
    if _ranges_overlap(c, dst, 6):
        return None
    if op in (7, 9):
        if a % 2 or b % 2 or not (0 <= a <= globals_bytes - 6 and 0 <= b <= globals_bytes - 6):
            return None
        if (_ranges_overlap(c, a, 6) or _ranges_overlap(c, b, 6)
                or (dst != a and _ranges_overlap(dst, a, 6))
                or (dst != b and _ranges_overlap(dst, b, 6))):
            return None
        carry, mnem = ("sec", "sbc") if op == 9 else ("clc", "adc")
        return tuple(line for w in (0, 2, 4) for line in (
            f"lda a:qcg+${a + w:04X}", carry, f"{mnem} a:qcg+${b + w:04X}",
            f"sta a:qcg+${c + w:04X}", f"sta a:qcg+${dst + w:04X}"))
    if op in (3, 4):
        scalar, vec = (a, b) if op == 3 else (b, a)
        if scalar % 2 or vec % 2 or not (0 <= scalar <= globals_bytes - 2 and 0 <= vec <= globals_bytes - 6):
            return None
        ops = _immutable_exact_mul_ops(scalar, globals_data, writable)
        if ops is None or _ranges_overlap(c, vec, 6) or (dst != vec and _ranges_overlap(dst, vec, 6)):
            return None
        return tuple(line for w in (0, 2, 4) for line in (
            f"lda a:qcg+${vec + w:04X}", *ops,
            f"sta a:qcg+${c + w:04X}", f"sta a:qcg+${dst + w:04X}"))
    if op == 25:
        if a % 2 or not 0 <= a <= globals_bytes - 2 or field is None or field % 2 or not 0 <= field <= 512 - 6:
            return None
        return (f"lda a:qcg+${a:04X}", "clc", f"adc #${field:04X}", "tax", *(
            line for w in (0, 2, 4) for line in (
                f"lda a:qce+{w},x", f"sta a:qcg+${c + w:04X}", f"sta a:qcg+${dst + w:04X}")))
    return None


def _fuse_parm_copies(instructions, copy_pairs):
    """Mirror PARM stores directly into callee locals when no barrier intervenes."""
    if not copy_pairs:
        return []
    dst_addrs = {f"a:qcg+${dst:04X}" for _, dst in copy_pairs}
    # Find the safe trailing straight-line window without calls, labels, branches, or dst touches.
    window_start = len(instructions)
    for idx in range(len(instructions) - 1, -1, -1):
        inst = instructions[idx]
        if (inst == ":" or inst.startswith(("jsl ", "jsr ", "jmp ", "bra ", "beq ", "bne ",
                                            "bcc ", "bcs ", "bmi ", "bpl ", "bvc ", "bvs ", "."))):
            break
        if any(addr in inst for addr in dst_addrs):
            break
        window_start = idx
    insertions: dict[int, list[str]] = {}
    remaining = []
    for src, dst in copy_pairs:
        src_sta = f"sta a:qcg+${src:04X}"
        hit = None
        for idx in range(len(instructions) - 1, window_start - 1, -1):
            if instructions[idx] == src_sta:
                hit = idx
                break
        if hit is not None:
            insertions.setdefault(hit, []).append(f"sta a:qcg+${dst:04X}")
        else:
            remaining.extend((f"lda a:qcg+${src:04X}", f"sta a:qcg+${dst:04X}"))
    if insertions:
        rebuilt = []
        for idx, inst in enumerate(instructions):
            rebuilt.append(inst)
            if idx in insertions:
                rebuilt.extend(insertions[idx])
        instructions[:] = rebuilt
    return remaining


def _peephole_redundant_loads(instructions):
    """Elide `lda X` when A already holds X from an immediately preceding `sta X` chain."""
    out = []
    a_mirrors: set[str] = set()
    branch_ops = ("beq ", "bne ", "bmi ", "bpl ", "bvc ", "bvs ")
    n = len(instructions)
    for idx, inst in enumerate(instructions):
        if inst.startswith("lda a:qcg+$"):
            addr = inst[4:]
            nxt = instructions[idx + 1] if idx + 1 < n else ""
            if addr in a_mirrors and nxt and not nxt.startswith(branch_ops):
                continue
            out.append(inst)
            a_mirrors = {addr}
        elif inst.startswith("sta a:qcg+$"):
            out.append(inst)
            a_mirrors.add(inst[4:])
        else:
            out.append(inst)
            a_mirrors.clear()
    return out


def _prove_fire_bullets_fast(regions, region_meta, records, fields, literal_calls, direct_builtins,
                             empty0_scripts, empty1_scripts, empty_multi_scripts, crandom_fast,
                             globals_bytes, globals_data, writable_set):
    """Prove exact FireBullets -> TraceAttack -> SpawnBlood/AddMultiDamage/ApplyMultiDamage layout."""
    if crandom_fast is None or globals_data is None:
        return None
    by_name = {r.name: r for r in regions.values()}
    needed = ("FireBullets", "TraceAttack", "SpawnBlood", "AddMultiDamage", "ApplyMultiDamage")
    if not all(n in by_name for n in needed):
        return None
    fb, ta, sb, amd, apply_md = (by_name[n] for n in needed)
    if len(fb.blocks) < 9 or len(ta.blocks) < 11 or len(sb.blocks) < 2 or len(amd.blocks) < 5 or len(apply_md.blocks) < 4:
        return None
    # Verify FireBullets block structure:
    # 0: MakeVectors, 1: src + ClearMultiDamage, 2: loop header (shotcount > 0),
    # 3: CRandom1, 4: spread_x + CRandom2, 5: spread_y + ShotgunTrace,
    # 6: frac != 1 check, 7: TraceAttack call, 8: shotcount -= 1 goto loop,
    # 9: ApplyMultiDamage call, 10: return
    fb_loop_start, fb_loop_end = fb.blocks[2]
    if records[fb_loop_start][0] // 2 != 23 or _immutable_int16(records[fb_loop_start][2], globals_data, writable_set) != 0:
        return None
    shotcount_off = records[fb_loop_start][1]
    dir_off = shotcount_off + 2
    spread_off = shotcount_off + 8
    # Find src_off from block 1's last STORE_F before ClearMultiDamage call.
    b1_s, b1_e = fb.blocks[1]
    src_z_rec = records[b1_e - 2]
    if src_z_rec[0] // 2 != 31 or src_z_rec[2] < 4:
        return None
    src_off = src_z_rec[2] - 4
    # Find direction_off from block 5's first STORE_V writing the pellet direction.
    b5_s, b5_e = fb.blocks[5]
    if direct_builtins.get(literal_calls.get(b5_e - 1)) != "ShotgunTrace":
        return None
    direction_off = None
    for idx in range(b5_s, b5_e - 1):
        if records[idx][0] // 2 == 32:
            direction_off = records[idx][2]
            break
    if direction_off is None:
        return None
    # Verify block 7 passes damage == 256 (4.0 Q6) to TraceAttack.
    b7_s, b7_e = fb.blocks[7]
    if records[b7_s][0] // 2 != 32 or _immutable_int16(records[b7_s][1], globals_data, writable_set) != 256:
        return None
    fb_exit_label = fb.label(fb.blocks[9][0])

    # Verify TraceAttack: block 2 ends with GruntNormalize, block 3 reads takedamage field
    # from trace_ent (proved from block 5's AddMultiDamage PARM0), block 4 scales vel by 0.2
    # (13 Q6) and calls SpawnBlood, block 5 calls AddMultiDamage.
    if direct_builtins.get(literal_calls.get(ta.blocks[2][1] - 1)) != "GruntNormalize":
        return None
    ta_b5_s, ta_b5_e = ta.blocks[5]
    trace_ent_off = None
    for idx in range(ta_b5_s, ta_b5_e):
        if records[idx][0] // 2 == 32 and records[idx][2] == 0x0008:
            trace_ent_off = records[idx][1]
            break
    if trace_ent_off is None:
        return None
    ta_b3_s, ta_b3_e = ta.blocks[3]
    takedamage_field = None
    for idx in range(ta_b3_s, ta_b3_e):
        if records[idx][0] // 2 == 24 and records[idx][1] == trace_ent_off:
            takedamage_field = fields.get(idx)
            break
    if takedamage_field is None:
        return None
    ta_b4_s, ta_b4_e = ta.blocks[4]
    vel02_ok = False
    for idx in range(ta_b4_s, ta_b4_e):
        op = records[idx][0] // 2
        if op in (3, 4):
            sc = records[idx][1] if op == 3 else records[idx][2]
            if _immutable_int16(sc, globals_data, writable_set) == 13:
                vel02_ok = True
                break
    if not vel02_ok:
        return None

    # Verify SpawnBlood: scales vel by 0.1 (6 Q6), passes color=73*64, calls QCParticleBuiltin.
    sb_s, sb_e = sb.blocks[0]
    if direct_builtins.get(literal_calls.get(sb_e - 1)) != "QCParticleBuiltin":
        return None
    blood01_ok = False
    color_ok = False
    for idx in range(sb_s, sb_e):
        op = records[idx][0] // 2
        if op in (3, 4):
            sc = records[idx][1] if op == 3 else records[idx][2]
            if _immutable_int16(sc, globals_data, writable_set) == 6:
                blood01_ok = True
        elif op == 32 and records[idx][2] == 20:
            if _immutable_int16(records[idx][1], globals_data, writable_set) == 73 * 64:
                color_ok = True
    if not (blood01_ok and color_ok):
        return None

    # Verify ApplyMultiDamage & AddMultiDamage multi_ent / multi_damage globals.
    multi_ent_off = records[apply_md.start][1]
    amd_b4_s, amd_b4_e = amd.blocks[4]
    if records[amd_b4_s][0] // 2 != 6:
        return None
    multi_dmg_off = records[amd_b4_s][1]
    flush_ret_pc = amd.blocks[2][1] * 8

    # Compute exact statement budget charges directly from proven block boundaries.
    def bchg(region, bidx):
        s, e = region.blocks[bidx]
        return (e - s) - (1 if s == region.start else 0)

    def dchg(region):
        return region_meta[region.start][5] + 1

    fb_pre_branch = (
        bchg(fb, 2) + bchg(fb, 3) + 4 + bchg(fb, 4) + 4 + bchg(fb, 5) + bchg(fb, 6)
    )
    fb_loop_step = bchg(fb, 8)
    budget_miss = fb_pre_branch + fb_loop_step
    ta_prefix = (
        bchg(fb, 7) + dchg(ta) + 4 + bchg(ta, 1) + 4 + bchg(ta, 2) + bchg(ta, 3)
    )
    wall_blocks_sum = sum(bchg(ta, i) for i in range(7, len(ta.blocks)))
    budget_wall = fb_pre_branch + ta_prefix + wall_blocks_sum + fb_loop_step
    hit_pre_add = (
        fb_pre_branch + ta_prefix
        + bchg(ta, 4) + dchg(sb) + bchg(sb, 1)
        + bchg(ta, 5) + dchg(amd) + bchg(amd, 1)
    )
    amd_tail = bchg(amd, 5) + bchg(ta, 6) + bchg(ta, len(ta.blocks) - 1) + fb_loop_step
    budget_hit_same = hit_pre_add + bchg(amd, 4) + amd_tail
    budget_hit_first = (
        hit_pre_add + bchg(amd, 2) + dchg(apply_md) + bchg(apply_md, 1)
        + bchg(amd, 3) + amd_tail
    )
    budget_hit_flush_pre = hit_pre_add + bchg(amd, 2)
    budget_hit_flush_post = bchg(amd, 3) + amd_tail

    return dict(
        fb_loop_start=fb_loop_start,
        fb_exit_label=fb_exit_label,
        shotcount=shotcount_off,
        dir=dir_off,
        spread=spread_off,
        direction=direction_off,
        src=src_off,
        multi_ent=multi_ent_off,
        multi_dmg=multi_dmg_off,
        trace_ent=trace_ent_off,
        takedamage_field=takedamage_field,
        flush_ret_pc=flush_ret_pc,
        budget_miss=budget_miss,
        budget_wall=budget_wall,
        budget_hit_same=budget_hit_same,
        budget_hit_first=budget_hit_first,
        budget_hit_flush_pre=budget_hit_flush_pre,
        budget_hit_flush_post=budget_hit_flush_post,
    )


def _budget_sub_ops(amount):
    if amount <= 0:
        return ()
    if amount == 1:
        return ("dec a", "sta z:qc_budget")
    return (f"sbc #{amount}", "sta z:qc_budget")


def _castle_find_range(eyes, records, fields, size, literal_calls, empty1):
    """Fuse the common FindTarget player checks and proven range(client) setup."""
    if (size < 0x15F2 or empty1.get(literal_calls.get(564)) != (0x0B58, 0x046C)
            or (fields.get(551), fields.get(555), fields.get(559)) != (0x96, 0x98, 0x74)
            or eyes != (
                (25, 0x38, 0x14, 0x47C), (25, 0x38, 0x7C, 0x482),
                (7, 0x47C, 0x482, 0x488), (32, 0x488, 0x46E, 0),
                (25, 0x46C, 0x14, 0x48E), (25, 0x46C, 0x7C, 0x494),
                (7, 0x48E, 0x494, 0x49A), (32, 0x49A, 0x474, 0))
            or records[371:373] != ((18, 0x46E, 0x474, 0x4A0), (64, 0x4A0, 8, 0))
            or records[547:565] != (
                (68, 2, 0x592, 0), (94, 0x592, 0, 0x5A8), (100, 0x5A8, 0x1138, 0),
                (86, 0xEA, 0, 0), (54, 0x38, 0xCC, 0x5AA), (26, 0x592, 0x5AA, 0x5AC),
                (100, 0x5AC, 0x1158, 0), (86, 0xEA, 0, 0), (48, 0x592, 0xCE, 0x5AE),
                (132, 0x5AE, 0x15EE, 0x5B0), (100, 0x5B0, 0x1178, 0), (0xFFFF, 0x3F2, 0, 0),
                (48, 0x592, 0xBC, 0x5B2), (132, 0x5B2, 0x15F0, 0x5B4),
                (100, 0x5B4, 0x1198, 0), (0xFFFF, 0x3F6, 0, 0),
                (64, 0x592, 8, 0), (104, 0x2F2, 0, 0))):
        return ()
    # Four triples + STORE/CALL + eight eye operations + SUB/STORE + dispatch + nine remaining.
    # Preserve the arguments, yield points and fault unwinding of an empty script call.
    return """.if .defined(PLAYABLE_E1M2_MOVER_GROUPS) && .defined(PLAYABLE_E1M1_VM_PBR_DISPATCH)
.ifndef QC_EXPLOBOX
.if (PLAYABLE_MAP_ID = PLAYABLE_E1M2_MAP_ID) && (QC_ENTITY_STRIDE = $200) && (QC_GLOBAL_SELF = $38) && (QC_GRUNT_DROP + $98 <= QC_EDICT_BYTES)
        lda z:qc_budget
        cmp #34
        bcc @Miss
        lda z:qc_depth
        cmp #12
        bcs @Miss
        lda a:qcg+2
        cmp #QC_ENTITY_STRIDE
        bne @Miss
        ldx a:qcg+QC_GLOBAL_SELF
        cpx #QC_GRUNT
        bcc @Miss
        cpx #QC_GRUNT_DROP
        bcs @Miss
        ldy a:qce+$96,x
        cpy #QC_ENTITY_STRIDE
        beq @Miss
        lda a:qce+QC_ENTITY_STRIDE+$98
        bit a:qcg+$15EE
        bne @Miss
        lda a:qce+QC_ENTITY_STRIDE+$74
        bit a:qcg+$15F0
        bne @Miss
        jsr @Invoke
        jmp QCCfgFindTarget_565
@Miss:
        jmp @Legacy
@Invoke:
        sta a:qcg+$5B2
        sty a:qcg+$5AA
        lda a:qce+QC_ENTITY_STRIDE+$98
        sta a:qcg+$5AE
        stz a:qcg+$5A8
        stz a:qcg+$5AC
        stz a:qcg+$5B0
        stz a:qcg+$5B4
        lda #QC_ENTITY_STRIDE
        sta a:qcg+$592
        sta a:qcg+$46C
        sta a:qcg+8
        lda a:qcg+$594
        sta a:qcg+10
        lda a:qcg+$596
        sta a:qcg+12
        lda z:qc_budget
        sec
        sbc #14
        sta z:qc_budget
        lda #$11A8
        sta z:qc_pc
        pha
        inc z:qc_depth
        QC_YIELD_COORDINATE_STREAM
.repeat 3,I
        lda a:qce+QC_ENTITY_STRIDE+$14+2*I
        clc
        adc a:qce+QC_ENTITY_STRIDE+$7C+2*I
        sta a:qcg+$474+2*I
        lda a:qce+$14+2*I,x
        clc
        adc a:qce+$7C+2*I,x
        sta a:qcg+$46E+2*I
        sec
        sbc a:qcg+$474+2*I
        sta a:qcg+$4A0+2*I
        sta a:qcg+8+2*I
.endrepeat
        ldy #$474
        sty z:qc_b
        ldy #$4A0
        sty z:qc_c
        lda z:qc_budget
        sec
        sbc #10
        sta z:qc_budget
        lda #$0BA8
        jsl QCDispatchFromFar
        dec z:qc_depth
        jmp QCCfgCallTail
@Legacy:
.endif
.endif
.endif""".splitlines()


def render_regions(regions, entries, records, fields, globals_bytes, literal_calls, statement_code,
                   direct_builtins=None, empty0_scripts=None, empty1_scripts=None,
                   empty_multi_scripts=None, globals_data=None, writable=(), castle_eyes=None):
    if not regions:
        return (), ()
    direct_builtins = direct_builtins or {}
    empty0_scripts = empty0_scripts or {}
    empty1_scripts = empty1_scripts or {}
    empty_multi_scripts = empty_multi_scripts or {}
    writable_set = set(writable)
    crandom_fast = _prove_crandom(
        regions, records, literal_calls, direct_builtins, empty0_scripts,
        globals_bytes, globals_data, writable_set,
    )

    # Pre-analyze each region's DAG/budget properties so same-bank compiled
    # calls can check entry guards and jump directly via JSR/RTS.
    region_meta = {}
    for region in regions.values():
        block_by_start = {s: idx for idx, (s, _) in enumerate(region.blocks)}
        is_dag = True
        start_is_target = False
        post_call_starts = {region.start}
        for s, e in region.blocks:
            op = records[e - 1][0] // 2
            if op == GOTO:
                tgt = records[e - 1][1] // 8
                if tgt == region.start:
                    start_is_target = True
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
        first_count = region.blocks[0][1] - region.start
        entry_guard = (max_steps[region.start] if is_dag else first_count) + 1
        entry_charge = first_count - 1
        region_meta[region.start] = (
            is_dag, post_call_starts, max_steps, start_is_target, entry_guard, entry_charge,
        )

    region_by_entry_pc = {
        r.start * 8: r for r in regions.values() if not region_meta[r.start][3]
    }

    # Find which regions participate in same-bank direct calls (targets, callers
    # of targets, and callers of QCCfgFastCRandom so its slow fallback matches).
    direct_target_starts: set[int] = set()
    sub_region_starts: set[int] = set()
    for region in regions.values():
        for _, end in region.blocks:
            op = records[end - 1][0] // 2
            if not 51 <= op <= 59:
                continue
            desc = literal_calls[end - 1]
            if desc in direct_builtins:
                continue
            if crandom_fast is not None and desc == crandom_fast[0]:
                sub_region_starts.add(region.start)
                continue
            target_pc = None
            if desc in empty0_scripts:
                target_pc = empty0_scripts[desc]
            elif desc in empty1_scripts:
                target_pc = empty1_scripts[desc][0]
            elif desc in empty_multi_scripts:
                epc, first_local, widths = empty_multi_scripts[desc]
                if first_local >= 8 + 6 * len(widths) and first_local % 2 == 0 and first_local + sum(widths) <= globals_bytes:
                    target_pc = epc
            callee = region_by_entry_pc.get(target_pc)
            if callee is not None:
                direct_target_starts.add(callee.start)
                sub_region_starts.add(callee.start)
                sub_region_starts.add(region.start)

    fb_fast = _prove_fire_bullets_fast(
        regions, region_meta, records, fields, literal_calls, direct_builtins,
        empty0_scripts, empty1_scripts, empty_multi_scripts, crandom_fast,
        globals_bytes, globals_data, writable_set,
    )
    used_builtins: list[str] = []
    used_direct: list[Region] = []
    used_far_invoke = False
    used_empty0 = False
    used_empty1 = False
    used_sub_far_invoke = False
    used_sub_empty0 = False
    used_sub_empty1 = False
    used_fast_crandom = False
    used_ret_zero = False
    used_ret_copy = False
    used_dispatch_tail = False
    used_math = {"mul_f": False, "scale": False}
    near = []
    code = []
    if fb_fast is not None:
        code.extend((
            "QC_FB_FAST_VALID = 1",
            f"QC_FB_SHOTCOUNT = ${fb_fast['shotcount']:04X}",
            f"QC_FB_DIR = ${fb_fast['dir']:04X}",
            f"QC_FB_SPREAD = ${fb_fast['spread']:04X}",
            f"QC_FB_DIRECTION = ${fb_fast['direction']:04X}",
            f"QC_FB_SRC = ${fb_fast['src']:04X}",
            f"QC_FB_MULTI_ENT = ${fb_fast['multi_ent']:04X}",
            f"QC_FB_MULTI_DMG = ${fb_fast['multi_dmg']:04X}",
            f"QC_FB_TRACE_ENT = ${fb_fast['trace_ent']:04X}",
            f"QC_FB_TAKEDAMAGE_FIELD = ${fb_fast['takedamage_field']:04X}",
            f"QC_FB_BUDGET_MISS = {fb_fast['budget_miss']}",
            f"QC_FB_BUDGET_WALL = {fb_fast['budget_wall']}",
            f"QC_FB_BUDGET_HIT_SAME = {fb_fast['budget_hit_same']}",
            f"QC_FB_BUDGET_HIT_FIRST = {fb_fast['budget_hit_first']}",
            f"QC_FB_BUDGET_HIT_FLUSH_PRE = {fb_fast['budget_hit_flush_pre']}",
            f"QC_FB_BUDGET_HIT_FLUSH_POST = {fb_fast['budget_hit_flush_post']}",
        ))
    for region in regions.values():
        is_dag, post_call_starts, max_steps, start_is_target, entry_guard, entry_charge = region_meta[region.start]
        is_sub = region.start in sub_region_starts
        if is_sub:
            near.extend((f"QCCfgEntry{region.start}:", f"        jsl QCCfgFar_{region.start}", "        rts"))
        else:
            near.extend((f"QCCfgEntry{region.start}:", f"        jml {region.label(region.start)}"))
        begins = {start for start, _ in region.blocks}

        def forward(index, fallthrough=None):
            nonlocal used_dispatch_tail
            if index == fallthrough:
                return ()
            if index in begins:
                return (f"jmp {region.label(index)}",)
            if is_sub:
                used_dispatch_tail = True
                return (f"lda #${index * 8:04X}", "jmp QCCfgDispatchTail")
            return (f"lda #${index * 8:04X}", "jml QuakeCDispatchTarget")

        if is_sub:
            # External far trampoline: checks first-block budget before calling
            # the same-bank subroutine body, restoring BSP_QUAKEC stack on underflow.
            code.extend((
                f"QCCfgFar_{region.start}:",
                "        lda z:qc_budget",
                f"        cmp #{entry_guard}",
                "        bcs :+",
                "        pla",
                "        sep #$20",
                "        pla",
                "        rep #$20",
                f"        ldx #${region.start * 8:04X}",
                f"        jml {entries[region.start]}",
                ":",
                *("        " + op for op in _budget_sub_ops(entry_charge)),
                f"        jsr {region.label(region.start) + ('_Body' if start_is_target else '')}",
                "        rtl",
            ))

        for block_idx, (start, end) in enumerate(region.blocks):
            next_start = region.blocks[block_idx + 1][0] if block_idx + 1 < len(region.blocks) else None
            first_charged = start == region.start
            count = end - start
            charge = count - first_charged
            if is_sub and first_charged and not start_is_target:
                instructions = []
            elif not is_dag or start in post_call_starts:
                guard = (max_steps[start] if is_dag else count) + 1
                if not is_sub and first_charged:
                    slow = (f"jml {entries[start]}",)
                elif is_sub:
                    used_dispatch_tail = True
                    slow = (f"lda #${start * 8:04X}", "jmp QCCfgDispatchTail")
                else:
                    slow = (f"lda #${start * 8:04X}", "jml QuakeCDispatchTarget")
                if region.name == "FireBullets" and not first_charged:
                    slow = (".ifdef GRUNT_RAY_CROSS", "stz a:gr_solid_burst", ".endif", *slow)
                instructions = ["lda z:qc_budget", f"cmp #{guard}", "bcs :+", *slow, ":"]
                if charge:
                    instructions.extend(_budget_sub_ops(charge))
                if is_sub and first_charged and start_is_target:
                    instructions.append(f"{region.label(start)}_Body:")
            else:
                if charge == 1:
                    instructions = ["dec z:qc_budget"]
                elif charge == 2:
                    instructions = ["dec z:qc_budget", "dec z:qc_budget"]
                elif charge > 2:
                    instructions = ["lda z:qc_budget", "sec", f"sbc #{charge}", "sta z:qc_budget"]
                else:
                    instructions = []
            if first_charged and region.name == "FireBullets":
                instructions.extend((".ifdef GRUNT_RAY_CROSS", "lda #1", "sta a:gr_solid_burst",
                                     "stz a:gr_solid_head", "stz a:gr_burst_valid", ".endif"))
            term_op = records[end - 1][0] // 2
            term_is_plain = not (term_op in (*COND, GOTO, *RETURNS) or 51 <= term_op <= 59)
            plain_end = end if term_is_plain else end - 1
            idx = start
            while idx < plain_end:
                fused = None
                if idx + 1 < plain_end:
                    fused = _try_fused_vector_store(
                        records[idx], records[idx + 1], fields.get(idx),
                        globals_bytes, globals_data, writable_set,
                    )
                if fused is not None:
                    instructions.extend(fused)
                    idx += 2
                else:
                    instructions.extend(_plain(records[idx], fields.get(idx), globals_bytes, statement_code,
                                               globals_data, writable_set, used_math))
                    idx += 1
            if term_is_plain:
                instructions = _peephole_redundant_loads(instructions)
                instructions.extend(forward(end, next_start))
            else:
                index = end - 1
                token, a, b, _ = records[index]
                op = token // 2
                if op in COND:
                    if a % 2 or not 0 <= a <= globals_bytes - 2:
                        raise ValueError("stock AI condition crosses the globals extent")
                    instructions = _peephole_redundant_loads(instructions)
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
                    instructions = _peephole_redundant_loads(instructions)
                    instructions.extend(forward(a // 8, next_start))
                elif op in RETURNS:
                    if a % 2 or not 0 <= a <= globals_bytes - 6:
                        raise ValueError("stock AI return crosses the globals extent")
                    instructions = _peephole_redundant_loads(instructions)
                    if region.name == "FireBullets":
                        instructions.extend((".ifdef GRUNT_RAY_CROSS", "stz a:gr_solid_burst", ".endif"))
                    if a == 0:
                        if is_sub:
                            used_ret_zero = True
                            instructions.extend((f"lda #${end * 8:04X}", "sta z:qc_pc", "jmp QCCfgRetZero"))
                        else:
                            instructions.extend((f"lda #${end * 8:04X}", "sta z:qc_pc", "jml QCOpReturnGlobalZero"))
                    else:
                        if is_sub:
                            used_ret_copy = True
                            instructions.extend((f"lda #${end * 8:04X}", "sta z:qc_pc", f"ldx #${a:04X}",
                                                 "jmp QCCfgRetCopy"))
                        else:
                            instructions.extend((f"lda #${end * 8:04X}", "sta z:qc_pc", f"ldx #${a:04X}",
                                                 "jml QCOpReturnCopy"))
                elif 51 <= op <= 59:
                    desc = literal_calls[index]
                    builtin = direct_builtins.get(desc)
                    if builtin is not None:
                        if builtin not in used_builtins:
                            used_builtins.append(builtin)
                        instructions = _peephole_redundant_loads(instructions)
                        instructions.extend((f"jsl QCCfgBuiltin_{builtin}", *forward(end, next_start)))
                    elif crandom_fast is not None and desc == crandom_fast[0]:
                        used_fast_crandom = True
                        used_sub_empty0 = True
                        if "ShotgunRandom" not in used_builtins:
                            used_builtins.append("ShotgunRandom")
                        instructions = _peephole_redundant_loads(instructions)
                        instructions.extend((f"lda #${end * 8:04X}", "jsr QCCfgFastCRandom", *forward(end, next_start)))
                    elif desc in empty0_scripts:
                        entry_pc = empty0_scripts[desc]
                        callee = region_by_entry_pc.get(entry_pc)
                        instructions = _peephole_redundant_loads(instructions)
                        if callee is not None:
                            used_sub_empty0 = True
                            if callee not in used_direct:
                                used_direct.append(callee)
                            if region.name == "FireBullets" and callee.name == "ApplyMultiDamage":
                                instructions.extend((".ifdef GRUNT_RAY_CROSS", "stz a:gr_solid_burst", ".endif"))
                            instructions.extend((f"lda #${end * 8:04X}", f"jsr QCCfgDirect_{callee.name}",
                                                 *forward(end, next_start)))
                        elif is_sub:
                            used_sub_empty0 = True
                            instructions.extend((f"lda #${end * 8:04X}", f"ldy #${entry_pc:04X}",
                                                 "jsr QCCfgSubCallEmpty0", *forward(end, next_start)))
                        else:
                            used_empty0 = True
                            instructions.extend((f"lda #${end * 8:04X}", f"ldy #${entry_pc:04X}",
                                                 "jsr QCCfgCallEmpty0", *forward(end, next_start)))
                    elif desc in empty1_scripts:
                        entry_pc, first_local = empty1_scripts[desc]
                        callee = region_by_entry_pc.get(entry_pc)
                        if callee is not None:
                            used_sub_empty0 = True
                            if callee not in used_direct:
                                used_direct.append(callee)
                            rem = _fuse_parm_copies(instructions, [(8, first_local)])
                            instructions = _peephole_redundant_loads(instructions)
                            instructions.extend((*rem, f"lda #${end * 8:04X}",
                                                 f"jsr QCCfgDirect_{callee.name}", *forward(end, next_start)))
                        elif is_sub:
                            used_sub_empty1 = True
                            instructions = _peephole_redundant_loads(instructions)
                            instructions.extend((f"lda #${end * 8:04X}", f"ldx #${first_local:04X}",
                                                 f"ldy #${entry_pc:04X}", "jsr QCCfgSubCallEmpty1",
                                                 *forward(end, next_start)))
                        else:
                            used_empty1 = True
                            instructions = _peephole_redundant_loads(instructions)
                            instructions.extend((f"lda #${end * 8:04X}", f"ldx #${first_local:04X}",
                                                 f"ldy #${entry_pc:04X}", "jsr QCCfgCallEmpty1",
                                                 *forward(end, next_start)))
                    elif desc in empty_multi_scripts:
                        entry_pc, first_local, widths = empty_multi_scripts[desc]
                        dst = first_local
                        copy_pairs = []
                        safe = dst >= 8 + 6 * len(widths) and dst % 2 == 0
                        for arg_idx, width in enumerate(widths):
                            if not safe or dst + width > globals_bytes:
                                safe = False
                                break
                            src_base = 8 + 6 * arg_idx
                            for word in range(0, width, 2):
                                copy_pairs.append((src_base + word, dst + word))
                            dst += width
                        if safe:
                            rem = _fuse_parm_copies(instructions, copy_pairs)
                            instructions = _peephole_redundant_loads(instructions)
                            callee = region_by_entry_pc.get(entry_pc)
                            if callee is not None:
                                used_sub_empty0 = True
                                if callee not in used_direct:
                                    used_direct.append(callee)
                                instructions.extend((*rem, f"lda #${end * 8:04X}",
                                                     f"jsr QCCfgDirect_{callee.name}",
                                                     *forward(end, next_start)))
                            elif is_sub:
                                used_sub_empty0 = True
                                instructions.extend((*rem, f"lda #${end * 8:04X}", f"ldy #${entry_pc:04X}",
                                                     "jsr QCCfgSubCallEmpty0", *forward(end, next_start)))
                            else:
                                used_empty0 = True
                                instructions.extend((*rem, f"lda #${end * 8:04X}", f"ldy #${entry_pc:04X}",
                                                     "jsr QCCfgCallEmpty0", *forward(end, next_start)))
                        elif is_sub:
                            used_sub_far_invoke = True
                            instructions = _peephole_redundant_loads(instructions)
                            instructions.extend((f"lda #${end * 8:04X}", f"ldx #${desc:04X}",
                                                 "jsr QCCfgSubCallDesc", *forward(end, next_start)))
                        else:
                            used_far_invoke = True
                            instructions = _peephole_redundant_loads(instructions)
                            instructions.extend((f"lda #${end * 8:04X}", f"ldx #${desc:04X}",
                                                 "jsr QCCfgCallDesc", *forward(end, next_start)))
                    elif is_sub:
                        used_sub_far_invoke = True
                        instructions = _peephole_redundant_loads(instructions)
                        if region.name == "ApplyMultiDamage":
                            instructions.extend((".ifdef GRUNT_RAY_CROSS", "stz a:gr_solid_head", ".endif"))
                        instructions.extend((f"lda #${end * 8:04X}", f"ldx #${desc:04X}",
                                             "jsr QCCfgSubCallDesc", *forward(end, next_start)))
                    else:
                        used_far_invoke = True
                        instructions = _peephole_redundant_loads(instructions)
                        instructions.extend((f"lda #${end * 8:04X}", f"ldx #${desc:04X}",
                                             "jsr QCCfgCallDesc", *forward(end, next_start)))
            code.append(f"{region.label(start)}:")
            if (castle_eyes and region.name == "FindTarget" and region.start == 546 and start == 547
                    and not is_sub and {547, 565} <= post_call_starts):
                fused = _castle_find_range(castle_eyes, records, fields, globals_bytes, literal_calls, empty1_scripts)
                if fused:
                    used_dispatch_tail = used_empty1 = True
                    code.extend(fused)
            if fb_fast is not None and region.name == "FireBullets" and start == fb_fast["fb_loop_start"]:
                code.extend((
                    ".if .defined(QC_FB_FAST_VALID) .and .defined(PLAYABLE_E1M1_M7_LATCH_RESTORE) .and .defined(PLAYABLE_MAP_ID)",
                    "        jsl QCNativeFireBulletsLoop",
                    "        bcc :+",
                    f"        jmp {fb_fast['fb_exit_label']}",
                    ":",
                    ".endif",
                ))
            code.extend(line if line.endswith(":") else "        " + line for line in _skip_reloads(instructions))
    if used_ret_zero:
        code.extend(("QCCfgRetZero:", "        ldx #0", "        lda a:qcg",
                     "        sta a:qcg+2", "        sta a:qcg+4", "        sta a:qcg+6", "        rts"))
    if used_ret_copy:
        code.extend(("QCCfgRetCopy:", "        lda a:qcg,x", "        sta a:qcg+2",
                     "        lda a:qcg+2,x", "        sta a:qcg+4",
                     "        lda a:qcg+4,x", "        sta a:qcg+6", "        rts"))
    if used_dispatch_tail:
        code.extend(("QCCfgDispatchTail:", "        jsl QCDispatchFromFar", "        rts"))
        near.extend(("QCDispatchFromFar:", "        jsr QuakeCDispatchTarget", "        rtl"))
    if used_far_invoke or used_empty0 or used_empty1:
        code.extend(("QCCfgCallTail:", ".ifdef PLAYABLE_E1M2_MOVER_GROUPS",
                     "        QC_YIELD_COORDINATE_STREAM", ".endif", "        pla", "        sta z:qc_pc",
                     "        lda a:.loword(quakec_fault)", "        bne :+", "        rts",
                     ":", "        pla", "        jml QuakeCDispatchDone"))
    if used_far_invoke:
        code.extend(("QCCfgCallDesc:", "        sta z:qc_pc", "        pha",
                     "        jsl QCInvokeAIFromFar", "        bra QCCfgCallTail"))
    if used_empty0:
        code.extend(("QCCfgCallEmpty0:", "        sta z:qc_pc", "        pha",
                     "        jsl QCInvokeEmpty0FromFar", "        bra QCCfgCallTail"))
    if used_empty1:
        code.extend(("QCCfgCallEmpty1:", "        sta z:qc_pc", "        pha",
                     "        jsl QCInvokeEmpty1FromFar", "        bra QCCfgCallTail"))
    if used_sub_far_invoke or used_sub_empty0 or used_sub_empty1 or used_direct:
        code.extend(("QCCfgSubCallTail:", ".ifdef PLAYABLE_E1M2_MOVER_GROUPS",
                     "        QC_YIELD_COORDINATE_STREAM", ".endif", "        pla", "        sta z:qc_pc",
                     "        lda a:.loword(quakec_fault)", "        bne :+", "        rts",
                     ":", "        pla", "        rts"))
    if used_sub_far_invoke:
        code.extend(("QCCfgSubCallDesc:", "        sta z:qc_pc", "        pha",
                     "        jsl QCInvokeAIFromFar", "        bra QCCfgSubCallTail"))
    if used_sub_empty0:
        code.extend(("QCCfgSubCallEmpty0:", "        sta z:qc_pc", "        pha",
                     "        jsl QCInvokeEmpty0FromFar", "        bra QCCfgSubCallTail"))
    if used_sub_empty1:
        code.extend(("QCCfgSubCallEmpty1:", "        sta z:qc_pc", "        pha",
                     "        jsl QCInvokeEmpty1FromFar", "        bra QCCfgSubCallTail"))
    if used_far_invoke or used_sub_far_invoke:
        near.extend(("QCInvokeAIFromFar:", "        jsr QuakeCInvokeDescriptor", "        rtl"))
    if used_empty0 or used_sub_empty0:
        near.extend(("QCInvokeEmpty0FromFar:", "        jsr QuakeCInvokeEmpty0", "        rtl"))
    if used_empty1 or used_sub_empty1:
        near.extend(("QCInvokeEmpty1FromFar:", "        lda a:qcg+8", "        sta a:qcg,x",
                     "        jsr QuakeCInvokeEmpty0", "        rtl"))
    if used_direct:
        code.extend((
            "QCCfgDirectRun:",
            "        pha",
            "        lda z:qc_depth",
            ".ifdef QC_EXPLOBOX",
            "        cmp #20",
            ".else",
            "        cmp #12",
            ".endif",
            "        bcs @DepthSlow",
            "        inc a",
            "        sta z:qc_depth",
            "        pla",
            "        sta z:qc_budget",
            "        QC_YIELD_COORDINATE_STREAM",
            "        jsr (.loword(QCCfgDirectTable),x)",
            "        dec z:qc_depth",
            "        bra QCCfgSubCallTail",
            "@DepthSlow:",
            "        pla",
            "QCCfgDirectSlow:",
            "        pla",
            "        jmp QCCfgSubCallEmpty0",
            "QCCfgDirectTable:",
            *(f"        .word .loword({callee.label(callee.start)})" for callee in used_direct),
        ))
        for slot, callee in enumerate(used_direct):
            _, _, _, _, c_guard, c_charge = region_meta[callee.start]
            sub_ops = ("dec a",) if c_charge == 0 else (f"sbc #{c_charge + 1}",)
            code.extend((
                f"QCCfgDirect_{callee.name}:",
                "        sta z:qc_pc",
                "        pha",
                f"        ldy #${callee.start * 8:04X}",
                "        lda z:qc_budget",
                f"        cmp #{c_guard + 1}",
                "        bcc @Slow",
                *("        " + op for op in sub_ops),
                f"        ldx #${slot * 2:04X}",
                "        jmp QCCfgDirectRun",
                "@Slow:",
                "        jmp QCCfgDirectSlow",
            ))
    if used_fast_crandom and crandom_fast is not None:
        _, entry_pc, tmp1, tmp2 = crandom_fast
        code.extend((
            "QCCfgFastCRandom:",
            "        ldx z:qc_budget",
            "        cpx #6",
            "        bcs :+",
            f"        ldy #${entry_pc:04X}",
            "        jmp QCCfgSubCallEmpty0",
            ":       lda z:qc_budget",
            "        sec",
            "        sbc #4",
            "        sta z:qc_budget",
            "        lda a:shot_rng",
            "        beq @CRandomSeed",
            "        lsr",
            "        bcc :+",
            "        eor #$b400",
            ":       sta a:shot_rng",
            "        xba",
            "        and #63",
            "        bra @CRandomScale",
            "@CRandomSeed:",
            "        jsl QCCfgBuiltin_ShotgunRandom",
            "        lda a:qcg+$0002",
            "@CRandomScale:",
            "        sec",
            "        sbc #$0020",
            f"        sta a:qcg+${tmp1:04X}",
            "        asl",
            f"        sta a:qcg+${tmp2:04X}",
            "        sta a:qcg+$0002",
            f"        lda a:qcg+${tmp2 + 2:04X}",
            "        sta a:qcg+$0004",
            f"        lda a:qcg+${tmp2 + 4:04X}",
            "        sta a:qcg+$0006",
            "        rts",
        ))
    if fb_fast is not None and any(c.name == "ApplyMultiDamage" for c in used_direct):
        code.extend((
            "QCCfgFlushMultiDamageFar:",
            "        inc z:qc_depth",
            "        inc z:qc_depth",
            f"        lda #${fb_fast['flush_ret_pc']:04X}",
            "        jsr QCCfgDirect_ApplyMultiDamage",
            "        dec z:qc_depth",
            "        dec z:qc_depth",
            "        rtl",
        ))
    for builtin in used_builtins:
        near.extend((f"QCCfgBuiltin_{builtin}:", f"        jsr {builtin}", "        rtl"))
    if used_math["mul_f"]:
        near.extend(("QCCfgMulRound:", "        jsr QCMulRound", "        rtl"))
    if used_math["scale"]:
        near.extend((".ifndef QC_SCALE_VECTOR_M7_DIRECT",
                     "QCCfgScaleVector:", "        sta z:qc_rhs", "        beq @Zero",
                     "        stx z:qc_a",
                     "        .repeat 3, I", "        ldx z:qc_a", "        lda a:qcg+2*I,x",
                     "        jsr QCMulRound", "        sta a:qcg+2*I,y", "        .endrepeat",
                     "        rtl",
                     "@Zero:", "        lda #0", "        sta a:qcg,y",
                     "        sta a:qcg+2,y", "        sta a:qcg+4,y", "        rtl",
                     ".endif"))
    return near, code


def _immutable_pow2_shift(offset, globals_data, writable):
    val = _immutable_int16(offset, globals_data, writable)
    if val is None or val < 64 or (val & (val - 1)) != 0:
        return None
    shift = val.bit_length() - 7
    return shift if shift in (0, 1, 2, 3, 4, 8) else None


def _immutable_exact_mul_ops(offset, globals_data, writable):
    shift = _immutable_pow2_shift(offset, globals_data, writable)
    if shift is not None:
        return _emit_shift(shift)
    val = _immutable_int16(offset, globals_data, writable)
    if val == 32:
        # Exact round-half-away-from-zero Q6 multiply by 0.5 across all int16 inputs.
        return ("bmi :+", "inc a", "lsr", "bra :++", ":", "cmp #$8000", "ror", ":")
    if val == 12800:
        return ("sta z:qc_tmp", "asl", "clc", "adc z:qc_tmp", "asl", "asl", "asl",
                "clc", "adc z:qc_tmp", "asl", "asl", "asl")
    return None


def _emit_shift(shift):
    if shift == 0:
        return ()
    if shift == 8:
        return ("xba", "and #$FF00")
    return ("asl",) * shift


def _plain(record, field, globals_bytes, statement_code, globals_data=None, writable=(), used_math=None):
    token, a, b, c = record
    op = token // 2
    if op == 1:
        for offset in (a, b, c):
            if offset % 2 or not 0 <= offset <= globals_bytes - 2:
                raise ValueError(f"AI block MUL_F operand escapes the linked VM: ${offset:04X}")
        ops_a = _immutable_exact_mul_ops(a, globals_data, writable)
        if ops_a is not None:
            return (f"lda a:qcg+${b:04X}", *ops_a, f"sta a:qcg+${c:04X}")
        ops_b = _immutable_exact_mul_ops(b, globals_data, writable)
        if ops_b is not None:
            return (f"lda a:qcg+${a:04X}", *ops_b, f"sta a:qcg+${c:04X}")
        if used_math is not None:
            used_math["mul_f"] = True
        return (f"lda a:qcg+${b:04X}", "sta z:qc_rhs", f"lda a:qcg+${a:04X}",
                "jsl QCCfgMulRound", f"sta a:qcg+${c:04X}")
    if op in (3, 4):
        scalar, vec = (a, b) if op == 3 else (b, a)
        if (scalar % 2 or not 0 <= scalar <= globals_bytes - 2
                or vec % 2 or not 0 <= vec <= globals_bytes - 6
                or c % 2 or not 0 <= c <= globals_bytes - 6):
            raise ValueError(f"AI block MUL_V operand escapes the linked VM: ${scalar:04X}, ${vec:04X}, ${c:04X}")
        ops = _immutable_exact_mul_ops(scalar, globals_data, writable)
        if ops is not None and (c == vec or c + 6 <= vec or vec + 6 <= c):
            return tuple(line for word in (0, 2, 4) for line in (
                f"lda a:qcg+${vec + word:04X}", *ops, f"sta a:qcg+${c + word:04X}"))
        if used_math is not None:
            used_math["scale"] = True
        return (f"lda a:qcg+${scalar:04X}", f"ldx #${vec:04X}", f"ldy #${c:04X}",
                "jsl QCCfgScaleVector")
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
