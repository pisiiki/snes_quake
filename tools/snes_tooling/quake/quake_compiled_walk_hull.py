"""Link native static walking-hull descents without changing the packed hull."""

from collections import Counter, deque
from functools import cache
import heapq
from itertools import product
from math import ceil, floor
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


from snes_tooling.quake.quake_playable_footing import AXES as HULL_PLANE_AXES

E1M2_OBLIQUE_AXES = HULL_PLANE_AXES[:3]
E1M2_OBLIQUE_MAX_BAND = 16_384
E1M2_OBLIQUE_SHIFTS = ((0, None), (1, None), (2, None), (1, 2), (1, 3), (2, 3))


def e1m2_empty_node_weights(packed, root, cold_end, plane_start, tail_root, geometry, frac_bits, *, world_step=48):
    """Rank E1M2 BSP nodes by uniform 3D empty-space volume (pure map geometry, zero tape data)."""
    world = geometry["world"]
    origin = world["quantization"]["origin"]
    bounds = world["source_bounds"]
    eye = (origin[0], origin[1], origin[2] - 22)
    scale = 1 << frac_bits
    qlo = [int(floor((b - e) * scale)) for b, e in zip(bounds["mins"], eye, strict=True)]
    qhi = [int(ceil((b - e) * scale)) for b, e in zip(bounds["maxs"], eye, strict=True)]
    step = world_step * scale
    xs = [x for x in range(qlo[0], qhi[0] + 1, step) if -32768 <= x <= 32767]
    ys = [y for y in range(qlo[1], qhi[1] + 1, step) if -32768 <= y <= 32767]
    zs = [z for z in range(qlo[2], qhi[2] + 1, step) if -32768 <= z <= 32767]
    # Pre-decode nodes once so walking ~100k grid points takes <0.3s in pure Python.
    static_nodes = {}
    oblique_nodes = {}
    for off in range(0, plane_start, 8):
        tag, fr, bk, live = unpack_from("<4H", packed, off)
        if off >= cold_end:
            static_nodes[off] = ((tag >> 13) - 3, live, fr, bk)
        elif tag != 0xE000 and (tag >> 13) <= 2 and (tag & 7) == 0:
            ax_a, ax_b = E1M2_OBLIQUE_AXES[tag >> 13]
            a, b, dist = unpack_from("<hhi", packed, plane_start + (tag & 0x1FF8))
            oblique_nodes[off] = (ax_a, ax_b, a, b, dist, fr, bk)
    weights = Counter()
    for x in xs:
        bx = (x ^ 0x7FFF) & 0xFFFF
        for y in ys:
            by = (y ^ 0x7FFF) & 0xFFFF
            for z in zs:
                bz = (z ^ 0x7FFF) & 0xFFFF
                pt = (x, y, z)
                bpt = (bx, by, bz)
                node = root
                path = []
                while node < plane_start and node != tail_root:
                    path.append(node)
                    sn = static_nodes.get(node)
                    if sn is not None:
                        node = sn[2] if sn[1] >= bpt[sn[0]] else sn[3]
                    else:
                        on = oblique_nodes.get(node)
                        if on is None:
                            break
                        node = on[5] if (on[2] * pt[on[0]] + on[3] * pt[on[1]] - on[4]) >= 0 else on[6]
                if node == tail_root or node == 0xFFFF:
                    for p in path:
                        weights[p] += 1
    return weights


def _oblique_shift_error(a, b, same_sign, k1, k2):
    if k2 is None:
        scale = 1 << k1
        num = 1
        mask = scale - 1
        r_u = (b - scale * a) if same_sign else -(scale * a + b)
        r_rem = -b if same_sign else b
        sample = (*range(scale), *range(0x10000 - scale, 0x10000))
        errs = [r_u * bu + r_rem * (bu & mask) for bu in sample]
    else:
        scale = 1 << k2
        diff_shift = 1 << (k2 - k1)
        num = diff_shift + 1
        mask1 = (1 << k1) - 1
        mask2 = scale - 1
        r_u = (num * b - scale * a) if same_sign else -(scale * a + num * b)
        r_rem = -b if same_sign else b
        sample = (*range(scale), *range(0x10000 - scale, 0x10000))
        errs = [r_u * bu + r_rem * (diff_shift * (bu & mask1) + (bu & mask2)) for bu in sample]
    err_min, err_max = min(errs), max(errs)
    band = (err_max - err_min) / (scale * abs(b))
    return scale, err_min, err_max, band


