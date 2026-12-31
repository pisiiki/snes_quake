"""Bind straight-line QuakeC vector centers to live WRAM operands."""

VECTOR_BLOCK_LIMIT = 3
VECTOR_BLOCK_BYTES = 320
VECTOR_BLOCK_ROM_RESERVATION = VECTOR_BLOCK_LIMIT * VECTOR_BLOCK_BYTES
VECTOR_BLOCK_LENGTH = 8
VECTOR_CENTER_OPS = (25 * 2, 25 * 2, 7 * 2, 32 * 2)


def _vector_center_proven(rows, globals_bytes):
    first, second, add, store = rows
    if tuple(row[0] for row in rows) != VECTOR_CENTER_OPS:
        return False
    if (first[1] != second[1] or add[1:3] != (first[3], second[3]) or store[1] != add[3]):
        return False
    entity = first[1]
    vectors = (first[3], second[3], add[1], add[2], add[3], store[1], store[2])
    return (entity % 2 == 0 and entity + 2 <= globals_bytes
            and all(offset % 2 == 0 and offset + 6 <= globals_bytes for offset in vectors))


def _keeps_actor_words(rows):
    actors = {rows[0][1], rows[4][1]}
    for token, _, b, c in rows:
        destination = b if token == 32 * 2 else c
        if any(destination <= actor < destination + 6 for actor in actors):
            return False
    return True


def prove_vector_blocks(records, fields, globals_bytes, self_global, entry_indices=()):
    """Recognize two consecutive load/add/store centers with proven field literals."""
    blocks = {}
    next_start = 0
    for index in range(len(records) - VECTOR_BLOCK_LENGTH):
        if index < next_start or records[index][1] != self_global:
            continue
        second = index + 4
        if not all(offset in fields for offset in (index, index + 1, second, second + 1)):
            continue
        end = index + VECTOR_BLOCK_LENGTH
        if not (_vector_center_proven(records[index:second], globals_bytes)
                and _vector_center_proven(records[second:end], globals_bytes)
                and _keeps_actor_words(records[index:end])):
            continue
        blocks[index] = tuple((token // 2, a, fields.get(offset, b), c)
                              for offset, (token, a, b, c) in enumerate(records[index:end], index))
        next_start = end
    if len(blocks) > VECTOR_BLOCK_LIMIT:
        # An entry block runs on every invocation, even when the caller
        # returns early. Keep source order as the tie-break and ROM order.
        ranked = sorted(blocks, key=lambda i: i not in entry_indices)
        return {i: blocks[i] for i in sorted(ranked[:VECTOR_BLOCK_LIMIT])}
    return blocks


# Exact global operand byte widths (a, b, c) per QuakeC opcode; 0 = unused/non-global.
_OPERAND_WIDTHS = {
    0: (6, 0, 0),    # DONE
    2: (6, 6, 2),    # MUL_V
    3: (2, 6, 6),    # MUL_FV
    4: (6, 2, 6),    # MUL_VF
    7: (6, 6, 6),    # ADD_V
    9: (6, 6, 6),    # SUB_V
    11: (6, 6, 2),   # EQ_V
    16: (6, 6, 2),   # NE_V
    25: (2, 2, 6),   # LOAD_V
    32: (6, 6, 0),   # STORE_V
    38: (6, 2, 0),   # STOREP_V
    43: (6, 0, 0),   # RETURN
    45: (6, 0, 2),   # NOT_V
}
_SCALAR_OPS = frozenset({
    1, 5, 6, 8, 10, 12, 13, 14, 15, 17, 18, 19, 20, 21, 22, 23, 24,
    26, 27, 28, 29, 30, 31, 33, 34, 35, 36, 37, 39, 40, 41, 42,
    44, 46, 47, 48, 60, 62, 63, 64, 65,
})


def _overlaps(a_start, a_len, b_start, b_len):
    return a_start < b_start + b_len and b_start < a_start + a_len


def _block_temps_dead(records, start, ops, entry_indices):
    """Return True iff the block's six temp vectors are unread outside [start, start+8)."""
    end = start + len(ops)
    if any(start < entry < end for entry in entry_indices):
        return False
    temps = tuple(ops[i][3] for i in (0, 1, 2, 4, 5, 6))
    dests = (ops[3][2], ops[7][2])
    if any(_overlaps(t, 6, d, 6) for t in temps for d in dests):
        return False
    for idx, (raw_op, a, b, c) in enumerate(records):
        if raw_op == 0xFFFF or raw_op % 2:
            continue
        op = raw_op // 2
        if op == 61:
            if a % 8 or start < (a // 8) < end:
                return False
            continue
        if op in (49, 50):
            if b % 8 or start < (b // 8) < end:
                return False
            if start <= idx < end:
                continue
            if any(_overlaps(a, 2, t, 6) for t in temps):
                return False
            continue
        if start <= idx < end:
            continue
        if 51 <= op <= 59:
            if any(_overlaps(a, 2, t, 6) for t in temps):
                return False
            continue
        widths = _OPERAND_WIDTHS.get(op)
        if widths is None:
            widths = (2, 2, 2) if op in _SCALAR_OPS else (6, 6, 6)
        for operand, width in zip((a, b, c), widths):
            if width and operand and any(_overlaps(operand, width, t, 6) for t in temps):
                return False
    return True


def prove_vector_block_dead_temps(records, blocks, entry_indices=()):
    """Return the subset of proven blocks whose temp vector globals are dead outside the block."""
    return frozenset(
        start for start, ops in blocks.items()
        if _block_temps_dead(records, start, ops, entry_indices)
    )


def render_vector_blocks(blocks, self_global, dead_blocks=()):
    """Emit an entry guard and in-order native instructions for each statement."""
    dead = set(dead_blocks)
    lines = []
    for start, operations in blocks.items():
        entry = f"QCVectorBlock{start}"
        following_pc = (start + len(operations)) * 8
        first_actor, second_actor = operations[0][1], operations[4][1]
        first_field = max(operations[0][2], operations[1][2])
        second_field = max(operations[4][2], operations[5][2])
        dead_suffix = ", 1" if start in dead else ""
        lines.append(f"{entry}:")
        lines.append(
            f"        QC_VECTOR_BLOCK_GUARD ${following_pc:04X}, ${first_actor:04X}, "
            f"${first_field:04X}, ${second_actor:04X}, ${second_field:04X}"
        )
        for op, a, b, c in operations:
            if op == 25:
                lines.append(f"        QC_VECTOR_BLOCK_LOAD ${a:04X}, ${b:04X}, ${c:04X}, {int(a == self_global)}")
            elif op == 7:
                lines.append(f"        QC_VECTOR_BLOCK_ADD ${a:04X}, ${b:04X}, ${c:04X}")
            else:
                lines.append(f"        QC_VECTOR_BLOCK_STORE ${a:04X}, ${b:04X}{dead_suffix}")
        lines.extend((
            f"        QC_VECTOR_BLOCK_FINISH ${a:04X}, ${b:04X}",
            f'        .assert * - {entry} <= {VECTOR_BLOCK_BYTES}, error, "Linked vector block exceeds its ROM budget"',
            f'        .assert ^{entry} = ^QuakeCDispatch, lderror, "Linked vector block escaped the VM bank"',
        ))
    return ("\n".join(lines) + "\n").encode("ascii")
