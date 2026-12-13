"""Link native static walking-hull descents without changing the packed hull."""

from collections import Counter, deque
from functools import cache
from struct import iter_unpack, pack, unpack_from


RESUME_CELLS = 560
NATIVE_ENTRY = 0x8000
# E1M1 can use the stock QuakeC interval freed by sharing START and E1M3.
ROM_BUDGET = 14_992
NODE_FIXED_BYTES = 12
SHORT_BRANCH_BYTES = 2
LONG_BRANCH_BYTES = 5
EXIT_BYTES = 5


def build_walk_resume_grid(packed, constants, grid):
    """Retarget immutable resume entries to compiled WalkCompiled dispatch offsets."""
    if len(grid) <= RESUME_CELLS:
        raise ValueError("compiled walk lookup has no resume records")
    entries = list(iter_unpack("<HH", grid[RESUME_CELLS:]))
    if max(grid[:RESUME_CELLS]) >= len(entries):
        raise ValueError("compiled walk cell names a missing resume record")
    ordinary = constants["PLAYABLE_WALK_HULL_ROOT"]
    explobox = constants["PLAYABLE_WALK_HULL_EXPLOBOX_ROOT"]
    coverage = Counter(entries[cell][0] for cell in grid[:RESUME_CELLS])
    starts = tuple(dict.fromkeys((ordinary, explobox, *(node for node, _ in coverage.most_common()))))
    starts = tuple(node for node in starts if axial_node(packed, constants, node))
    if ordinary not in starts or explobox not in starts or len(starts) >= (0xFFFE - NATIVE_ENTRY) // 2:
        raise ValueError("compiled walk requires addressable static roots")
    offsets = {node: NATIVE_ENTRY + 2 * index for index, node in enumerate(starts)}
    records = b"".join(pack("<HH", offsets.get(node, node), debt) for node, debt in entries)
    return grid[:RESUME_CELLS] + records, starts, entries