def _oblique_compare_spec(op, threshold, lo, hi, same_sign):
    """Encode an exact 17-bit carry+word comparison for term <= threshold or term >= threshold."""
    if op == "<=":
        upper = threshold + 1
        if upper <= lo:
            return None
        if upper > hi:
            return ("always", 0, None, None)
        if same_sign:
            # term = bv + su in [0, hi]; C=0 => A=term, C=1 => A=term-65536
            if upper == 0x10000:
                return ("single", 0, "bcc", "bcs")
            if upper < 0x10000:
                return ("and", upper, "bcs", "bcc")
            return ("or", upper - 0x10000, "bcc", "bcc")
        # term = bv - su in [lo, 65535]; C=1 => A=term, C=0 => A=65536+term
        if upper == 0:
            return ("single", 0, "bcc", "bcs")
        if upper > 0:
            return ("or", upper, "bcc", "bcc")
        return ("and", 0x10000 + upper, "bcs", "bcc")
    # op == ">="
    if threshold > hi:
        return None
    if threshold <= lo:
        return ("always", 0, None, None)
    if same_sign:
        if threshold == 0x10000:
            return ("single", 0, "bcs", "bcc")
        if threshold < 0x10000:
            return ("or", threshold, "bcs", "bcs")
        return ("and", threshold - 0x10000, "bcc", "bcs")
    if threshold == 0:
        return ("single", 0, "bcs", "bcc")
    if threshold > 0:
        return ("and", threshold, "bcc", "bcs")
    return ("or", 0x10000 + threshold, "bcs", "bcs")


