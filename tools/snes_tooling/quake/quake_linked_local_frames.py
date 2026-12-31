"""Elide local-frame stack save/restore for provably non-recursive QuakeC scripts."""

from struct import Struct

_STATEMENT = Struct("<4H")
_FUNCTION = Struct("<HHHBB8B")
_WORD = Struct("<H")

_RETURNS = {0, 43, 69}
_TRAPS = {16, 45}
_STORES_SCALAR = {31, 33, 34, 35, 36}
_STOREP_SCALAR = {37, 39, 40, 41, 42}
_LOADS_SCALAR = {24, 26, 27, 28, 29}
_NOT_SCALAR = {44, 46, 47, 48}
_VEC_BOTH_SCALAR_OUT = {2, 11}
_VEC_BOTH_VEC_OUT = {7, 9}


_PARM_SLOTS = frozenset((8, 14, 20, 26, 32, 38, 44, 50))
_STORE_OPS = frozenset((31, 32, 33, 34, 35, 36))


def _branch_targets(records: tuple, lo: int, hi: int) -> set[int]:
    targets: set[int] = set()
    for index in range(lo, hi):
        token, a, b, _ = records[index]
        if token == 0xFFFF or token & 1:
            continue
        op = token // 2
        if op == 61 and a % 8 == 0:
            targets.add(a // 8)
        elif op in (49, 50) and b % 8 == 0:
            targets.add(b // 8)
    return targets


def _indirect_field_offset(
    records: tuple,
    lo: int,
    k: int,
    callee_global: int,
    globals_data: bytes,
    writable_globals: set[int],
    branch_targets: set[int],
) -> int | None:
    """Resolve `LOAD_FNC e.fld -> callee_global` directly or across OFS_PARM stores."""
    probe = k - 1
    while probe >= lo:
        if (probe + 1) in branch_targets:
            return None
        token, _, b, c = records[probe]
        if token == 0xFFFF or token & 1:
            return None
        op = token // 2
        if op == 29 and c == callee_global:
            if b not in writable_globals and b % 2 == 0 and b + 2 <= len(globals_data):
                return _WORD.unpack_from(globals_data, b)[0]
            return None
        if op in _STORE_OPS and b in _PARM_SLOTS:
            width = 6 if op == 32 else 2
            if not (b <= callee_global < b + width):
                probe -= 1
                continue
        return None
    return None


def _add_words(target: set[int], offset: int, count: int, valid: set[int]) -> None:
    for delta in range(0, count, 2):
        word = offset + delta
        if word in valid:
            target.add(word)


def _returns_zero_immediately(records: tuple, start: int, lo: int, hi: int) -> bool:
    """Return True if control from start unconditionally reaches RETURN 0 without touching locals."""
    seen = set()
    index = start
    while lo <= index < hi and index not in seen:
        seen.add(index)
        token, a, _, _ = records[index]
        if token == 0xFFFF or token & 1:
            return False
        op = token // 2
        if op == 61:
            if a % 8:
                return False
            index = a // 8
            continue
        return op in (0, 43) and a == 0
    return False


def _statement_rw(records: tuple, index: int, local_words: set[int],
                  descriptors: tuple, literal_calls: dict[int, int]) -> tuple[set[int], set[int], list[int]]:
    token, a, b, c = records[index]
    if token == 0xFFFF or token & 1:
        return set(), set(), []
    op = token // 2
    rd: set[int] = set()
    wr: set[int] = set()
    if op in _RETURNS:
        if a != 0:
            _add_words(rd, a, 6, local_words)
        return rd, wr, []
    if op in _TRAPS:
        return rd, wr, []
    if op == 61:
        return rd, wr, [a // 8] if a % 8 == 0 else []
    if op in (49, 50):
        _add_words(rd, a, 2, local_words)
        return rd, wr, [index + 1, b // 8] if b % 8 == 0 else [index + 1]
    if 51 <= op <= 59:
        _add_words(rd, a, 2, local_words)
        return rd, wr, [index + 1]
    if op == 71:
        _add_words(rd, a, 6, local_words)
        _add_words(rd, c, 2, local_words)
        return rd, wr, []
    if op == 70:
        for word in (a, b, c):
            _add_words(rd, word, 2, local_words)
        return rd, wr, []
    if op == 60:
        _add_words(rd, a, 2, local_words)
        _add_words(rd, b, 2, local_words)
        return rd, wr, [index + 1]
    if op in _STORES_SCALAR:
        _add_words(rd, a, 2, local_words)
        _add_words(wr, b, 2, local_words)
        return rd, wr, [index + 1]
    if op == 32:
        width = 6
        if b in (8, 14, 20, 26, 32, 38, 44, 50):
            parm_idx = (b - 8) // 6
            # Look ahead through consecutive argument stores to the literal CALL.
            probe = index + 1
            while probe < len(records) and records[probe][0] in (62, 64, 66, 68, 70, 72) and records[probe][2] in (8, 14, 20, 26, 32, 38, 44, 50):
                probe += 1
            if probe in literal_calls:
                callee_id = literal_calls[probe]
                callee = descriptors[callee_id]
                if callee[0] < 0x8000 and parm_idx < callee[3]:
                    width = callee[5 + parm_idx]
                elif callee[0] > 0x8000 and parm_idx == 0 and (0x10000 - callee[0]) == 67:
                    # Builtin 67 (movetogoal) consumes only the 2-byte scalar dist in OFS_PARM0.
                    width = 2
        _add_words(rd, a, width, local_words)
        _add_words(wr, b, 6, local_words)
        return rd, wr, [index + 1]
    if op in _STOREP_SCALAR:
        _add_words(rd, a, 2, local_words)
        _add_words(rd, b, 2, local_words)
        return rd, wr, [index + 1]
    if op == 38:
        _add_words(rd, a, 6, local_words)
        _add_words(rd, b, 2, local_words)
        return rd, wr, [index + 1]
    if op in _LOADS_SCALAR:
        _add_words(rd, a, 2, local_words)
        _add_words(rd, b, 2, local_words)
        _add_words(wr, c, 2, local_words)
        return rd, wr, [index + 1]
    if op == 25:
        _add_words(rd, a, 2, local_words)
        _add_words(rd, b, 2, local_words)
        _add_words(wr, c, 6, local_words)
        return rd, wr, [index + 1]
    if op in _NOT_SCALAR:
        _add_words(rd, a, 2, local_words)
        _add_words(wr, c, 2, local_words)
        return rd, wr, [index + 1]
    if op in _VEC_BOTH_SCALAR_OUT:
        _add_words(rd, a, 6, local_words)
        _add_words(rd, b, 6, local_words)
        _add_words(wr, c, 2, local_words)
        return rd, wr, [index + 1]
    if op in _VEC_BOTH_VEC_OUT:
        _add_words(rd, a, 6, local_words)
        _add_words(rd, b, 6, local_words)
        _add_words(wr, c, 6, local_words)
        return rd, wr, [index + 1]
    if op == 3:
        _add_words(rd, a, 2, local_words)
        _add_words(rd, b, 6, local_words)
        _add_words(wr, c, 6, local_words)
        return rd, wr, [index + 1]
    if op == 4:
        _add_words(rd, a, 6, local_words)
        _add_words(rd, b, 2, local_words)
        _add_words(wr, c, 6, local_words)
        return rd, wr, [index + 1]
    _add_words(rd, a, 2, local_words)
    _add_words(rd, b, 2, local_words)
    _add_words(wr, c, 2, local_words)
    return rd, wr, [index + 1]


def _collect_field_function_targets(
    records: tuple,
    descriptors: tuple,
    globals_data: bytes,
    writable_globals: set[int],
    edicts_data: bytes,
    grunt_fields_data: bytes,
    edict_constants: dict | None,
) -> dict[int, set[int]] | None:
    """Collect exact per-field function targets from initial edicts and STOREP_FNC writes."""
    if not edicts_data or not grunt_fields_data or not edict_constants:
        return None
    if not all(k in edict_constants for k in ("QC_GRUNT", "QC_ENTRANCE_INIT_OFFSET", "QC_GRUNT_INIT_WORDS")):
        return None
    nwords = edict_constants["QC_GRUNT_INIT_WORDS"]
    if 2 * nwords > len(grunt_fields_data):
        return None
    gfields = [_WORD.unpack_from(grunt_fields_data, 2 * i)[0] for i in range(nwords)]
    field_targets: dict[int, set[int]] = {}

    def record_target(fld: int, fid: int) -> None:
        if 0 < fid < len(descriptors) and descriptors[fid][0] < 0x8000:
            field_targets.setdefault(fld, set()).add(fid)

    opaque_fields: set[int] = set()

    # 1. Inspect every OP_STOREP_FNC (42) in bytecode.
    for k, (token, a, b, _) in enumerate(records):
        if token == 0xFFFF or token & 1 or token // 2 != 42:
            continue
        addr_idx = None
        if k >= 1 and records[k - 1][0] == 2 * 30 and records[k - 1][3] == b:
            addr_idx = k - 1
        elif k >= 2 and records[k - 2][0] == 2 * 30 and records[k - 2][3] == b and records[k - 1][3] == a:
            addr_idx = k - 2
        if addr_idx is None:
            return None
        fld_off = records[addr_idx][2]
        if fld_off in writable_globals or fld_off % 2 or fld_off + 2 > len(globals_data):
            return None
        fld, = _WORD.unpack_from(globals_data, fld_off)
        if a in writable_globals or a % 2 or a + 2 > len(globals_data):
            opaque_fields.add(fld)
            continue
        fid, = _WORD.unpack_from(globals_data, a)
        record_target(fld, fid)

    # 2. Scan initial edicts (flat prefix, monster roster, entrance tail) for all fields.
    # Collect the set of fields actually read by indirect LOAD_FNC + CALL sites.
    called_fields: set[int] = set()
    all_branch_targets = _branch_targets(records, 0, len(records))
    for k, (token, a, _, _) in enumerate(records):
        if token == 0xFFFF or token & 1 or not 51 <= token // 2 <= 59:
            continue
        if a not in writable_globals and a % 2 == 0 and a + 2 <= len(globals_data):
            fid, = _WORD.unpack_from(globals_data, a)
            if 0 < fid < len(descriptors):
                continue
        fld = _indirect_field_offset(
            records, 0, k, a, globals_data, writable_globals, all_branch_targets
        )
        if fld is not None:
            called_fields.add(fld)

    qc_grunt = edict_constants["QC_GRUNT"]
    entrance_off = edict_constants["QC_ENTRANCE_INIT_OFFSET"]
    for base in range(0, qc_grunt, 512):
        for fld in called_fields:
            if base + fld + 2 <= qc_grunt:
                record_target(fld, _WORD.unpack_from(edicts_data, base + fld)[0])
    pos = qc_grunt
    step = 2 + 2 * nwords
    while pos + step <= entrance_off:
        for i, fld in enumerate(gfields):
            if fld in called_fields:
                record_target(fld, _WORD.unpack_from(edicts_data, pos + 2 + 2 * i)[0])
        pos += step
    for base in range(entrance_off, len(edicts_data), 512):
        for fld in called_fields:
            if base + fld + 2 <= len(edicts_data):
                record_target(fld, _WORD.unpack_from(edicts_data, base + fld)[0])
    for fld in opaque_fields:
        field_targets.pop(fld, None)
    return field_targets, opaque_fields


def elide_nonrecursive_quakec_locals(
    code: bytes,
    functions: bytes,
    globals_data: bytes,
    host_globals,
    writable_globals: set[int],
    indexed_functions: bytes,
    *,
    edicts_data: bytes = b"",
    grunt_fields_data: bytes = b"",
    edict_constants: dict | None = None,
) -> tuple[bytes, int]:
    """Zero saved-local byte counts in indexed_functions for provably safe scripts."""
    if not code or not functions or not globals_data or not indexed_functions:
        return indexed_functions, 0

    records = tuple(_STATEMENT.iter_unpack(code))
    descriptors = tuple(_FUNCTION.iter_unpack(functions))
    host_set = set(host_globals)
    scripts = sorted(
        [(fid, row) for fid, row in enumerate(descriptors) if row[0] < 0x8000],
        key=lambda item: item[1][0],
    )
    ranges: dict[int, tuple[int, int]] = {}
    for pos, (fid, row) in enumerate(scripts):
        lo = row[0] // 8
        hi = (scripts[pos + 1][1][0] // 8) if pos + 1 < len(scripts) else len(records)
        ranges[fid] = (lo, hi)

    # Map every local word to its owning script and reject overlapping or host-aliased ranges.
    local_owner: dict[int, int] = {}
    disqualified: set[int] = set()
    for fid, row in scripts:
        _, first, size, *_ = row
        if not size:
            continue
        if first % 2 or size % 2 or first + size > len(globals_data):
            disqualified.add(fid)
            continue
        for word in range(first, first + size, 2):
            if word in host_set or word in local_owner:
                disqualified.add(fid)
                if word in local_owner:
                    disqualified.add(local_owner[word])
            else:
                local_owner[word] = fid

    # Map literal calls (stmt index -> callee function id) and detect cross-script local touches.
    field_info = _collect_field_function_targets(
        records, descriptors, globals_data, writable_globals,
        edicts_data, grunt_fields_data, edict_constants,
    )
    field_targets, opaque_fields = field_info if field_info is not None else (None, set())
    literal_calls: dict[int, int] = {}
    direct_calls: dict[int, set[int]] = {}
    non_tail_indirect: set[int] = set()
    for fid, (lo, hi) in ranges.items():
        callees: set[int] = set()
        script_targets = _branch_targets(records, lo, hi)
        for k in range(lo, hi):
            token, a, b, c = records[k]
            if token == 0xFFFF or token & 1:
                continue
            op = token // 2
            # Any non-owning script referencing a local word disqualifies that owner.
            if op == 61:
                operands = ()
            elif op in (49, 50):
                operands = (a,)
            elif 51 <= op <= 59:
                operands = (a,)
            else:
                operands = (a, b, c)
            for oper in operands:
                owner = local_owner.get(oper)
                if owner is not None and owner != fid:
                    disqualified.add(owner)
            if op in (70, 71) and c:
                a = c  # Packed callbacks also contribute to recursion.
            if 51 <= op <= 59 or (op in (70, 71) and c):
                if a not in writable_globals and a % 2 == 0 and a + 2 <= len(globals_data):
                    callee_id, = _WORD.unpack_from(globals_data, a)
                    if 0 < callee_id < len(descriptors):
                        literal_calls[k] = callee_id
                        if descriptors[callee_id][0] < 0x8000:
                            callees.add(callee_id)
                        continue
                if _returns_zero_immediately(records, k + 1, lo, hi):
                    continue
                if field_targets is not None and k > lo:
                    fld = _indirect_field_offset(
                        records, lo, k, a, globals_data, writable_globals, script_targets
                    )
                    if fld is not None and fld not in opaque_fields:
                        callees.update(field_targets.get(fld, ()))
                        continue
                non_tail_indirect.add(fid)
        direct_calls[fid] = callees

    def has_recursion_hazard(start: int) -> bool:
        if start in non_tail_indirect:
            return True
        visited: set[int] = set()
        stack = list(direct_calls[start])
        while stack:
            node = stack.pop()
            if node == start:
                return True
            if node in visited:
                continue
            visited.add(node)
            if node in non_tail_indirect:
                return True
            stack.extend(direct_calls.get(node, ()))
        return False

    elided: set[int] = set()
    for fid, row in scripts:
        _, first, size, parms, *_ = row
        if not size or fid in disqualified or has_recursion_hazard(fid):
            continue
        parm_bytes = sum(row[5:5 + parms])
        if parm_bytes > size:
            continue
        local_words = set(range(first, first + size, 2))
        parm_words = set(range(first, first + parm_bytes, 2))
        lo, hi = ranges[fid]
        reads: dict[int, set[int]] = {}
        writes: dict[int, set[int]] = {}
        succs: dict[int, list[int]] = {}
        for k in range(lo, hi):
            reads[k], writes[k], succs[k] = _statement_rw(records, k, local_words, descriptors, literal_calls)
        must_in = {k: set(local_words) for k in range(lo, hi)}
        must_in[lo] = set(parm_words)
        changed = True
        while changed:
            changed = False
            for k in range(lo, hi):
                out = must_in[k] | writes[k]
                for target in succs[k]:
                    if lo <= target < hi:
                        updated = must_in[target] & out
                        if updated != must_in[target]:
                            must_in[target] = updated
                            changed = True
        if all(reads[k].issubset(must_in[k]) for k in range(lo, hi)):
            elided.add(fid)

    if not elided:
        return indexed_functions, 0

    patched = bytearray(indexed_functions)
    for fid in elided:
        offset, = _WORD.unpack_from(patched, 2 * fid)
        _WORD.pack_into(patched, offset + 4, 0)
    return bytes(patched), len(elided)
