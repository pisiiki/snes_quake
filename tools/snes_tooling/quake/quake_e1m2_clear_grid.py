"""Build O(1) coarse-grid empty-volume certificates for E1M2 Q4 walk and Q3 shot hulls."""
from __future__ import annotations

from dataclasses import dataclass
from functools import cache
from hashlib import sha256
import json
import math
from pathlib import Path
from struct import pack, unpack_from

from snes_tooling.quake.quake_playable_footing import AXES
from snes_tooling.quake.quake_playable_relocation import integer_definitions
from snes_tooling.quake.quake_point_tail_certificate import (
    EMPTY,
    _inline_tail,
    cell_debts,
    side_bounds,
)


@dataclass(frozen=True)
class ClearGrid:
    hull_kind: str
    step: int
    x0: int
    y0: int
    z0: int
    nx: int
    ny: int
    nz: int
    column_ids: bytes
    columns: bytes
    boxes: tuple[tuple[tuple[int, int, int], tuple[int, int, int]], ...]
    box_bytes: bytes

    @property
    def data_bytes(self) -> bytes:
        return self.column_ids + self.columns + self.box_bytes


def _biased_limits(low: tuple[int, int, int], high: tuple[int, int, int]) -> tuple[int, ...]:
    """Pack inclusive [low, high] into reverse-signed biased (lo, hi) pairs for Z, Y, X."""
    return tuple(
        (value ^ 0x7FFF) & 0xFFFF
        for axis in (2, 1, 0)
        for value in (high[axis], low[axis])
    )


def _contains(box: tuple[tuple[int, int, int], tuple[int, int, int]], point: tuple[int, int, int]) -> bool:
    lo, hi = box
    return lo[0] <= point[0] <= hi[0] and lo[1] <= point[1] <= hi[1] and lo[2] <= point[2] <= hi[2]


