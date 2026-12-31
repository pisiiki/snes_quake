"""Compile verified stock QuakeC AI blocks into upper-bank S-CPU code."""

from struct import unpack_from

ROM_BYTES = 8928
SEGMENT = "BSP_CPU_QUAKEC_AI_BLOCKS"

# Source statement identities from the untouched shareware program. The
# compiler checks the packed opcodes and operands before installing an entry.
BLOCKS = {
    373: (27, 25, 25, 9),
    486: (32, 32, 32, 32),
    761: (32, 32, 32, 32),
    777: (25, 25, 9),
    1003: (27, 13, 50),
    1007: (24, 66, 50),
    1011: (24, 66, 50),
    1083: (31, 26, 12, 50),
    1228: (31, 27, 24, 20, 50),
    1252: (30, 6, 37, 27),
    1263: (24, 22, 62, 50),
    1278: (27, 25, 25, 9),
    1285: (24, 10, 50),
    1290: (24, 10, 50),
    1298: (24, 10, 50),
    3609: (9, 32, 24, 50),
    3660: (7, 32, 32),
    3664: (7, 32, 32, 32),
    16045: (24, 24, 6, 27, 24, 27, 24, 6, 27, 24),
    16060: (24, 24, 6, 27, 24, 27, 24, 6, 27, 24),
    16075: (27, 25, 25, 9, 32, 31),
}

RANGE_FIRST = 738
RANGE_TESTS = ((0x1174, 0x03A8, 0x0126),
               (0x1176, 0x03AA, 0x0128),
               (0x1178, 0x03AC, 0x012A))
CASTLE_RANGE_TESTS = ((0x11F8, 0x0508, 0x010C),
                      (0x11FA, 0x050A, 0x010E),
                      (0x11FC, 0x050C, 0x0110))

VISIBLE_FIRST = 761
VISIBLE_SIGNATURE = (
    (0x40, 0x03B0, 0x0008, 0), (0x40, 0x03B6, 0x000E, 0),
    (0x40, 0x00FC, 0x0014, 0), (0x40, 0x0038, 0x001A, 0),
    (0x6E, 0x01F0, 0, 0), (0x7C, 0x006C, 0x006E, 0x03E0),
    (0x64, 0x03E0, 0x07B0, 0), (0xFFFF, 0x0300, 0, 0),
    (0x14, 0x005C, 0x00FC, 0x03E2), (0x64, 0x03E2, 0x07C8, 0),
    (0x56, 0x00FC, 0, 0), (0x56, 0x00FA, 0, 0),
)