def compile_walk_resume(packed, constants, grid, budget=ROM_BUDGET):
    """Retarget immutable resume entries to code and preserve exact visit debt."""
    resume_payload, starts, entries = build_walk_resume_grid(packed, constants, grid)
    ordinary = constants["PLAYABLE_WALK_HULL_ROOT"]
    explobox = constants["PLAYABLE_WALK_HULL_EXPLOBOX_ROOT"]
    header = 3 + 2 * len(starts)
    minimum_node = NODE_FIXED_BYTES + 2 * SHORT_BRANCH_BYTES
    if budget < header + len(starts) * minimum_node:
        raise ValueError("compiled walk entries exceed the reserved ROM interval")
    selected = tuple(local_nodes(packed, constants, starts, (budget - header) // minimum_node).items())
    lo, hi = len(starts), len(selected)
    best = None
    while lo <= hi:
        mid = (lo + hi) // 2
        nodes = dict(selected[:mid])
        order, exits = code_order(nodes, starts)
        short, size = branch_layout(nodes, order, exits, header)
        if size <= budget:
            best = (nodes, order, exits, short, size)
            lo = mid + 1
        else:
            hi = mid - 1
    if best is None:
        raise ValueError("compiled walk entries exceed the reserved ROM interval")
    nodes, order, exits, short, size = best
    maximum_debt = max(debt for _, debt in entries) + longest_descent(nodes, starts)
    program = assembly(nodes, starts, ordinary, explobox, maximum_debt, order, exits, short, size)
    return resume_payload, program, size


def axial_node(packed, constants, node):
    if not constants["PLAYABLE_WALK_HULL_AXIS_COLD_END"] <= node < constants["PLAYABLE_WALK_HULL_PLANES"]:
        return None
    if node % 8:
        raise ValueError("compiled walk child is not aligned")
    tag, front, back, threshold = unpack_from("<4H", packed, node)
    kind = tag >> 13
    if not 3 <= kind <= 5 or tag & 7:
        raise ValueError("compiled walk record has a live or unsupported plane")
    return (kind - 3) * 2, threshold, front, back


def local_nodes(packed, constants, starts, limit):
    remaining = deque(starts)
    nodes = {}
    while remaining and len(nodes) < limit:
        node = remaining.popleft()
        if node in nodes:
            continue
        entry = axial_node(packed, constants, node)
        if entry is not None:
            nodes[node] = entry
            remaining.extend(entry[2:])
    return nodes


def code_order(nodes, starts):
    order = {}
    exits = set()
    remaining = list(reversed(starts))
    while remaining:
        node = remaining.pop()
        if node in order or node in exits:
            continue
        if node not in nodes:
            exits.add(node)
            continue
        order[node] = None
        remaining.extend(reversed(nodes[node][2:]))
    return tuple(order), sorted(exits)


def branch_layout(nodes, order, exits, header):
    # A fixed order makes shortening monotonic. Recheck the remaining long
    # branches after each pass because intervening instructions may shrink.
    short = set()
    while True:
        offsets = {}
        branches = {}
        offset = header
        for node in order:
            offsets[node] = offset
            offset += 6  # DEY, LDA immediate, first CMP direct page.
            for index, child in enumerate(nodes[node][2:]):
                key = node, index
                if key not in short:
                    branches[key] = offset, child
                offset += SHORT_BRANCH_BYTES if key in short else LONG_BRANCH_BYTES
                offset += 2 if index == 0 else 4  # Second CMP, or split LDA and RTL.
        for node in exits:
            offsets[node] = offset
            offset += EXIT_BYTES
        fitting = set()
        for key, (address, child) in branches.items():
            destination = offsets[child]
            # A forward target shifts back when this branch itself shrinks.
            branch_bytes = LONG_BRANCH_BYTES if destination > address else SHORT_BRANCH_BYTES
            if -128 <= destination - (address + branch_bytes) <= 127:
                fitting.add(key)
        if not fitting:
            return short, offset
        short.update(fitting)


def longest_descent(nodes, starts):
    pending = set()

    @cache
    def depth(node):
        if node not in nodes:
            return 0
        if node in pending:
            raise ValueError("cycle in compiled static walking hull")
        pending.add(node)
        _, _, front, back = nodes[node]
        result = 1 + max(depth(front), depth(back))
        pending.remove(node)
        return result

    return max(map(depth, starts))


def assembly(nodes, starts, ordinary, explobox, maximum_debt, order, exits, short, size):
    # Original split and terminal code owns w_lo, w_enter and stack behavior.
    # Entries skip the charge for the parent. Only a same-side transition
    # enters at Node_, so an unresolved split still owes its own visit.
    lines = [
        "; Generated from the checked packed Q4 walking hull.",
        f'.assert WALK_MAX_NODES_PER_TRACE > {maximum_debt}, error, "Compiled walk may exhaust visits"',
        '.pushseg',
        '.segment "BSP_CPU_WALK_COMPILED"',
        ".scope WalkCompiled",
        "Dispatch:",
        "        jmp     (.loword(Entries),x)",
        "Entries:",
        *(f"        .word .loword(Body_{node:04X})" for node in starts),
        f"Ordinary = Body_{ordinary:04X}",
        f"Explobox = Body_{explobox:04X}",
    ]
    for node in order:
        axis, threshold, front, back = nodes[node]
        lines.extend((
            f"Node_{node:04X}: dey",
            f"Body_{node:04X}:",
            f"        lda     #${threshold:04X}",
            f"        cmp     w_biased_to_fast+{axis}",
        ))
        lines.extend(transition((node, 0) in short, "bcs", "bcc", front, "Front"))
        lines.append(f"        cmp     w_biased_from_fast+{axis}")
        lines.extend(transition((node, 1) in short, "bcc", "bcs", back, "Back"))
        lines.extend((f"        lda     #${node:04X}", "        rtl"))
    for node in exits:
        lines.extend((f"Node_{node:04X}: dey", f"        lda     #${node:04X}", "        rtl"))
    lines.extend((
        f'.assert * - Dispatch = {size}, error, "Compiled Q4 machine code size changed"',
        ".endscope",
        ".popseg",
    ))
    return ("\n".join(lines) + "\n").encode("ascii")


SHOT_COMPILED_SEGMENT = "BSP_CPU_SHOT_COMPILED"
SHOT_DISPATCH_BYTES = 18


def shot_axial_node(packed, constants, node):
    if not 0 <= node < constants["PLAYABLE_SHOT_HULL_STATIC_Y_END"]:
        return None
    if node % 8:
        raise ValueError("compiled shot child is not aligned")
    tag, front, back, threshold = unpack_from("<4H", packed, node)
    kind = tag >> 13
    if not 3 <= kind <= 5 or tag & 7:
        raise ValueError("compiled shot record has a live or unsupported plane")
    return (kind - 3) * 2, threshold, front, back


def _shot_local_nodes(packed, constants, starts, limit):
    remaining = deque(starts)
    nodes = {}
    while remaining and len(nodes) < limit:
        node = remaining.popleft()
        if node in nodes:
            continue
        entry = shot_axial_node(packed, constants, node)
        if entry is not None:
            nodes[node] = entry
            remaining.extend(entry[2:])
    return nodes


def compile_shot_resume(packed, constants, grid, budget):
    """Compile static axial E1M1 Q3 point-hull descents into native 65816 code."""
    cols = constants["PLAYABLE_SHOT_RESUME_COLUMNS"]
    idx_bytes = constants["PLAYABLE_SHOT_RESUME_INDEX_BYTES"]
    if len(grid) <= idx_bytes:
        raise ValueError("compiled shot lookup has no resume records")
    entries = list(iter_unpack("<HH", grid[idx_bytes:]))
    if max(grid[cols:idx_bytes]) >= len(entries):
        raise ValueError("compiled shot cell names a missing resume record")
    root = constants["PLAYABLE_SHOT_HULL_ROOT"]
    pair_int = constants["PLAYABLE_SHOT_PAIR_INTERVAL_NODE"]
    pair_deep = constants["PLAYABLE_SHOT_PAIR_DEEP_NODE"]
    coverage = Counter(entries[cell][0] for cell in grid[cols:idx_bytes])
    starts = tuple(dict.fromkeys((pair_deep, pair_int, root, *(node for node, _ in coverage.most_common()))))
    starts = tuple(node for node in starts if shot_axial_node(packed, constants, node) is not None)
    if (pair_deep not in starts or pair_int not in starts or root not in starts
            or len(starts) >= (0xFFFE - NATIVE_ENTRY) // 2):
        raise ValueError("compiled shot requires addressable static roots")
    header = SHOT_DISPATCH_BYTES + 2 * len(starts)
    minimum_node = NODE_FIXED_BYTES + 2 * SHORT_BRANCH_BYTES
    if budget < header + len(starts) * minimum_node:
        return None
    selected = tuple(_shot_local_nodes(packed, constants, starts, (budget - header) // minimum_node).items())
    lo, hi = len(starts), len(selected)
    best = None
    while lo <= hi:
        mid = (lo + hi) // 2
        nodes = dict(selected[:mid])
        order, exits = code_order(nodes, starts)
        short, size = branch_layout(nodes, order, exits, header)
        if size <= budget:
            best = (nodes, order, exits, short, size)
            lo = mid + 1
        else:
            hi = mid - 1
    if best is None:
        return None
    nodes, order, exits, short, size = best
    offsets = {node: NATIVE_ENTRY + 2 * index for index, node in enumerate(starts)}
    records = b"".join(pack("<HH", offsets.get(node, node), visits) for node, visits in entries)
    min_visits = min(
        constants["PLAYABLE_SHOT_PAIR_DEEP_VISITS"],
        constants["PLAYABLE_SHOT_PAIR_VISITS"],
        *(visits for _, visits in entries),
    )
    max_descent = longest_descent(nodes, starts)
    if min_visits <= max_descent:
        raise ValueError("compiled shot descent could exhaust remaining visit budget")
    lines = [
        "; Generated from the checked packed Q3 point hull.",
        f'.assert {min_visits} > {max_descent}, error, "Compiled shot may exhaust visits"',
        '.pushseg',
        f'.segment "{SHOT_COMPILED_SEGMENT}"',
        ".scope ShotCompiled",
        "        .a16",
        "        .i16",
        "VerticalDispatch:",
        "        cmp     #$8000",
        "        bcc     VerticalReturn",
        "        cmp     #$FFFE",
        "        bcs     VerticalReturn",
        "        and     #$7FFF",
        "        tax",
        "Dispatch:",
        "        jmp     (.loword(Entries),x)",
        "VerticalReturn:",
        "        rtl",
        "Entries:",
        *(f"        .word .loword(Body_{node:04X})" for node in starts),
        f"PairDeep = Body_{pair_deep:04X}",
        f"PairInterval = Body_{pair_int:04X}",
        f"Root = Body_{root:04X}",
    ]
    for node in order:
        axis, threshold, front, back = nodes[node]
        lines.extend((
            f"Node_{node:04X}: dey",
            f"Body_{node:04X}:",
            f"        lda     #${threshold:04X}",
            f"        cmp     w_biased_to_fast+{axis}",
        ))
        lines.extend(transition((node, 0) in short, "bcs", "bcc", front, "Front"))
        lines.append(f"        cmp     w_biased_from_fast+{axis}")
        lines.extend(transition((node, 1) in short, "bcc", "bcs", back, "Back"))
        lines.extend((f"        lda     #${node:04X}", "        rtl"))
    for node in exits:
        lines.extend((f"Node_{node:04X}: dey", f"        lda     #${node:04X}", "        rtl"))
    lines.extend((
        f'.assert * - VerticalDispatch = {size}, error, "Compiled Q3 shot machine code size changed"',
        ".endscope",
        ".popseg",
    ))
    return grid[:idx_bytes] + records, ("\n".join(lines) + "\n").encode("ascii"), size


def transition(short, branch, inverse, child, side):
    target = f"Node_{child:04X}"
    if short:
        return (f"        {branch}     {target}",)
    skip = f"@Not{side}"
    return (f"        {inverse}     {skip}", f"        jmp     {target}", f"{skip}:")