def build_e1m2_clear_grid(data: Path, hull_kind: str) -> ClearGrid:
    """Certify maximal empty 3D boxes across the complete E1M2 static + mover hull."""
    if hull_kind == "walk":
        hull_name = "QuakeBSPWalkHull"
        frac_bits = 4
        visit_limit = 512
        step = 0x0400  # 64 world units in Q4
        sample_z = 0x0200  # 32 world units in Q4
        grow_steps = (4096, 2048, 1024, 512, 256, 128, 64, 32, 16, 4, 1)
    elif hull_kind == "shot":
        hull_name = "QuakeBSPShotHull"
        frac_bits = 3
        visit_limit = 4096
        step = 0x0200  # 64 world units in Q3
        sample_z = 0x0200  # 64 world units in Q3
        grow_steps = (2048, 1024, 512, 256, 128, 64, 32, 16, 4, 1)
    else:
        raise ValueError(f"unsupported E1M2 clear-grid hull kind: {hull_kind}")

    scale = 1 << frac_bits
    meta = json.loads((data / f"{hull_name}.json").read_bytes())
    raw = (data / f"{hull_name}.bin").read_bytes()
    if meta["positionFractionBits"] != frac_bits or sha256(raw).hexdigest() != meta["sha256"]:
        raise ValueError(f"E1M2 {hull_kind} clear grid requires the verified Q{frac_bits} hull")

    geom = json.loads((data / "QuakeBSPMetadata.json").read_bytes())
    origin = geom["world"]["quantization"]["origin"]
    bounds = geom["world"]["source_bounds"]
    eye = (origin[0], origin[1], origin[2] - 22)

    gameplay = json.loads((data / "QuakeBSPQuakeCGameplay.json").read_bytes())
    movers = gameplay["stockExitMachinery"]["movers"]
    nodes, mover_planes, models = _inline_tail(raw, meta, movers, frac_bits)

    planes = dict(mover_planes)
    tail_root = models[0]["root"]
    plane_base = meta["nodes"] * 6
    for ref, _, _ in nodes[: tail_root // 6]:
        if ref in planes:
            continue
        tag, off = ref >> 13, ref & 0x1FF8
        if tag > 5 or ref & 7 or off >= meta["planes"] * 8:
            raise ValueError(f"unsupported E1M2 {hull_kind} world plane")
        a, b, dist = unpack_from("<hhi", raw, plane_base + off)
        normal = [0, 0, 0]
        for axis, val in zip(AXES[tag], (a, b) if tag < 3 else (1,), strict=True):
            normal[axis] = val
        planes[ref] = (normal, dist, dist)

    stack_limit = meta["stackEntries"]

    def point_empty(point: tuple[int, int, int]) -> bool:
        node = 0
        while node < 0x8000:
            ref, front, back = nodes[node // 6]
            (a, b, c), dlo, dhi = planes[ref]
            d = a * point[0] + b * point[1] + c * point[2]
            if dlo <= d < dhi:
                return False
            node = front if d >= dhi else back
        return node == EMPTY

    def box_clear(low: tuple[int, int, int], high: tuple[int, int, int]) -> bool:
        if min(low) < -32768 or max(high) > 32767:
            return False

        @cache
        def visit_world(node: int):
            if node == tail_root or node == EMPTY:
                return 1, 0, 1
            if node >= 0x8000:
                return None
            ref, front, back = nodes[node // 6]
            front_only, back_only = side_bounds(planes[ref], low, high)
            if front_only:
                res = visit_world(front)
                return None if res is None else (1 + res[0], res[1], res[2])
            if back_only:
                res = visit_world(back)
                return None if res is None else (1 + res[0], res[1], res[2])
            r1 = visit_world(front)
            if r1 is None:
                return None
            r2 = visit_world(back)
            if r2 is None:
                return None
            tot = 1 + r1[0] + r2[0]
            st = 1 + max(r1[1], r2[1])
            if tot >= visit_limit - 1 or st > stack_limit:
                return None
            return tot, st, r1[2] + r2[2]

        world = visit_world(0)
        if world is None or world[0] >= visit_limit - 1 or world[1] > stack_limit:
            return False
        tail = cell_debts(nodes, mover_planes, models, low, high, moving_axes=(0, 1, 2))
        if tail is None:
            return False
        total_visits = world[0] + tail[0] + max(0, world[2] - 1) * tail[1]
        total_stack = world[1] + tail[2]
        return total_visits < visit_limit - 1 and total_stack <= stack_limit

    def grow_point(seed: tuple[int, int, int]):
        lo, hi = list(seed), list(seed)
        if not box_clear(tuple(lo), tuple(hi)):
            return None
        for delta in grow_steps:
            changed = True
            while changed:
                changed = False
                for axis in (0, 1, 2):
                    for direction in (-1, 1):
                        nlo, nhi = list(lo), list(hi)
                        if direction < 0:
                            nlo[axis] -= delta
                        else:
                            nhi[axis] += delta
                        if box_clear(tuple(nlo), tuple(nhi)):
                            lo, hi = nlo, nhi
                            changed = True
        return tuple(lo), tuple(hi)

    # Seed from authored monster spawns (eye height) + uniform map-wide 3D grid.
    brush = integer_definitions((data / "QuakeBSPBrushAssets.i").read_text(encoding="ascii"))
    edicts = (data / "QuakeBSPQuakeCEdicts.bin").read_bytes()
    words = brush["QC_GRUNT_INIT_WORDS"]
    fields = unpack_from(f"<{words}H", (data / "QuakeBSPQuakeCGruntFields.bin").read_bytes())
    origin_i = fields.index(brush["QC_FIELD_ORIGIN"])
    samples: list[tuple[int, int, int]] = []
    shift = frac_bits - 3
    for i in range(brush["QC_GRUNT_COUNT"]):
        off = brush["QC_GRUNT"] + 2 * (i * (words + 1) + 1 + origin_i)
        x, y, z = unpack_from("<3h", edicts, off)
        samples.append((x << shift, y << shift, (z << shift) + 22 * scale))

    q_lo = [int(math.floor((b - e) * scale)) for b, e in zip(bounds["mins"], eye, strict=True)]
    q_hi = [int(math.ceil((b - e) * scale)) for b, e in zip(bounds["maxs"], eye, strict=True)]
    for x in range((q_lo[0] // step) * step + step // 2, q_hi[0], step):
        for y in range((q_lo[1] // step) * step + step // 2, q_hi[1], step):
            for z in range((q_lo[2] // sample_z) * sample_z + sample_z // 2, q_hi[2], sample_z):
                if -32768 <= x <= 32767 and -32768 <= y <= 32767 and -32768 <= z <= 32767:
                    pt = (x, y, z)
                    if point_empty(pt):
                        samples.append(pt)

    boxes: list[tuple[tuple[int, int, int], tuple[int, int, int]]] = []
    for pt in samples:
        if any(_contains(box, pt) for box in boxes):
            continue
        grown = grow_point(pt)
        if grown is not None:
            boxes.append(grown)
            if len(boxes) == 255:
                break

    x0, x1 = q_lo[0] // step, q_hi[0] // step
    y0, y1 = q_lo[1] // step, q_hi[1] // step
    z0, z1 = q_lo[2] // step, q_hi[2] // step
    nx, ny, nz = x1 - x0 + 1, y1 - y0 + 1, z1 - z0 + 1
    if max(nx, ny, nz) * step >= 0x10000:
        raise ValueError(f"E1M2 {hull_kind} clear grid exceeds 16-bit coordinate span")

    col_ids = bytearray()
    zero_col = bytes(nz)
    distinct_cols: dict[bytes, int] = {zero_col: 0}
    col_list: list[bytes] = [zero_col]
    for cy in range(y0, y1 + 1):
        cy0, cy1 = cy * step, (cy + 1) * step - 1
        for cx in range(x0, x1 + 1):
            cx0, cx1 = cx * step, (cx + 1) * step - 1
            col = bytearray(nz)
            for zi, cz in enumerate(range(z0, z1 + 1)):
                cz0, cz1 = cz * step, (cz + 1) * step - 1
                best_id, best_vol = 0, 0
                for bi, (lo, hi) in enumerate(boxes, 1):
                    ox = min(hi[0], cx1) - max(lo[0], cx0) + 1
                    if ox <= 0:
                        continue
                    oy = min(hi[1], cy1) - max(lo[1], cy0) + 1
                    if oy <= 0:
                        continue
                    oz = min(hi[2], cz1) - max(lo[2], cz0) + 1
                    if oz <= 0:
                        continue
                    vol = ox * oy * oz
                    if vol > best_vol:
                        best_vol, best_id = vol, bi
                if best_id:
                    col[zi] = best_id
            col_b = bytes(col)
            cid = distinct_cols.get(col_b)
            if cid is None:
                if len(col_list) >= 256:
                    raise ValueError(f"E1M2 {hull_kind} clear-grid distinct columns exceed 256")
                cid = len(col_list)
                distinct_cols[col_b] = cid
                col_list.append(col_b)
            col_ids.append(cid)

    box_bytes = b"".join(pack("<6H", *_biased_limits(lo, hi)) for lo, hi in boxes)
    return ClearGrid(
        hull_kind=hull_kind,
        step=step,
        x0=x0,
        y0=y0,
        z0=z0,
        nx=nx,
        ny=ny,
        nz=nz,
        column_ids=bytes(col_ids),
        columns=b"".join(col_list),
        boxes=tuple(boxes),
        box_bytes=box_bytes,
    )


class _AsmBuilder:
    """Minimal exact-byte-counting 65816 (a16i16) instruction emitter."""

    def __init__(self) -> None:
        self.lines: list[str] = []
        self.offset: int = 0
        self.labels: dict[str, int] = {}
        self.branches: list[tuple[int, str]] = []

    def label(self, name: str) -> None:
        self.labels[name] = self.offset
        self.lines.append(f"{name}:")

    def op(self, text: str, size: int) -> None:
        self.lines.append(f"        {text}")
        self.offset += size

    def br(self, mnemonic: str, target: str) -> None:
        self.branches.append((self.offset, target))
        self.lines.append(f"        {mnemonic:<7s} {target}")
        self.offset += 2

    def mul_const(self, factor: int, tmp_dp: str, *, initial_shift: int = 0) -> None:
        """Multiply unsigned A (already scaled by 2**initial_shift) by factor / 2**initial_shift."""
        if factor % (1 << initial_shift) != 0:
            raise ValueError(f"factor {factor} is not divisible by 1<<{initial_shift}")
        mult = factor >> initial_shift
        if mult <= 0:
            raise ValueError(f"invalid multiply factor: {factor}")
        bits = [i for i in range(16) if mult & (1 << i)]
        cur = 0
        if len(bits) == 1:
            for _ in range(bits[0]):
                self.op("asl", 1)
            return
        # Accumulate low-to-high bits into tmp_dp using shift-add.
        first = bits[0]
        for _ in range(first):
            self.op("asl", 1)
        cur = first
        self.op(f"sta     {tmp_dp}", 2)
        for bit in bits[1:-1]:
            for _ in range(bit - cur):
                self.op("asl", 1)
            cur = bit
            self.op("clc", 1)
            self.op(f"adc     {tmp_dp}", 2)
            self.op(f"sta     {tmp_dp}", 2)
            # Re-derive would lose A, so use repeated shift only for 2-bit factors or reload.
            raise ValueError(f"unsupported >2-bit multiply factor {mult} for {factor}")
        for _ in range(bits[-1] - cur):
            self.op("asl", 1)
        self.op("clc", 1)
        self.op(f"adc     {tmp_dp}", 2)

    def check_branches(self) -> None:
        for at, target in self.branches:
            delta = self.labels[target] - (at + 2)
            if not -128 <= delta <= 127:
                raise ValueError(f"branch to {target} out of range ({delta} bytes)")


def _emit_cell_lookup(
    asm: _AsmBuilder,
    grid: ClearGrid,
    coord_sym: str,
    grid_sym: str,
    miss_label: str,
) -> None:
    """Emit O(1) cell->box_id*12 lookup into X; branches to miss_label if outside or 0."""
    cols_off = len(grid.column_ids)
    step = grid.step
    if step == 0x0400:
        mask_hi, pre_shift = 0x00FC, 2
    elif step == 0x0200:
        mask_hi, pre_shift = 0x00FE, 1
    else:
        raise ValueError(f"unsupported clear-grid step: {step:#x}")

    # Y coordinate -> cy * nx in w_mid
    asm.op(f"lda     a:::{coord_sym}+2", 3)
    asm.op("sec", 1)
    asm.op(f"sbc     #.loword({grid.y0} * ${step:04X})", 3)
    asm.op(f"cmp     #({grid.ny} * ${step:04X})", 3)
    asm.br("bcs", miss_label)
    asm.op("xba", 1)
    asm.op(f"and     #${mask_hi:04X}", 3)
    if grid.nx % (1 << pre_shift) == 0:
        asm.mul_const(grid.nx, "z:::w_mid", initial_shift=pre_shift)
    else:
        for _ in range(pre_shift):
            asm.op("lsr", 1)
        asm.mul_const(grid.nx, "z:::w_mid", initial_shift=0)
    asm.op("sta     z:::w_mid", 2)

    # X coordinate -> cy * nx + cx -> col_id
    asm.op(f"lda     a:::{coord_sym}", 3)
    asm.op("sec", 1)
    asm.op(f"sbc     #.loword({grid.x0} * ${step:04X})", 3)
    asm.op(f"cmp     #({grid.nx} * ${step:04X})", 3)
    asm.br("bcs", miss_label)
    asm.op("xba", 1)
    asm.op(f"and     #${mask_hi:04X}", 3)
    for _ in range(pre_shift):
        asm.op("lsr", 1)
    asm.op("clc", 1)
    asm.op("adc     z:::w_mid", 2)
    asm.op("tax", 1)
    asm.op(f"lda     f:{grid_sym},x", 4)
    asm.op("and     #$00ff", 3)
    asm.br("beq", miss_label)
    asm.mul_const(grid.nz, "z:::w_mid", initial_shift=0)
    asm.op("sta     z:::w_mid", 2)

    # Z coordinate -> col_id * nz + cz -> box_id
    asm.op(f"lda     a:::{coord_sym}+4", 3)
    asm.op("sec", 1)
    asm.op(f"sbc     #.loword({grid.z0} * ${step:04X})", 3)
    asm.op(f"cmp     #({grid.nz} * ${step:04X})", 3)
    asm.br("bcs", miss_label)
    asm.op("xba", 1)
    asm.op(f"and     #${mask_hi:04X}", 3)
    for _ in range(pre_shift):
        asm.op("lsr", 1)
    asm.op("clc", 1)
    asm.op("adc     z:::w_mid", 2)
    asm.op("tax", 1)
    asm.op(f"lda     f:{grid_sym}+{cols_off},x", 4)
    asm.op("and     #$00ff", 3)
    asm.br("beq", miss_label)
    # X = box_id * 12 (boxes start at ClearBoxes - 12 for 1-based box_id).
    asm.op("asl", 1)
    asm.op("asl", 1)
    asm.op("sta     z:::w_mid", 2)
    asm.op("asl", 1)
    asm.op("adc     z:::w_mid", 2)
    asm.op("tax", 1)


def emit_clear_grid_asm(
    grid: ClearGrid,
    *,
    prefix: str,
    include_point_clear: bool,
) -> tuple[list[str], int]:
    """Emit near trace-clear subroutine (+ optional far PointClear) and binary tables."""
    grid_sym = f"{prefix}ClearGrid"
    boxes_sym = f"{prefix}ClearBoxes"
    trace_sym = f"{prefix}ClearTrace"
    point_sym = "PointClear"
    asm = _AsmBuilder()

    # TraceClear (near JSR/RTS): checks w_from cell + 6 biased segment bounds.
    # Returns C=1 if proven empty, C=0 on miss. Preserves Y.
    # Split early/late miss stubs keep every relative branch within +/-90 bytes.
    asm.label(f"{prefix}TraceMissEarly")
    asm.op("clc", 1)
    asm.op("rts", 1)
    asm.label(trace_sym)
    _emit_cell_lookup(asm, grid, "w_from", grid_sym, f"{prefix}TraceMissEarly")
    for idx, axis in enumerate((4, 2, 0)):
        lo_off = idx * 4
        hi_off = lo_off + 2
        asm.op(f"lda     z:::w_biased_from_dp+{axis}", 2)
        asm.op(f"cmp     f:{boxes_sym}-12+{lo_off},x", 4)
        asm.br("bcc", f"{prefix}TraceMiss")
        asm.op(f"lda     f:{boxes_sym}-12+{hi_off},x", 4)
        asm.op(f"cmp     z:::w_biased_to_dp+{axis}", 2)
        asm.br("bcc", f"{prefix}TraceMiss")
    asm.op("sec", 1)
    asm.op("rts", 1)
    asm.label(f"{prefix}TraceMiss")
    asm.op("clc", 1)
    asm.op("rts", 1)

    if include_point_clear:
        # PointClear (far JSL/RTL): checks w_result cell + 3 biased point bounds.
        # Split early/late miss stubs keep every relative branch within +/-85 bytes.
        asm.label(f"{prefix}PointMissEarly")
        asm.op("clc", 1)
        asm.op("rtl", 1)
        asm.label(point_sym)
        _emit_cell_lookup(asm, grid, "w_result", grid_sym, f"{prefix}PointMissEarly")
        for idx, axis in enumerate((4, 2, 0)):
            lo_off = idx * 4
            hi_off = lo_off + 2
            asm.op(f"lda     a:::w_result+{axis}", 3)
            asm.op("eor     #$7fff", 3)
            asm.op("sta     z:::w_mid", 2)
            asm.op(f"cmp     f:{boxes_sym}-12+{lo_off},x", 4)
            asm.br("bcc", f"{prefix}PointMiss")
            asm.op(f"lda     f:{boxes_sym}-12+{hi_off},x", 4)
            asm.op("cmp     z:::w_mid", 2)
            asm.br("bcc", f"{prefix}PointMiss")
        asm.op("sec", 1)
        asm.op("rtl", 1)
        asm.label(f"{prefix}PointMiss")
        asm.op("clc", 1)
        asm.op("rtl", 1)

    asm.check_branches()
    code_size = asm.offset
    lines = list(asm.lines)
    lines.append(f"{grid_sym}:")
    raw_grid = grid.column_ids + grid.columns
    for i in range(0, len(raw_grid), 16):
        chunk = ", ".join(f"${b:02X}" for b in raw_grid[i : i + 16])
        lines.append(f"        .byte   {chunk}")
    lines.append(f"{boxes_sym}:")
    for i in range(0, len(grid.box_bytes), 12):
        words = unpack_from("<6H", grid.box_bytes, i)
        lines.append("        .word   " + ", ".join(f"${w:04X}" for w in words))
    total_size = code_size + len(raw_grid) + len(grid.box_bytes)
    lines.append(
        f'.assert * - {prefix}TraceMissEarly = {total_size}, error, "E1M2 {grid.hull_kind} clear grid size changed"'
    )
    return lines, total_size