def prove_visible_tail(records, source, literal_calls, indexed, *, allow_relocated=False):
    """Check both branch targets, both return operands and the traceline call."""
    by_source = {statement: int(offset) // 8 for offset, statement in source.items()}
    start = by_source.get(VISIBLE_FIRST)
    size = len(VISIBLE_SIGNATURE)
    if start is None or any(by_source.get(VISIBLE_FIRST + i) != start + i for i in range(size)):
        if allow_relocated:
            return None
        raise ValueError("stock visible continuation or its traceline descriptor changed")
    descriptor = literal_calls.get(start + 4)
    if descriptor is None or unpack_from("<H", indexed, descriptor)[0] != 0xFFF0:
        if allow_relocated:
            return None
        raise ValueError("stock visible continuation or its traceline descriptor changed")
    window = records[start:start + size]
    if not allow_relocated:
        if window != VISIBLE_SIGNATURE or start * 8 != 0x0770:
            raise ValueError("stock visible continuation or its traceline descriptor changed")
        return start, descriptor, {
            "inopen": 0x006C, "inwater": 0x006E, "tmp_or": 0x03E0,
            "trace_frac": 0x005C, "one": 0x00FC, "tmp_eq": 0x03E2, "zero": 0x00FA,
        }
    # Match relocated 12-statement visible() tail by exact opcode and control-flow structure.
    if ([row[0] for row in window] != [0x40, 0x40, 0x40, 0x40, 0x6E, 0x7C, 0x64, 0xFFFF, 0x14, 0x64, 0x56, 0x56]
            or [row[2] for row in window[:4]] != [0x0008, 0x000E, 0x0014, 0x001A]):
        return None
    inopen, inwater, tmp_or = window[5][1:]
    if window[6][1] != tmp_or or window[6][2] != 8 * (start + 8):
        return None
    trace_frac, one_g, tmp_eq = window[8][1:]
    if (window[9][1] != tmp_eq or window[9][2] != 8 * (start + 11)
            or window[10][1] != one_g):
        return None
    zero_g = window[11][1]
    return start, descriptor, {
        "inopen": inopen, "inwater": inwater, "tmp_or": tmp_or,
        "trace_frac": trace_frac, "one": one_g, "tmp_eq": tmp_eq, "zero": zero_g,
    }


def _render_visible_tail(start, descriptor, params):
    # The existing argument stores are already charged. Let the linked VM
    # handle each short-budget path and the unrecorded branch with its own PC.
    call_pc = 8 * (start + 5)
    unrec_pc = 8 * (start + 7)
    ret_one_pc = 8 * (start + 11)
    ret_zero_pc = 8 * (start + 12)
    return (
        "QCVisibleTail:", "lda z:qc_budget", "cmp #2", "bcc @Interpret",
        "dec z:qc_budget", f"lda #${call_pc:04X}", "sta z:qc_pc", "pha", f"ldx #${descriptor:04X}",
        "jsr QuakeCInvokeDescriptor", "pla", "sta z:qc_pc", "lda a:.loword(quakec_fault)",
        "bne @Fault", "lda z:qc_budget", "cmp #6", "bcc @Interpret",
        f"lda #${params['tmp_or']:04X}", "sta z:qc_c", f"lda a:qcg+${params['inopen']:04X}", "beq @Fraction",
        f"lda a:qcg+${params['inwater']:04X}", "beq @Fraction", "lda #$0040", f"sta a:qcg+${params['tmp_or']:04X}",
        "lda z:qc_budget", "sec", "sbc #2", "sta z:qc_budget",
        f"lda #${unrec_pc:04X}", "jmp QuakeCDispatchTarget",
        "@Fraction:", f"stz a:qcg+${params['tmp_or']:04X}", f"lda #${params['tmp_eq']:04X}", "sta z:qc_c",
        f"lda a:qcg+${params['trace_frac']:04X}", f"cmp a:qcg+${params['one']:04X}", "beq @Visible",
        f"stz a:qcg+${params['tmp_eq']:04X}", f"ldx #${params['zero']:04X}", f"ldy #${ret_zero_pc:04X}", "bra @Return",
        "@Visible:", "lda #$0040", f"sta a:qcg+${params['tmp_eq']:04X}", f"ldx #${params['one']:04X}", f"ldy #${ret_one_pc:04X}",
        "@Return:", "sty z:qc_pc", "lda z:qc_budget", "sec", "sbc #5", "sta z:qc_budget",
        "jmp QCOpReturnCopy", "@Interpret:", "jmp QuakeCDispatch", "@Fault:", "rts",
        "QCVisibleTailEnd:",
    )


def linked_ai_blocks(records, source, fields, globals_bytes, reserved=(), *, allow_missing=False):
    by_source = {statement: int(offset) // 8 for offset, statement in source.items()}
    occupied = set(reserved)
    blocks = {}
    for statement, opcodes in BLOCKS.items():
        if statement not in by_source:
            if allow_missing:
                continue
            raise ValueError(f"missing stock AI block at statement {statement}")
        start = by_source[statement]
        block = records[start:start + len(opcodes)]
        if (tuple(row[0] for row in block) != tuple(op * 2 for op in opcodes)
                or any(by_source.get(statement + i) != start + i for i in range(len(opcodes)))):
            raise ValueError(f"stock AI block changed at statement {statement}")
        indices = range(start, start + len(block))
        if not occupied.isdisjoint(indices):
            raise ValueError(f"stock AI block overlaps a linked fast path at statement {statement}")
        if any(op in (49, 50) for op in opcodes[:-1]):
            raise ValueError(f"nonterminal branch in stock AI block at statement {statement}")
        occupied.update(indices)
        blocks[start] = tuple(
            statement_code(token // 2, a, b, c, fields.get(index), globals_bytes)
            for index, (token, a, b, c) in enumerate(block, start)
        )
    return blocks


def statement_code(op, a, b, c, field, globals_bytes):
    # Use the same sequential word stores as the interpreter, including
    # overlaps between operand and destination vectors.
    def global_at(offset, width=2):
        if offset % 2 or not 0 <= offset <= globals_bytes - width:
            raise ValueError(f"AI block global operand escapes the linked VM: ${offset:04X}")
        return f"a:qcg+${offset:04X}"

    if op in (31, 32, 33, 34, 35, 36):
        width = 6 if op == 32 else 2
        global_at(a, width)
        global_at(b, width)
        return tuple(line for word in range(0, width, 2) for line in (
            f"lda {global_at(a + word)}", f"sta {global_at(b + word)}"))
    if op in (24, 25, 26, 27, 28, 29):
        width = 6 if op == 25 else 2
        global_at(c, width)
        if field is None or field % 2 or not 0 <= field <= 512 - width:
            raise ValueError("AI block literal field lies outside its edict")
        operand = f"#${field:04X}"
        return (f"lda {global_at(a)}", "clc", f"adc {operand}", "tax", *(
            line for word in range(0, width, 2) for line in (
                f"lda a:qce+{word},x", f"sta {global_at(c + word)}")))
    if op == 30:
        if field is None or field % 2 or not 0 <= field < 512:
            raise ValueError("AI block address field lies outside its edict")
        return (f"lda {global_at(a)}", "clc", f"adc #${field:04X}", f"sta {global_at(c)}")
    if op in (37, 39, 40, 41, 42):
        return (f"ldy {global_at(b)}", f"lda {global_at(a)}", "sta a:qce,y")
    if op in (6, 7, 8, 9):
        width = 2 if op in (6, 8) else 6
        for offset in (a, b, c):
            global_at(offset, width)
        carry, code = ("sec", "sbc") if op in (8, 9) else ("clc", "adc")
        return tuple(line for word in range(0, width, 2) for line in (
            f"lda {global_at(a + word)}", carry, f"{code} {global_at(b + word)}",
            f"sta {global_at(c + word)}"))
    if op == 66:  # Packed stock spawnflags is a raw bitmap, not Q6.
        return (f"lda {global_at(a)}", f"and {global_at(b)}", f"sta {global_at(c)}")
    if op in (49, 50):
        if b % 8:
            raise ValueError("unaligned stock AI branch target")
        skip = "beq" if op == 49 else "bne"
        return (f"lda {global_at(a)}", f"{skip} :+", f"lda #${b:04X}",
                "jml QuakeCDispatchTarget", ":")
    lhs, rhs, result = global_at(a), global_at(b), global_at(c)
    if op in (10, 12, 13, 14):
        compare = (f"lda {lhs}", f"cmp {rhs}", "beq :+")
    elif op in (15, 17, 18, 19):
        compare = (f"lda {lhs}", f"cmp {rhs}", "bne :+")
    elif op in (20, 22):
        # Correct the subtract's sign if it overflowed. Test equality
        # first for <= because correcting the sign can synthesize zero.
        compare = (f"lda {lhs}", "sec", f"sbc {rhs}",
                   *(("beq :++",) if op == 20 else ()),
                   "bvc :+", "eor #$8000", ":", "bmi :+")
    elif op == 21:
        compare = (f"lda {lhs}", "sec", f"sbc {rhs}", "bvc :+", "eor #$8000", ":", "bpl :+")
    elif op == 62:
        compare = (f"lda {lhs}", "beq :++", f"lda {rhs}", "bne :+")
    elif op == 63:
        compare = (f"lda {lhs}", "bne :+", f"lda {rhs}", "bne :+")
    else:
        raise ValueError(f"unsupported compiled AI opcode {op}")
    if op == 62:
        return (*compare, "bra :++", ":", "lda #$0040", "bra :++",
                ":", "lda #$0000", ":", f"sta {result}")
    return (*compare, "lda #$0000", "bra :++", ":", "lda #$0040", ":", f"sta {result}")


def _guard_budget(minimum, fallback):
    return ("lda z:qc_budget", f"cmp #{minimum}", "bcs :+", f"jml {fallback}", ":")


def linked_range_bodies(records, source, globals_bytes, vector_calls):
    """Preserve the vlen call and compile the branch-and-return suffix."""
    offsets = {statement: int(offset) // 8 for offset, statement in source.items()}
    start = offsets.get(RANGE_FIRST)
    if start is None:
        raise ValueError("missing stock range entry")
    tail = start + 4
    expected = [(9, 0x036E, 0x0374, 0x03A0), (32, 0x03A0, 8, 0),
                (52, 0x01E8, 0, 0), (31, 2, 0x037A, 0)]
    for index, (bound, result, value) in enumerate(RANGE_TESTS):
        next_test = (tail + 3 * (index + 1)) * 8
        expected.extend(((22, 0x037A, bound, result), (50, result, next_test, 0),
                         (43, value, 0, 0)))
    expected.append((43, 0x012C, 0, 0))
    end = start + len(expected)
    signature = tuple((op * 2, a, b, c) for op, a, b, c in expected)
    if (records[start:end] != signature or start + 2 not in vector_calls
            or any(offsets.get(RANGE_FIRST + i) != start + i for i in range(len(expected)))
            or globals_bytes < 0x117A):
        raise ValueError("stock range suffix or linked vlen call changed")

    # Enter the existing STORE_V+CALL1 at the same point as the interpreter,
    # with the store charged and the call still pending.
    sub = (*_guard_budget(2, "QCLinkedOp9"), "ldy #$0374", "sty z:qc_b",
           "ldy #$03A0", "sty z:qc_c", *statement_code(*expected[0], None, globals_bytes),
           "dec z:qc_budget", f"ldx #${8 * (start + 1):04X}",
           f"lda #${8 * (start + 2):04X}", "sta z:qc_pc", "jml QCStoreVectorParm0CallDescriptor")
    comparisons = list(_guard_budget(2 * len(RANGE_TESTS) + 1, "QCIfNotLess"))
    for index, (bound, result, value) in enumerate(RANGE_TESTS):
        following = 8 * (tail + 3 * (index + 1))
        comparisons.extend((f"ldy #${result:04X}", "sty z:qc_c",
                            "lda a:qcg+$037A", "sec", f"sbc a:qcg+${bound:04X}",
                            "bvc :+", "eor #$8000", ":", "bpl :+",
                            "lda #$0040", f"sta a:qcg+${result:04X}",
                            *_range_return(value, following, 2 * (index + 1)),
                            ":", f"stz a:qcg+${result:04X}"))
    comparisons.extend(_range_return(0x012C, 8 * end, 2 * len(RANGE_TESTS)))
    return {start: ("QCLinkedOp9", sub), tail: ("QCIfNotLess", comparisons)}, range(tail, end)


def _range_return(value, following, charge):
    # Return through the existing near RTS with the original 3-word copy.
    return ("lda z:qc_budget", "sec", f"sbc #{charge}", "sta z:qc_budget",
            f"lda #${following:04X}", "sta z:qc_pc", f"lda #${value:04X}", "tax",
            "jml QCOpReturnCopy")


def prove_squared_range(records, source, functions, globals_data, writable, literal_calls, indexed,
                        *, frame=0x036C, tests=RANGE_TESTS):
    """Prove the discarded length stays within the restored range frame."""
    by_source = {statement: int(offset) // 8 for offset, statement in source.items()}
    first = by_source.get(730)
    if first is None or any(by_source.get(730 + i) != first + i for i in range(22)):
        return None
    end = first + 22
    begin_pc, end_pc = 8 * first, 8 * end
    frames = {row[:6] for row in functions if begin_pc <= row[0] < end_pc}
    if frames != {(first * 8, frame, 16, 1, 0, 2)}:
        return None
    if first == 0 or records[first - 1][0] not in (0, 86, 122, 0xFFFF):
        return None
    for index, (token, a, b, _) in enumerate(records):
        if first <= index < end or token not in (98, 100, 122):
            continue
        target = a if token == 122 else b
        if begin_pc <= target < end_pc:
            return None
    call = by_source[740]
    descriptor = literal_calls.get(call)
    if descriptor is None or indexed[descriptor:descriptor+2] != b"\xf4\xff":
        return None
    thresholds = [bound for bound, _, _ in tests]
    if any(bound in writable or bound + 2 > len(globals_data) for bound in thresholds):
        return None
    bounds = tuple(unpack_from("<h", globals_data, bound)[0] for bound in thresholds)
    if not all(0 < bound < 0x2000 for bound in bounds):
        return None
    return call, bounds


def prove_castle_range(records, source, functions, globals_data, writable, literal_calls, indexed, vector_calls):
    """Only replace the castle's vlen and its exact conditional return sequence."""
    by_source = {statement: int(offset) // 8 for offset, statement in source.items()}
    first = by_source.get(730)
    if first is None or any(by_source.get(730 + i) != first + i for i in range(22)):
        return None
    begin_pc, end_pc = 8 * first, 8 * (first + 22)
    frames = [row[:6] for row in functions if begin_pc <= row[0] < end_pc]
    if len(frames) != 1 or frames[0][0] != begin_pc or frames[0][2:] != (16, 1, 0, 2):
        return None
    frame = frames[0][1]
    call = by_source[740]
    if call not in vector_calls or call < 2 or call + 12 > len(records):
        return None
    window = records[call - 2 : call + 12]
    # Verify SUB_V -> STORE_V(PARM0) -> CALL1(vlen) -> STORE_F(RETURN -> len_local) -> 3x(LT, IFNOT, RETURN) -> RETURN.
    if (window[0][0] != 18 or window[1] != (64, window[0][3], 8, 0)
            or window[2][0] != 104 or window[2][2:] != (0, 0)
            or window[3][0] != 62 or window[3][1] != 2 or window[3][3] != 0):
        return None
    len_local = window[3][2]
    if not frame <= len_local < frame + 16:
        return None
    tests = []
    for i in range(1, 4):
        lt_row, ifnot_row, ret_row = window[3 * i + 1 : 3 * i + 4]
        if (lt_row[0] != 44 or lt_row[1] != len_local
                or ifnot_row != (100, lt_row[3], 8 * (call + 2 + 3 * i), 0)
                or ret_row[0] != 86 or ret_row[2:] != (0, 0)):
            return None
        tests.append((lt_row[2], lt_row[3], ret_row[1]))
    far_row = window[13]
    if far_row[0] != 86 or far_row[2:] != (0, 0):
        return None
    far_val = far_row[1]
    tests = tuple(tests)
    if any(off % 2 or off + 2 > len(globals_data)
           for t in tests for off in t) or far_val % 2 or far_val + 2 > len(globals_data):
        return None
    proof = prove_squared_range(records, source, functions, globals_data, writable, literal_calls, indexed,
                                frame=frame, tests=tests)
    if not proof:
        return None
    # Nonrecursive frame elision can leave locals in place after return.
    # Reject any other reference to the discarded scalar length.
    if any(len_local in row[1:] for row in records[:call - 2] + records[call + 12:]):
        return None
    return proof[0], proof[1], tests, far_val


def castle_range_entry(records, proof, globals_bytes):
    """Fold SUB_V and STORE_V into a proved Castle vlen call."""
    call = proof[0]
    op, a, b, c = records[call - 2]
    # The interleaved argument stores must not overwrite an operand or result.
    if (op != 18 or records[call - 1] != (64, c, 8, 0)
            or any(t % 2 or not 14 <= t <= globals_bytes - 6 for t in (a, b, c))):
        return {}
    # Dispatch charged SUB_V. Leave STORE_V and CALL1 independently enterable
    # and keep the original exhaustion point when either charge would fail.
    body = [*_guard_budget(3, "QCLinkedOp9"), "sbc #2", "sta z:qc_budget",
            f"ldy #${b:04X}", "sty z:qc_b", f"ldy #${c:04X}", "sty z:qc_c"]
    for i in (0, 2, 4):
        body.extend((f"lda a:qcg+${a+i:04X}", "sec", f"sbc a:qcg+${b+i:04X}",
                     f"sta a:qcg+${c+i:04X}", f"sta a:qcg+{8+i}"))
    body.extend((f"ldx #${8*call:04X}", f"lda #${8*(call+1):04X}", "sta z:qc_pc",
                 "jml QCRangeSquaredLength"))
    return {call - 2: ("QCLinkedOp9", tuple(body))}


def render_castle_range(proof):
    call, bounds, tests, far_val = proof
    body = _render_squared_range(call, bounds, tests=tests, far=far_val)
    return ''.join(f"{line}\n" if line.endswith(':') else f"        {line}\n" for line in body).encode('ascii')


def _render_squared_range(call, bounds, *, tests=RANGE_TESTS, far=0x012C, axis_gate=False):
    # CALL and the argument copy already ran their budget checks. The skipped
    # STORE_F targets the saved local frame. RETURN overwrites all ABI words.
    body = ["lda z:qc_budget", "cmp #9", "bcc @Original",
            "lda a:qcg+QC_GLOBAL_SELF", ".ifdef QC_EXPLOBOX",
            "cmp #QC_EXPLOBOX", "beq @Original", ".endif",
            "cmp #QC_GRUNT", "bcc @Original", "cmp #QC_GRUNT_DROP", "bcc @Squared",
            "@Original:", "jml QCOpCallDescriptorStore", "@Squared:"]
    if axis_gate:
        # All proved tests are strict. One large component already fails them
        # all. Otherwise every magnitude fits the unshifted square kernel.
        limit = max(bounds)
        body.extend((".if (.defined(PLAYABLE_E1M1_TRACE_LAYOUT) || .defined(PLAYABLE_E1M2_OBLIQUE_OPT)) && .defined(PLAYABLE_MAP_ID)",
                     "QCRangeFastPath:"))
        for offset in (0, 2, 4):
            body.extend((f"lda a:qcg+{8 + offset}", "bpl :+", "eor #$ffff", "inc", ":",
                         f"cmp #${limit:04X}", "bcs @Outside", f"sta a:gr_vector+{offset}"))
        body.extend(("jsl GruntSquareAllThreeFitted", "bra :+", "@Outside:", "jmp @Far", ":", ".else"))
    body.extend(("jsl GruntRangeSquareSum", "bcc :+", "jmp @Far", ":"))
    if axis_gate:
        body.append(".endif")
    tail = call + 2
    for index, (bound, (_, result, value)) in enumerate(zip(bounds, tests, strict=True)):
        square = bound * bound
        following = 8 * (tail + 3 * (index + 1))
        body.extend(("lda a:gr_sum_hi", f"cmp #${square >> 16:04X}", "bcc :+", "bne :++",
                     "lda a:gr_sum_lo", f"cmp #${square & 0xFFFF:04X}", "bcs :++",
                     ":", f"ldy #${result:04X}", "sty z:qc_c", "lda #$0040", f"sta a:qcg+${result:04X}",
                     *_range_return(value, following, 2 + 2 * (index + 1)),
                     ":", f"stz a:qcg+${result:04X}"))
    body.extend(("bra @ReturnFar", "@Far:"))
    body.extend(f"stz a:qcg+${result:04X}" for _, result, _ in tests)
    body.extend(("@ReturnFar:", f"ldy #${tests[-1][1]:04X}", "sty z:qc_c",
                 *_range_return(far, 8 * (tail + 10), 8)))
    return body


def render_ai_blocks(blocks, fallbacks, special_bodies=None, squared_range=None, visible_tail=None, cfg=((), ())):
    special_bodies = special_bodies or {}
    near, body = [], []
    for start, fallback in fallbacks.items():
        entry = f"QCAIBlock{start}"
        near.extend((f"{entry}:", f"        jml     {entry}Body",
                     f'.assert ^{entry} = ^QuakeCDispatch, lderror, "AI entry left the VM bank"'))
        body.append(f"{entry}Body:")
        if start in special_bodies:
            original, instructions = special_bodies[start]
            if fallback != original:
                raise ValueError(f"stock range handler changed at linked record {start}")
        else:
            dispatch = "QCVisibleTail" if visible_tail and start == visible_tail[0] else "QuakeCDispatchTarget"
            instructions = _render_linear_body(start, blocks[start], fallback, dispatch)
        body.extend(line if line == ":" else "        " + line for line in instructions)
    if visible_tail:
        near.extend(line if line.endswith(":") else "        " + line
                    for line in _render_visible_tail(*visible_tail))
    if squared_range is not None:
        body.append("QCRangeSquaredLength:")
        if len(squared_range) == 4:
            call, bounds, tests, far_val = squared_range
            range_body = _render_squared_range(call, bounds, tests=tests, far=far_val, axis_gate=True)
        else:
            range_body = _render_squared_range(*squared_range, axis_gate=True)
        body.extend(line if line.endswith(":") else "        " + line
                    for line in range_body)
    near.extend(cfg[0])
    body.extend(cfg[1])
    body.extend((f'.assert * - QCAIBlocksStart <= {ROM_BYTES}, error, "AI blocks exceed their ROM reservation"',))
    return ("\n".join(near) + "\n").encode("ascii"), ("\n".join(body) + "\n").encode("ascii")


def _render_linear_body(start, operations, fallback, dispatch="QuakeCDispatchTarget"):
    following_pc = f"lda #${8 * (start + len(operations)):04X}"
    instructions = [*_guard_budget(len(operations) + 1, fallback),
                    f"sbc #{len(operations) - 1}", "sta z:qc_budget"]
    for statement in operations[:-1]:
        instructions.extend(statement)
    last = operations[-1]
    has_taken_edge = "jml QuakeCDispatchTarget" in last
    if has_taken_edge:
        instructions.extend((following_pc, "sta z:qc_pc"))
    instructions.extend((*last, following_pc))
    if not has_taken_edge:
        instructions.append("sta z:qc_pc")
    return (*instructions, f"jml {dispatch}")