def e1m2_oblique_guard(packed, cold_end, plane_start, node):
    """Build exact 45-degree or sound shift-linear guards for a static 2-axis E1M2 oblique node."""
    if not 0 <= node < cold_end or node % 8:
        return None
    tag, front, back, _ = unpack_from("<4H", packed, node)
    kind = tag >> 13
    if kind > 2 or (tag & 7):
        return None
    ax_u, ax_v = E1M2_OBLIQUE_AXES[kind]
    a, b, dist = unpack_from("<hhi", packed, plane_start + (tag & 0x1FF8))
    if a == 0 or b == 0:
        return None
    if abs(a) > abs(b):
        ax_u, ax_v, a, b = ax_v, ax_u, b, a
    same_sign = (a > 0) == (b > 0)
    best_single = None
    best_two = None
    for k1, k2 in E1M2_OBLIQUE_SHIFTS:
        scale, err_min, err_max, band = _oblique_shift_error(a, b, same_sign, k1, k2)
        cand = (band, k1, k2, scale, err_min, err_max)
        if k2 is None:
            if best_single is None or band < best_single[0]:
                best_single = cand
        elif best_two is None or band < best_two[0]:
            best_two = cand
    # Prefer two-bit shift-add (3/4, 5/8, 3/8) only when it substantially narrows the deadzone.
    if best_two is not None and best_two[0] < 0.7 * best_single[0]:
        best_band, k1, k2, scale, err_min, err_max = best_two
    else:
        best_band, k1, k2, scale, err_min, err_max = best_single
    if (k1 > 0 or k2 is not None) and best_band > E1M2_OBLIQUE_MAX_BAND:
        return None
    const_term = scale * ((a + b) * 0x7FFF - dist)
    denom = scale * b
    if b > 0:
        front_cond = ("<=", (const_term + err_min) // denom)
        back_cond = (">=", -(-(const_term + err_max + 1) // denom))
    else:
        pos_denom = -denom
        front_cond = (">=", -(-( -(const_term + err_min) ) // pos_denom))
        back_cond = ("<=", (-1 - const_term - err_max) // pos_denom)
    su_max = ((0xFFFF >> k1) + (0xFFFF >> k2)) if k2 is not None else (0xFFFF >> k1)
    term_lo = 0 if same_sign else -su_max
    term_hi = 0xFFFF + su_max if same_sign else 0xFFFF

    def make_guard(child, cond):
        op, thresh = cond
        spec = _oblique_compare_spec(op, thresh, term_lo, term_hi, same_sign)
        if spec is None or spec[0] == "always":
            return None
        cmp_kind, imm, op1, op2 = spec
        if op == "<=":
            v_ext = "to"
            u_ext = "to" if same_sign else "from"
        else:
            v_ext = "from"
            u_ext = "from" if same_sign else "to"
        return {
            "child": child,
            "ax_u": ax_u * 2,
            "ax_v": ax_v * 2,
            "u_ext": u_ext,
            "v_ext": v_ext,
            "k": k1,
            "k2": k2,
            "same_sign": same_sign,
            "kind": cmp_kind,
            "imm": imm,
            "op1": op1,
            "op2": op2,
        }

    # Skip rare solid-only branch on conservative outer bevels to save space and cycles.
    # For exact 45-degree nodes (k1==0, k2 is None), test the non-solid branch first.
    is_exact45 = k1 == 0 and k2 is None
    sides = []
    if front == 0xFFFE and back != 0xFFFE:
        sides.append((back, back_cond))
        if is_exact45:
            sides.append((front, front_cond))
    elif back == 0xFFFE and front != 0xFFFE:
        sides.append((front, front_cond))
        if is_exact45:
            sides.append((back, back_cond))
    else:
        sides.append((front, front_cond))
        sides.append((back, back_cond))
    guards = tuple(g for child, cond in sides if (g := make_guard(child, cond)) is not None)
    if not guards:
        return None
    return ("oblique", guards)


def _e1m2_children(entry):
    if entry[0] == "oblique":
        return tuple(g["child"] for g in entry[1])
    return (entry[3], entry[4])


def e1m2_code_order(nodes, starts):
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
        remaining.extend(reversed(_e1m2_children(nodes[node])))
    return tuple(order), sorted(exits)


def e1m2_branch_layout(nodes, order, exits, header):
    short = set()
    while True:
        offsets = {}
        branches = {}
        offset = header
        for node in order:
            offsets[node] = offset
            entry = nodes[node]
            if entry[0] == "oblique":
                offset += 1  # DEY
                for idx, g in enumerate(entry[1]):
                    if g.get("k2") is not None:
                        offset += 14 + g["k2"]
                    else:
                        offset += 5 if g["k"] == 0 else (9 + g["k"])
                    s_len = 2 if g["kind"] == "single" else 7
                    l_len = s_len + 3
                    key = (node, idx)
                    if key not in short:
                        branches[key] = (offset, g["child"], g["kind"], s_len, l_len)
                    offset += s_len if key in short else l_len
                offset += 4  # LDA #$node, RTL
            else:
                offset += 6  # DEY, LDA, CMP
                for idx, child in enumerate((entry[3], entry[4])):
                    key = (node, idx)
                    if key not in short:
                        branches[key] = (offset, child, "single", SHORT_BRANCH_BYTES, LONG_BRANCH_BYTES)
                    offset += SHORT_BRANCH_BYTES if key in short else LONG_BRANCH_BYTES
                    offset += 2 if idx == 0 else 4
        for node in exits:
            offsets[node] = offset
            offset += EXIT_BYTES
        fitting = set()
        for key, (address, child, kind, s_len, l_len) in branches.items():
            destination = offsets[child]
            if destination <= address:
                if destination - (address + s_len) >= -128:
                    fitting.add(key)
            else:
                # Forward target moves back by (l_len - s_len) = 3 bytes when shortened.
                # For "or", the first branch at address+2 is farthest from a forward target.
                fwd_ref = (address + 5) if kind == "or" else (address + l_len)
                if destination - fwd_ref <= 127:
                    fitting.add(key)
        if not fitting:
            return short, offset
        short.update(fitting)


def e1m2_longest_descent(nodes, starts):
    pending = set()

    @cache
    def depth(node):
        if node not in nodes:
            return 0
        if node in pending:
            raise ValueError("cycle in compiled E1M2 hull")
        pending.add(node)
        result = 1 + max(depth(child) for child in _e1m2_children(nodes[node]))
        pending.remove(node)
        return result

    return max(map(depth, starts))


def emit_e1m2_node(node, entry, short, mover_sym):
    lines = [f"Node_{node:04X}: dey", f"Body_{node:04X}:"]
    if entry[0] != "oblique":
        _, axis, threshold, front, back, mover_off = entry
        load_op = (
            f"        lda     a:::{mover_sym}+{mover_off}"
            if mover_off is not None
            else f"        lda     #${threshold:04X}"
        )
        lines.extend((load_op, f"        cmp     ::w_biased_to_fast+{axis}"))
        lines.extend(transition((node, 0) in short, "bcs", "bcc", front, "Front"))
        lines.append(f"        cmp     ::w_biased_from_fast+{axis}")
        lines.extend(transition((node, 1) in short, "bcc", "bcs", back, "Back"))
        lines.extend((f"        lda     #${node:04X}", "        rtl"))
        return lines
    inv = {"bcs": "bcc", "bcc": "bcs"}
    for idx, g in enumerate(entry[1]):
        u_sym = "::w_biased_to_fast" if g["u_ext"] == "to" else "::w_biased_from_fast"
        v_sym = "::w_biased_to_fast" if g["v_ext"] == "to" else "::w_biased_from_fast"
        if g.get("k2") is not None:
            lines.append(f"        lda     {u_sym}+{g['ax_u']}")
            for _ in range(g["k"]):
                lines.append("        lsr")
            lines.append("        sta     z:::w_mid")
            for _ in range(g["k2"] - g["k"]):
                lines.append("        lsr")
            lines.append("        clc")
            lines.append("        adc     z:::w_mid")
            lines.append("        sta     z:::w_mid")
            lines.append(f"        lda     {v_sym}+{g['ax_v']}")
            lines.append("        clc" if g["same_sign"] else "        sec")
            lines.append(f"        {'adc' if g['same_sign'] else 'sbc'}     z:::w_mid")
        elif g["k"] == 0:
            lines.append(f"        lda     {v_sym}+{g['ax_v']}")
            lines.append("        clc" if g["same_sign"] else "        sec")
            lines.append(f"        {'adc' if g['same_sign'] else 'sbc'}     {u_sym}+{g['ax_u']}")
        else:
            lines.append(f"        lda     {u_sym}+{g['ax_u']}")
            for _ in range(g["k"]):
                lines.append("        lsr")
            lines.append("        sta     z:::w_mid")
            lines.append(f"        lda     {v_sym}+{g['ax_v']}")
            lines.append("        clc" if g["same_sign"] else "        sec")
            lines.append(f"        {'adc' if g['same_sign'] else 'sbc'}     z:::w_mid")
        target = f"Node_{g['child']:04X}"
        is_short = (node, idx) in short
        kind = g["kind"]
        if kind == "single":
            lines.extend(transition(is_short, g["op1"], g["op2"], g["child"], f"G{idx}"))
        elif kind == "and":
            skip = f"@Skip{idx}"
            lines.append(f"        {g['op1']}     {skip}")
            lines.append(f"        cmp     #${g['imm']:04X}")
            if is_short:
                lines.append(f"        {g['op2']}     {target}")
            else:
                lines.append(f"        {inv[g['op2']]}     {skip}")
                lines.append(f"        jmp     {target}")
            lines.append(f"{skip}:")
        else:  # "or"
            if is_short:
                lines.append(f"        {g['op1']}     {target}")
                lines.append(f"        cmp     #${g['imm']:04X}")
                lines.append(f"        {g['op2']}     {target}")
            else:
                hit = f"@Hit{idx}"
                skip = f"@Skip{idx}"
                lines.append(f"        {g['op1']}     {hit}")
                lines.append(f"        cmp     #${g['imm']:04X}")
                lines.append(f"        {inv[g['op2']]}     {skip}")
                lines.append(f"{hit}:")
                lines.append(f"        jmp     {target}")
                lines.append(f"{skip}:")
    lines.extend((f"        lda     #${node:04X}", "        rtl"))
    return lines


def _e1m2_compiled_node(packed, cold_end, plane_start, mover_sym, mover_first, mover_bytes, compile_oblique, node):
    if not 0 <= node < plane_start:
        return None
    if node % 8:
        raise ValueError("compiled E1M2 hull child is not aligned")
    if cold_end <= node < plane_start:
        tag, front, back, threshold = unpack_from("<4H", packed, node)
        kind = tag >> 13
        if not 3 <= kind <= 5 or tag & 7:
            raise ValueError("compiled E1M2 record has a live or unsupported plane")
        return ("axial", (kind - 3) * 2, threshold, front, back, None)
    if 0 <= node < cold_end:
        tag, front, back, live = unpack_from("<4H", packed, node)
        if mover_sym is not None and tag == 0xE000:
            axis = (live >> 13) - 3
            offset = (live & 0x1FF8) // 4 - mover_first
            if (not 0 <= axis <= 2 or (live & 7) != 4 or offset % 2
                    or not 0 <= offset <= mover_bytes - 2):
                raise ValueError("invalid E1M2 cached axial mover plane")
            return ("axial", axis * 2, 0, front, back, offset)
        if compile_oblique:
            return e1m2_oblique_guard(packed, cold_end, plane_start, node)
    return None


def compile_e1m2_static_tree(
    packed, start, cold_end, plane_start, segment, scope, entry_name, budget,
    *, clear_grid_asm=None, mover_config=None, tail_root=None, compile_oblique=True,
    node_weights=None,
):
    """Compile static axial, oblique-guard, and indexed-mover E1M2 descents into native 65816 code."""
    mover_sym, mover_first, mover_bytes = mover_config if mover_config is not None else (None, 0, 0)

    def compiled_node(node):
        return _e1m2_compiled_node(
            packed, cold_end, plane_start, mover_sym, mover_first, mover_bytes, compile_oblique, node
        )

    if compiled_node(start) is None:
        return None
    header_bytes = 9 if clear_grid_asm is not None else 0
    clear_lines, clear_size = clear_grid_asm if clear_grid_asm is not None else ([], 0)
    tree_budget = budget - clear_size
    minimum_node = NODE_FIXED_BYTES + 2 * SHORT_BRANCH_BYTES
    if tree_budget < header_bytes + minimum_node:
        return None
    all_nodes = {}
    max_count = (tree_budget - header_bytes) // minimum_node
    # Pre-seed the mover tail closure so compiled world leaves never drop into the slow mover interpreter.
    tail_set = set()
    if tail_root is not None and compiled_node(tail_root) is not None:
        tail_q = deque((tail_root,))
        while tail_q and len(all_nodes) < max_count:
            node = tail_q.popleft()
            if node in tail_set:
                continue
            entry = compiled_node(node)
            if entry is not None:
                tail_set.add(node)
                all_nodes[node] = entry
                tail_q.extend(_e1m2_children(entry))
    world_order = []
    if node_weights is not None:
        heap = [(-node_weights.get(start, 0), 0, start)]
        seen = set()
        while heap and len(all_nodes) < max_count:
            _, depth, node = heapq.heappop(heap)
            if node in seen:
                continue
            seen.add(node)
            entry = all_nodes.get(node) or compiled_node(node)
            if entry is None:
                continue
            all_nodes[node] = entry
            if node != start and node not in tail_set:
                world_order.append((node, entry))
            for child in _e1m2_children(entry):
                if child not in seen:
                    heapq.heappush(heap, (-node_weights.get(child, 0), depth + 1, child))
    else:
        remaining = deque((start,))
        seen = set()
        while remaining and len(all_nodes) < max_count:
            node = remaining.popleft()
            if node in seen:
                continue
            seen.add(node)
            entry = all_nodes.get(node) or compiled_node(node)
            if entry is None:
                continue
            all_nodes[node] = entry
            if node != start and node not in tail_set:
                world_order.append((node, entry))
            remaining.extend(_e1m2_children(entry))
    if start not in all_nodes:
        return None
    # Keep start (and any pre-seeded tail nodes) at the front so binary search always includes them.
    tail_items = [(k, all_nodes[k]) for k in tail_set if k != start]
    selected = ((start, all_nodes[start]), *tail_items, *world_order)
    lo, hi = 1, len(selected)
    best = None
    while lo <= hi:
        mid = (lo + hi) // 2
        nodes = dict(selected[:mid])
        order, exits = e1m2_code_order(nodes, (start,))
        short, size = e1m2_branch_layout(nodes, order, exits, header_bytes)
        if size <= tree_budget:
            best = (nodes, order, exits, short, size)
            lo = mid + 1
        else:
            hi = mid - 1
    if best is None:
        return None
    nodes, order, exits, short, size = best
    maximum_debt = e1m2_longest_descent(nodes, (start,)) + 1
    mover_count = sum(1 for n in order if nodes[n][0] == "axial" and nodes[n][5] is not None)
    oblique_count = sum(1 for n in order if nodes[n][0] == "oblique")
    lines = [
        f"; Generated from the checked packed E1M2 hull ({len(order)} nodes, {mover_count} movers, {oblique_count} oblique).",
        f'.assert WALK_MAX_NODES_PER_TRACE > {maximum_debt}, error, "Compiled E1M2 hull may exhaust visits"',
        ".pushseg",
        f'.segment "{segment}"',
        f".scope {scope}",
        "        .a16",
        "        .i16",
        "Start:",
    ]
    if clear_grid_asm is not None:
        if order[0] != start:
            raise ValueError("compiled E1M2 root is not first in code order")
        lines.extend((
            f"{entry_name}:",
            "        jsr     WalkClearTrace",
            f"        bcc     Body_{start:04X}",
            "        lda     #$FFFF",
            "        rtl",
        ))
    else:
        lines.append(f"{entry_name} = Body_{start:04X}")
    for node in order:
        lines.extend(emit_e1m2_node(node, nodes[node], short, mover_sym))
    for node in exits:
        lines.extend((f"Node_{node:04X}: dey", f"        lda     #${node:04X}", "        rtl"))
    lines.extend(clear_lines)
    total_size = size + clear_size
    lines.extend((
        f'.assert * - Start = {total_size}, error, "Compiled E1M2 machine code size changed"',
        ".endscope",
        ".popseg",
    ))
    return ("\n".join(lines) + "\n").encode("ascii"), total_size


E1M2_SHOT_RESUME_CODE_BYTES = 184


def _e1m2_shot_outer_box(packed, root, cold_end, plane_start):
    """Prove the E1M2 ShotHull outer bounding chain (oblique root + 4 axial box planes)."""
    tag, front, back, _ = unpack_from("<4H", packed, root)
    if (tag >> 13) != 2 or (tag & 7) != 0 or front != 0xFFFE or not cold_end <= back < plane_start:
        return None
    a, b, d = unpack_from("<hhi", packed, plane_start + (tag & 0x1FF8))
    if a >= 0 or b <= 0:
        return None
    node = back
    box = {}
    for _ in range(4):
        if not cold_end <= node < plane_start:
            return None
        t, f, bk, thr = unpack_from("<4H", packed, node)
        kind = t >> 13
        if kind not in (3, 4) or (t & 7) != 0:
            return None
        axis = (kind - 3) * 2
        if f == 0xFFFE and bk < plane_start:
            box[(axis, "max")] = thr
            node = bk
        elif bk == 0xFFFE and f < plane_start:
            box[(axis, "min")] = thr
            node = f
        else:
            return None
    if len(box) != 4 or not cold_end <= node < plane_start:
        return None
    min_y = box[(2, "min")] ^ 0x7FFF
    if min_y >= 0x8000:
        min_y -= 0x10000
    if a * min_y - b - d >= 0:
        return None
    half_b = b // 2
    if 2 * half_b != b or a + half_b >= 0:
        return None
    rem = d - 1 - (a + half_b) * min_y
    max_2z_minus_y = rem // half_b
    bound = 32767 - max_2z_minus_y
    if not 0 < bound < 0x8000:
        return None
    worst_z = (32767 - bound + min_y) // 2
    if a * min_y + b * worst_z - d >= 0:
        return None
    return node, box, bound


def compile_e1m2_shot_resume(
    packed, constants, geometry, budget, *, grid_external=False, clear_grid_asm=None,
    mover_config=None, tail_root=None, compile_oblique=True, stop_nodes=(),
):
    """Build E1M2 vertical + non-vertical point-hull resume + compiled static/oblique axial dispatch."""
    from snes_tooling.quake.quake_playable_walk_hull import _static_hull_prefix

    root = constants["PLAYABLE_SHOT_HULL_ROOT"]
    cold_end = constants["PLAYABLE_SHOT_HULL_E1M2_COLD_END"]
    plane_start = constants["PLAYABLE_SHOT_HULL_PLANES"]
    if root != 0:
        return None
    _, _, shot_back, _ = unpack_from("<4H", packed, root)
    if not cold_end <= shot_back < plane_start:
        return None
    outer = _e1m2_shot_outer_box(packed, root, cold_end, plane_start)
    if outer is None:
        return None
    inner_root, outer_box, z_y_bound = outer

    world = geometry["world"]
    origin = world["quantization"]["origin"]
    bounds = world["source_bounds"]
    cell, probe, scale, visit_limit = 128, 36, 8, 4096
    eye = (*origin[:2], origin[2] - 22)
    lo = [floor((v - o - m) / cell) for v, o, m in zip(bounds["mins"], eye, (16, 16, 0), strict=True)]
    hi = [floor((v - o + m) / cell) for v, o, m in zip(bounds["maxs"], eye, (16, 16, probe), strict=True)]
    nx, ny, nz = (b - a + 1 for a, b in zip(lo, hi, strict=True))
    if (nx, ny, nz) != (24, 28, 10) or any(not -32 <= a <= b < 32 for a, b in zip(lo, hi, strict=True)):
        return None

    unique = {(root, visit_limit): 0}
    cells = bytearray()
    counts = Counter()
    min_visits = visit_limit
    for y, x, z in product(range(lo[1], hi[1] + 1), range(lo[0], hi[0] + 1), range(lo[2], hi[2] + 1)):
        low = (x * cell * scale, y * cell * scale, (z * cell - probe) * scale)
        high = tuple((v + 1) * cell * scale - 1 for v in (x, y, z))
        entry = _static_hull_prefix(packed, plane_start, root, visit_limit, low, high, owner_mask=6)
        counts[entry[0]] += 1
        min_visits = min(min_visits, entry[1])
        row = unique.setdefault(entry, len(unique))
        if row > 255:
            raise ValueError("E1M2 point-hull resume dictionary exceeds byte indexes")
        cells.append(row)
    columns = [bytes(cells[i:i + nz]) for i in range(0, len(cells), nz)]
    distinct = dict.fromkeys(columns)
    if len(distinct) > 256:
        raise ValueError("E1M2 point-hull vertical-column dictionary exceeds byte indexes")
    ids = {col: i for i, col in enumerate(distinct)}
    column_ids = bytes(ids[col] for col in columns)
    folded = b"".join(distinct)
    table_entries = list(unique.keys())
    grid_idx_bytes = len(column_ids) + len(folded)
    grid_bytes = grid_idx_bytes + 4 * len(table_entries)
    clear_lines, clear_size = clear_grid_asm if clear_grid_asm is not None else ([], 0)
    resume_header_bytes = E1M2_SHOT_RESUME_CODE_BYTES + (9 if clear_grid_asm is not None else 0)
    code_budget = budget - (0 if grid_external else grid_bytes) - resume_header_bytes - clear_size
    if code_budget < SHOT_DISPATCH_BYTES + 256:
        return None

    mover_sym, mover_first, mover_bytes = mover_config if mover_config is not None else (None, 0, 0)

    def compiled_node(node):
        if node in stop_nodes:
            return None
        return _e1m2_compiled_node(
            packed, cold_end, plane_start, mover_sym, mover_first, mover_bytes, compile_oblique, node
        )

    all_starts = tuple(dict.fromkeys((inner_root, shot_back, *(n for n, _ in counts.most_common() if compiled_node(n) is not None))))
    minimum_node = NODE_FIXED_BYTES + 2 * SHORT_BRANCH_BYTES
    starts = all_starts
    while len(starts) > 1:
        header = SHOT_DISPATCH_BYTES + 2 * len(starts)
        base_nodes = {n: compiled_node(n) for n in starts}
        order, exits = e1m2_code_order(base_nodes, starts)
        _, base_size = e1m2_branch_layout(base_nodes, order, exits, header)
        if base_size <= code_budget:
            break
        # Shrink starts proportionally when over budget so all kept starts fit.
        keep = max(1, min(len(starts) - 1, (len(starts) * code_budget) // max(base_size, 1)))
        starts = starts[:keep]
    header = SHOT_DISPATCH_BYTES + 2 * len(starts)
    all_nodes = {}
    max_count = max(len(starts), (code_budget - header) // minimum_node)
    # Seed starts first, then mover-tail closure, then volume-weighted best-first over world nodes.
    shot_weights = e1m2_empty_node_weights(
        packed, root, cold_end, plane_start, tail_root, geometry, 3
    )
    for n in starts:
        all_nodes[n] = compiled_node(n)
    tail_set = set()
    if tail_root is not None and compiled_node(tail_root) is not None:
        tail_q = deque((tail_root,))
        while tail_q and len(all_nodes) < max_count:
            node = tail_q.popleft()
            if node in tail_set:
                continue
            entry = compiled_node(node)
            if entry is not None:
                tail_set.add(node)
                all_nodes.setdefault(node, entry)
                tail_q.extend(_e1m2_children(entry))
    start_set = set(starts)
    world_order = []
    heap = [(-shot_weights.get(n, 0), 0, n) for n in starts]
    heapq.heapify(heap)
    visited = set()
    while heap and len(all_nodes) < max_count:
        _, depth, node = heapq.heappop(heap)
        if node in visited:
            continue
        visited.add(node)
        entry = all_nodes.get(node) or compiled_node(node)
        if entry is None:
            continue
        all_nodes[node] = entry
        if node not in start_set and node not in tail_set:
            world_order.append((node, entry))
        for child in _e1m2_children(entry):
            if child not in visited:
                heapq.heappush(heap, (-shot_weights.get(child, 0), depth + 1, child))
    start_items = [(n, all_nodes[n]) for n in starts]
    tail_items = [(n, all_nodes[n]) for n in tail_set if n not in start_set]
    selected = (*start_items, *tail_items, *world_order)
    lo_b, hi_b = len(starts), len(selected)
    best = None
    while lo_b <= hi_b:
        mid = (lo_b + hi_b) // 2
        nodes = dict(selected[:mid])
        order, exits = e1m2_code_order(nodes, starts)
        short, code_size = e1m2_branch_layout(nodes, order, exits, header)
        if code_size <= code_budget:
            best = (nodes, order, exits, short, code_size)
            lo_b = mid + 1
        else:
            hi_b = mid - 1
    if best is None:
        return None
    nodes, order, exits, short, code_size = best
    offsets = {node: NATIVE_ENTRY + 2 * index for index, node in enumerate(starts)}
    records = b"".join(pack("<HH", offsets.get(node, node), visits) for node, visits in table_entries)
    grid = column_ids + folded + records
    max_descent = e1m2_longest_descent(nodes, starts)
    if min_visits <= max_descent or visit_limit - 5 <= max_descent:
        raise ValueError("compiled E1M2 shot descent could exhaust remaining visit budget")
    total_size = resume_header_bytes + code_size + clear_size + (0 if grid_external else len(grid))
    min_x, min_y, min_z = lo
    delta = probe * scale
    cols_count = len(column_ids)
    oblique_count = sum(1 for n in order if nodes[n][0] == "oblique")
    nonvert_clear = (
        [
            "        jsr     ShotClearTrace",
            "        bcc     @NonVertMiss",
            "        lda     #$FFFF",
            "        rtl",
            "@NonVertMiss:",
        ]
        if clear_grid_asm is not None
        else []
    )
    lines = [
        f"; Generated E1M2 vertical + non-vertical shot resume + compiled tree ({len(order)} nodes, {len(starts)} starts, {oblique_count} oblique).",
        f'.assert {min_visits} > {max_descent}, error, "Compiled E1M2 shot may exhaust visits"',
        ".pushseg",
        f'.segment "{SHOT_COMPILED_SEGMENT}"',
        ".scope ShotCompiled",
        "        .a16",
        "        .i16",
        "ResumeVertical:",
        "        lda     a:::w_from",
        "        cmp     a:::w_to",
        "        bne     @NonVert",
        "        lda     a:::w_from+2",
        "        cmp     a:::w_to+2",
        "        bne     @NonVert",
        "        lda     a:::w_from+4",
        "        sec",
        "        sbc     a:::w_to+4",
        "        bvs     @NonVert",
        f"        cmp     #{delta + 1}",
        "        bcc     @Grid",
        "@NonVert:",
        *nonvert_clear,
        f"        lda     #${outer_box[(2, 'max')]:04X}",
        "        cmp     z:::w_biased_from_dp+2",
        "        bcs     @Root",
        f"        lda     #${outer_box[(2, 'min')]:04X}",
        "        cmp     z:::w_biased_to_dp+2",
        "        bcc     @Root",
        f"        lda     #${outer_box[(0, 'min')]:04X}",
        "        cmp     z:::w_biased_to_dp+0",
        "        bcc     @Root",
        f"        lda     #${outer_box[(0, 'max')]:04X}",
        "        cmp     z:::w_biased_from_dp+0",
        "        bcs     @Root",
        "        lda     z:::w_biased_from_dp+4",
        "        bmi     @InsideBox",
        "        asl",
        "        sec",
        "        sbc     z:::w_biased_to_dp+2",
        "        bcc     @Root",
        f"        cmp     #${z_y_bound:04X}",
        "        bcc     @Root",
        "@InsideBox:",
        f"        ldy     #{visit_limit - 5}",
        f"        jmp     Body_{inner_root:04X}",
        "@Root:",
        f"        lda     #{root}",
        "        rtl",
        "@Grid:",
        "        lda     a:::w_from+2",
        "        sec",
        f"        sbc     #.loword({min_y} * $0400)",
        f"        cmp     #({ny} * $0400)",
        "        bcs     @Root",
        "        xba",
        "        and     #$00fc",
        "        asl",
        "        sta     z:::w_mid",
        "        asl",
        "        adc     z:::w_mid",
        "        sta     z:::w_mid",
        "        lda     a:::w_from",
        "        sec",
        f"        sbc     #.loword({min_x} * $0400)",
        f"        cmp     #({nx} * $0400)",
        "        bcs     @Root",
        "        xba",
        "        and     #$00fc",
        "        lsr",
        "        lsr",
        "        adc     z:::w_mid",
        "        tax",
        "        lda     f:ResumeGrid,x",
        "        and     #$00ff",
        "        asl",
        "        sta     z:::w_mid",
        "        asl",
        "        asl",
        "        adc     z:::w_mid",
        "        sta     z:::w_mid",
        "        lda     a:::w_from+4",
        "        sec",
        f"        sbc     #.loword({min_z} * $0400)",
        f"        cmp     #({nz} * $0400)",
        "        bcs     @Root",
        "        xba",
        "        and     #$00fc",
        "        lsr",
        "        lsr",
        "        adc     z:::w_mid",
        "        tax",
        f"        lda     f:ResumeGrid+{cols_count},x",
        "        and     #$00ff",
        "        asl",
        "        asl",
        "        tax",
        f"        lda     f:ResumeGrid+{grid_idx_bytes + 2},x",
        "        tay",
        f"        lda     f:ResumeGrid+{grid_idx_bytes},x",
        f'.assert * - ResumeVertical = {resume_header_bytes}, error, "E1M2 shot resume header size changed"',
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
        f"BackRoot = Body_{shot_back:04X}",
    ]
    for node in order:
        lines.extend(emit_e1m2_node(node, nodes[node], short, mover_sym))
    for node in exits:
        lines.extend((f"Node_{node:04X}: dey", f"        lda     #${node:04X}", "        rtl"))
    lines.append(f'.assert * - VerticalDispatch = {code_size}, error, "Compiled E1M2 shot code size changed"')
    lines.extend(clear_lines)
    if grid_external:
        lines.extend((
            f'.assert * - ResumeVertical = {total_size}, error, "Compiled E1M2 shot resume total size changed"',
            ".pushseg",
            '.segment "BSP_CPU_FOOTING_LOOKUP"',
            "ResumeGrid:",
            '        .incbin "Data/PlayableShotResume.bin"',
            ".popseg",
        ))
    else:
        lines.extend((
            "ResumeGrid:",
            '        .incbin "Data/PlayableShotResume.bin"',
            f'.assert * - ResumeVertical = {total_size}, error, "Compiled E1M2 shot resume total size changed"',
        ))
    lines.extend((
        ".endscope",
        ".popseg",
    ))
    return grid, ("\n".join(lines) + "\n").encode("ascii"), total_size


