"""Compile the castle liquid hull into its existing S-CPU ROM slot."""

from struct import Struct


_NODE = Struct("<hhHhhhi")
_LEAVES = {-1: "@Dry", -3: "@Water"}


def _target(child: int) -> str:
    return _LEAVES[child] if child < 0 else f"@Node{child}"


def compile_castle_liquids(payload: bytes) -> bytes | None:
    """Specialize only the supported postorder hull, otherwise keep the interpreter."""
    if len(payload) != 81 * _NODE.size:
        return None
    root = len(payload) - _NODE.size
    lines = ["        RW_assume a16i16",
             f'        .assert QC_LIQUID_ROOT = {root}, error, "Castle liquid root changed"']
    size = 10  # two five-byte leaf returns
    for index, offset in enumerate(range(root, -1, -_NODE.size)):
        front, back, axis, nx, ny, nz, distance = _NODE.unpack_from(payload, offset)
        for child in (front, back):
            if child not in _LEAVES and not (0 <= child < offset and child % _NODE.size == 0):
                return None
        lines.append(f"@Node{offset}:")
        if index % 7 == 0:
            lines.append("        QC_YIELD_COORDINATE_STREAM")
            size += 16  # upper bound with a long load of the yield flag
        if axis in (0, 2, 4):
            # The axial threshold is already sign-biased by quake_liquid_hull.
            lines.append(f"        lda a:w_swim_coords+{6 + axis}")
        else:
            terms = [(6 + 2 * i, n) for i, n in enumerate((nx, ny, nz)) if n]
            if (axis != 6 or len(terms) != 2 or terms[0][1] != 1
                    or abs(terms[1][1]) != 1 or not -65536 <= distance <= 65535):
                return None
            # With both Q4 coordinates biased by $8000, ADC and SBC leave the
            # true low word and set C iff the signed 17-bit result is nonnegative.
            (lhs, _), (rhs, sign) = terms
            lines.append(f"        lda a:w_swim_coords+{lhs}")
            lines.extend(("        clc", f"        adc a:w_swim_coords+{rhs}") if sign > 0 else
                         ("        sec", f"        sbc a:w_swim_coords+{rhs}"))
            if distance < 0:
                lines.extend(("        bcc :+", f"        jmp {_target(front)}", ":"))
            else:
                lines.extend(("        bcs :+", f"        jmp {_target(back)}", ":"))
            size += 9
        lines.append(f"        cmp #${distance & 0xFFFF:04x}")
        # Reverse postorder puts one child immediately after almost every node.
        following = offset - _NODE.size
        if front == following:
            lines.extend(("        bcs :+", f"        jmp {_target(back)}", ":"))
        else:
            lines.extend(("        bcc :+", f"        jmp {_target(front)}", ":"))
            if back != following:
                lines.append(f"        jmp {_target(back)}")
                size += 3
        size += 11
    if size > len(payload):
        return None
    lines.extend(("@Dry:   lda #$ffff", "        clc", "        rtl",
                  "@Water: lda #$fffd", "        sec", "        rtl",
                  f'        .assert *-WalkLiquidNodes <= {len(payload)}, error, "Liquid code overflow"',
                  f"        .res {len(payload)}-(*-WalkLiquidNodes), $ea"))
    return ("\n".join(lines) + "\n").encode("ascii")
