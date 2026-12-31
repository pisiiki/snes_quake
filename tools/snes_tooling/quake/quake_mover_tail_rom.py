"""Pack the E1M1 mover tail from its generated native walk hull."""

from struct import Struct, unpack_from


HEADER = Struct("<4sBB5H")
NODE = Struct("<BBHHH")
MOVING_PLANE = Struct("<HhBB")
OBLIQUE_PLANE = Struct("<hhiBB")
RANK_BYTES = 120
UNTRANSLATED = 255
INLINE_MOVERS = (44, 46, 48)
EXIT_SLOTS = (0, 1, 13, 14, 15, 16)

GSU_SEGMENT = "GSU_FX3_MOVER_TAIL"
CPU_SEGMENT = "BSP_CPU_FX3_MOVER_TAIL"
ROM_START = 0x2F2516
KERNEL_START = 0x2F2E40
ROM_END = 0x2F3771
CPU_BYTES = 1024


def delta_offset(slot):
    return RANK_BYTES + 2 * slot


def moving_descriptor(payload, planes, token):
    kind, owner = token >> 13, token & 6
    at = planes + (token & 0x1FF8)
    slot, axis_bytes, distance = unpack_from("<HHi", payload, at)
    axis = (0, 1, 2, 2, 0)[kind - 3]
    source = UNTRANSLATED
    if owner == 6:
        if axis_bytes not in (0, 2, 4):
            raise ValueError("unexpected inline mover axis")
        axis = axis_bytes // 2
        source = delta_offset(4 + INLINE_MOVERS.index(slot))
    elif kind in (6, 7):
        source = delta_offset(kind - 6)
    elif owner in (2, 4) and kind == 4:
        source = delta_offset(owner // 2 + 1)
    return MOVING_PLANE.pack(token, distance, source, axis)


def oblique_descriptor(payload, planes, token, selector, selector_base):
    kind, owner = token >> 13, token & 6
    offset = token & 0x1FF8
    a, b, distance = unpack_from("<hhi", payload, planes + offset)
    delta, multiplier = UNTRANSLATED, 0
    if owner == 6:
        if offset < selector_base:
            raise ValueError("oblique exit plane precedes its selector table")
        select = payload[selector + (offset - selector_base) // 8]
        if select >= 128:
            raise ValueError("unexpected oblique exit selector")
        delta = delta_offset(7 + EXIT_SLOTS.index(select // 4))
        multiplier = (1, 2, 3, 3)[select & 3]
    elif owner in (2, 4) and kind in (0, 2):
        delta = delta_offset(owner // 2 + 1)
        multiplier = 3 if kind == 0 else 2
    return OBLIQUE_PLANE.pack(a, b, distance, delta, multiplier)


def pack_hull(payload, root, planes, selector_offset, selector_base):
    rows = {}
    pending = [root]
    while pending:
        node = pending.pop()
        if node in rows or node in (0xFFFE, 0xFFFF):
            continue
        if node % 8 or not 0 <= node < planes:
            raise ValueError(f"invalid packed mover node ${node:04x}")
        tag, front, back, parameter = unpack_from("<4H", payload, node)
        # The CPU cache slot is local to the native walker. The GSU
        # consumes the same plane references through its own descriptors.
        if 0xC000 <= tag < 0xC100:
            if tag & 0xC1:
                raise ValueError("invalid moving axial cache offset")
            tag = 0xC000
        rows[node] = (tag, front, back, parameter)
        pending.extend((front, back))
    guards = [row[3] for row in rows.values() if row[0] == 0xFFF8]
    if rows[root][0] != 0xC000 or not 0 < len(rows) < 252 or len(guards) != 1:
        raise ValueError("unsupported live mover graph or guarded exit")
    nodes = [root, *sorted(rows.keys() - {root})]
    index = {head: slot for slot, head in enumerate(nodes)} | {0xFFFE: 254, 0xFFFF: 255}
    moving = sorted({aux for tag, _, _, aux in rows.values() if tag == 0xC000})
    oblique = sorted({tag for tag, _, _, _ in rows.values() if tag < 0x6000})
    moving_at = HEADER.size + len(nodes) * NODE.size
    oblique_at = moving_at + len(moving) * MOVING_PLANE.size
    end = oblique_at + len(oblique) * OBLIQUE_PLANE.size
    descriptors = {
        tag: moving_at + i * MOVING_PLANE.size for i, tag in enumerate(moving)
    }
    descriptors.update(
        {tag: oblique_at + i * OBLIQUE_PLANE.size for i, tag in enumerate(oblique)}
    )
    body = bytearray(
        HEADER.pack(b"Q4MT", 1, len(nodes), 0, HEADER.size, moving_at, oblique_at, end)
    )
    for head in nodes:
        tag, front, back, parameter = rows[head]
        if tag == 0xC000:
            parameter = descriptors[parameter]
        elif tag < 0x6000:
            parameter = descriptors[tag]
        body.extend(NODE.pack(index[front], index[back], tag, parameter, head))
    for token in moving:
        body.extend(moving_descriptor(payload, planes, token))
    for token in oblique:
        body.extend(
            oblique_descriptor(
                payload, planes, token, planes + selector_offset, selector_base
            )
        )
    if len(body) != end or len(body) > KERNEL_START - ROM_START:
        raise ValueError("packed mover graph exceeds its ROM reservation")
    return bytes(body), guards[0]
