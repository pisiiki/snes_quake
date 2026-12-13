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


def prove_vector_blocks(records, fields, globals_bytes, self_global):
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
        if len(blocks) == VECTOR_BLOCK_LIMIT:
            break
    return blocks


def render_vector_blocks(blocks, self_global):
    """Emit an entry guard and in-order native instructions for each statement."""
    lines = []
    for start, operations in blocks.items():
        entry = f"QCVectorBlock{start}"
        following_pc = (start + len(operations)) * 8
        first_actor, second_actor = operations[0][1], operations[4][1]
        first_field = max(operations[0][2], operations[1][2])
        second_field = max(operations[4][2], operations[5][2])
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
                lines.append(f"        QC_VECTOR_BLOCK_STORE ${a:04X}, ${b:04X}")
        lines.extend((
            f"        QC_VECTOR_BLOCK_FINISH ${a:04X}, ${b:04X}",
            f'        .assert * - {entry} <= {VECTOR_BLOCK_BYTES}, error, "Linked vector block exceeds its ROM budget"',
            f'        .assert ^{entry} = ^QuakeCDispatch, lderror, "Linked vector block escaped the VM bank"',
        ))
    return ("\n".join(lines) + "\n").encode("ascii")
