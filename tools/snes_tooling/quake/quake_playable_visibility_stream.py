"""Build guarded face visibility rows for a playable MSU archive."""
from __future__ import annotations

from dataclasses import dataclass, replace
import json
from pathlib import Path
import struct

import numpy as np

from snes_tooling.quake.quake_bsp_assets import decompress_pvs, zero_run_encode
from snes_tooling.quake.quake_playable_layout import HALFBANK
from snes_tooling.quake.quake_playable_relocation import (
    POSITIVE_AXES, WORLD_FACE, WORLD_NODE, WORLD_PLANE, WORLD_PVS, integer_definitions,
)


@dataclass(frozen=True)
class VisibilityStream:
    payload: bytes
    row_count: int
    row_bytes: int
    stride: int
    liquid_planes: tuple[tuple[int, int], ...] = ()
    sparse: bool = False
    remap: bool = False

    def without_backfaces(self, data: Path) -> VisibilityStream:
        """Remove only faces the packet selector rejects throughout a camera leaf."""
        if self.sparse:
            raise ValueError("backface filtering requires dense visibility")
        lower, upper = _leaf_camera_bounds(data, self.row_count)
        faces = tuple(WORLD_FACE.iter_unpack((data / "QuakeBSPWorldFaces.bin").read_bytes()))
        planes = tuple(WORLD_PLANE.iter_unpack((data / "QuakeBSPWorldFacePlanes.bin").read_bytes()))
        if len(planes) != len(faces) or self.row_bytes != (len(faces) + 7) // 8:
            raise ValueError("invalid face visibility planes")
        ordinary = np.array([face[-1] == 0 for face in faces])
        normals = np.array(planes, dtype=np.int32)
        positive = np.maximum(normals[:, :3].T, 0)
        negative = np.minimum(normals[:, :3].T, 0)
        payload = bytearray(self.payload)
        # Both banks use the same camera leaf. Preserve source PVS telemetry
        # and leaf zero (the all-visible fallback), even for liquid unions.
        rows = np.frombuffer(payload, dtype=np.uint8).reshape(-1, self.row_count, self.stride)
        for leaf in range(1, self.row_count):
            lo, hi = lower[leaf], upper[leaf]
            if (lo > hi).any():
                continue
            minimum = lo @ positive + hi @ negative - normals[:, 3]
            maximum = hi @ positive + lo @ negative - normals[:, 3]
            # PacketScanCompareFacePlane takes the signed low word. Keep
            # equality and any interval that can cross the signed boundary.
            reject = ordinary & (minimum > 0) & (maximum <= 32767)
            rows[:, leaf, 4:4 + self.row_bytes] &= np.packbits(~reject, bitorder="little")
        return replace(self, payload=bytes(payload))

    def as_sparse(self, data: Path | None = None) -> VisibilityStream:
        """Retain the row seek, metadata and tail. Store only nonempty groups."""
        groups, tail = divmod(self.row_bytes + (4 if data else 0), 4)
        banks = 2 if self.liquid_planes else 1
        if (self.sparse or self.stride != 1024 or len(self.payload) != banks * self.row_count * self.stride
                or self.row_bytes <= 0 or self.row_count <= 0 or self.row_count * 2 > 0x2000
                or tail not in (0, 1) or 6 + 5 * groups > self.stride):
            raise ValueError("invalid sparse visibility dimensions")
        page_sets = _vertex_pages(data, self.row_bytes) if data else None
        output = bytearray(len(self.payload))
        for start in range(0, len(output), self.stride):
            body = start + 4
            row = self.payload[body:body + self.row_bytes]
            if page_sets:
                row = _unused_pages(row, page_sets) + row
            output[start:body] = self.payload[start:body]
            output[body] = row[-1] if tail == 1 else 0
            cursor = body + 2
            for index in range(groups):
                group = row[4 * index:4 * index + 4]
                if any(group):
                    output[cursor] = index
                    output[cursor + 1:cursor + 5] = group
                    cursor += 5
            output[body + 1] = (cursor - body - 2) // 5
        return replace(self, payload=bytes(output), sparse=True, remap=data is not None)

    def include(self, offset: int) -> bytes:
        # Archive header, then two stored bytes for each source byte.
        seek = 64 + 2 * offset
        if not 0 <= seek < seek + 2 * len(self.payload) <= 1 << 32:
            raise ValueError("visibility stream escapes the MSU seek range")
        return (
            "PLAYABLE_VISIBILITY_STREAM = 1\n"
            "VISIBILITY_STREAM_REQUEST = $51E1\n"
            f"VISIBILITY_STREAM_SEEK = ${seek:08X}\n"
            f"VISIBILITY_STREAM_SHIFT = {self.stride.bit_length()}\n"
            f"VISIBILITY_STREAM_ROW_COUNT = {self.row_count}\n"
            f"VISIBILITY_STREAM_ROW_BYTES = {self.row_bytes}\n"
            + ("VISIBILITY_STREAM_SPARSE = 1\n" if self.sparse else "")
            + ("VISIBILITY_STREAM_REMAP = 1\n" if self.remap else "")
            + _contact_branch(self.liquid_planes)
        ).encode("ascii")


def _leaf_camera_bounds(data: Path, count: int):
    """Conservative bounds on the signed camera Q2 coordinates in ViewMatrix.sgs."""
    fields = integer_definitions((data / "QuakeBSPScene.i").read_text(encoding="utf-8"))
    nodes = tuple(WORLD_NODE.iter_unpack((data / "QuakeBSPWorldNodes.bin").read_bytes()))
    planes = tuple(WORLD_PLANE.iter_unpack((data / "QuakeBSPWorldPlanes.bin").read_bytes()))
    lower = np.full((count, 3), 512, dtype=np.int32)
    upper = np.full((count, 3), -513, dtype=np.int32)
    pending = [(fields["BSP_WORLD_ROOT_NODE"], [-512] * 3, [511] * 3)]
    seen = set()
    while pending:
        node, lo, hi = pending.pop()
        if node < 0:
            leaf = ~node
            if leaf >= count:
                raise ValueError("camera leaf outside visibility directory")
            lower[leaf] = np.minimum(lo, lower[leaf])
            upper[leaf] = np.maximum(hi, upper[leaf])
            continue
        if node in seen or node >= len(nodes):
            raise ValueError("invalid camera BSP tree")
        seen.add(node)
        plane, front, back, _, _ = nodes[node]
        x, y, z, distance = planes[plane]
        axis = POSITIVE_AXES.get((x, y, z))
        front_lo, back_hi = lo.copy(), hi.copy()
        # Only tighten for exact axial tests where signed 16*q2 - d fits.
        # Both inline and ordinary nodes send equality to the back child.
        if axis and abs(distance) <= 32767 - 16 * 512:
            split = distance // 16
            front_lo[axis - 1] = max(lo[axis - 1], split + 1)
            back_hi[axis - 1] = min(hi[axis - 1], split)
        pending.extend(((front, front_lo, hi), (back, lo, back_hi)))
    return lower, upper


def _vertex_pages(data: Path, row_bytes: int) -> list[int]:
    """Map each packed face to all touched full pages of the vertex remap."""
    from snes_tooling.quake.analyze_quake_bsp_packets import WORLD_FACE_RECORD

    fields = integer_definitions((data / "QuakeBSPScene.i").read_text(encoding="utf-8"))
    vertices = fields["BSP_WORLD_VERTEX_COUNT"]
    page_size = vertices // 32
    faces = (data / "QuakeBSPWorldFaces.bin").read_bytes()
    packed = b"".join((data / f"QuakeBSPWorldIndices{i}.bin").read_bytes() for i in range(2))
    indices = [i for i, in struct.iter_unpack("<H", packed)]
    if (not page_size or max(indices) >= vertices or len(faces) != fields["BSP_WORLD_FACE_COUNT"] * WORLD_FACE_RECORD.size
            or (fields["BSP_WORLD_FACE_COUNT"] + 7) // 8 != row_bytes):
        raise ValueError("invalid visibility remap topology")
    pages = []
    for first, count, *_ in WORLD_FACE_RECORD.iter_unpack(faces):
        if first + count > len(indices):
            raise ValueError("visibility face escapes the world index table")
        mask = 0
        for vertex in indices[first:first + count]:
            mask |= 1 << (vertex // page_size)
        # The GSU always clears the final partial page.
        pages.append(mask & 0xFFFFFFFF)
    return pages


def _unused_pages(row: bytes, page_sets: list[int]) -> bytes:
    """A zero mask requests the original full clear, including for a missing group."""
    unused = 0xFFFFFFFF
    for offset, bits in enumerate(row):
        while bits:
            bit = bits & -bits
            unused &= ~page_sets[offset * 8 + bit.bit_length() - 1]
            bits ^= bit
    return unused.to_bytes(4, "little")


def _contact_branch(planes):
    if not planes:
        return ""
    lines = ["VISIBILITY_STREAM_HAS_CONTACTS = 1", ".macro BRANCH_IF_LIQUID_CONTACT target"]
    previous = None
    for axis, value in planes:
        if axis not in range(3) or value not in range(-512, 512):
            raise ValueError("liquid contact escapes the camera lattice")
        if axis != previous:
            lines.append(f"        VISIBILITY_CONTACT_AXIS GSU_PLAYABLE_CAMERA_Q2_{'XYZ'[axis]}")
            previous = axis
        lines.append(f"        VISIBILITY_CONTACT_TEST ${value & 0xFFFF:04X}, target")
    return "\n".join([*lines, ".endmacro", ""])


def _contact_rows(rows, stride, row_bytes, contacts):
    """Build the alternate bank from immutable guarded rows, never transitively."""
    alternate = bytearray(rows)
    count = len(rows) // stride
    for entry in contacts:
        leaf, sources = entry["packedLeaf"], entry["sourceLeaves"]
        if not 0 <= leaf < count or any(not 0 <= src < count for src in sources):
            raise ValueError("liquid contact escapes the visibility directory")
        bits = 0
        for src in (leaf, *sources):
            start = src * stride + 4
            bits |= int.from_bytes(rows[start:start + row_bytes], "little")
        row = bits.to_bytes(row_bytes, "little")
        offset = leaf * stride
        struct.pack_into("<HH", alternate, offset, len(zero_run_encode(row)), bits.bit_count())
        alternate[offset + 4:offset + 4 + row_bytes] = row
    return alternate


def build_visibility_stream(data: Path, *, liquid_contacts=False) -> VisibilityStream:
    fields = integer_definitions((data / "QuakeBSPScene.i").read_text(encoding="utf-8"))
    row_bytes = fields["BSP_WORLD_FACE_BITSET_BYTES"]
    row_count = fields["BSP_WORLD_VIS_LEAF_COUNT"] + 1
    first_bank = fields["BSP_WORLD_PVS_FIRST_GSU_ROM_BANK"]
    chunk_count = fields["BSP_WORLD_PVS_CHUNK_COUNT"]
    chunks = [(data / f"QuakeBSPWorldPVS{i}.bin").read_bytes() for i in range(chunk_count)]
    directory = (data / "QuakeBSPWorldPVSDirectory.bin").read_bytes()
    guard = (data / "QuakeBSPWorldPVSGuards.bin").read_bytes()
    if len(directory) != row_count * WORLD_PVS.size or not 0 < row_bytes < HALFBANK:
        raise ValueError("invalid world visibility directory or row width")
    guards = tuple(struct.iter_unpack("<HB", guard))
    if len(guards) != fields["BSP_WORLD_PVS_GUARD_RECORD_COUNT"] or any(
        index >= row_bytes or not mask for index, mask in guards
    ):
        raise ValueError("invalid world visibility guard")
    # A power-of-two stride needs no mutable index table or MMIO multiplier.
    stride = 1 << (row_bytes + 3).bit_length()
    rows = bytearray(row_count * stride)
    for leaf, (address, size, visible, bank, _flags) in enumerate(WORLD_PVS.iter_unpack(directory)):
        chunk, offset = bank - first_bank, address - HALFBANK
        if not 0 <= chunk < len(chunks) or not 0 <= offset < offset + size <= len(chunks[chunk]):
            raise ValueError(f"world visibility leaf {leaf} escapes its source chunk")
        row = bytearray(decompress_pvs(chunks[chunk][offset:offset + size], 0, row_bytes * 8))
        for index, mask in guards:
            row[index] |= mask
        if int.from_bytes(row, "little").bit_count() != visible:
            raise ValueError(f"world visibility leaf {leaf} disagrees with the guarded face count")
        start = leaf * stride
        struct.pack_into("<HH", rows, start, size, visible)
        rows[start + 4:start + 4 + row_bytes] = row
    planes = ()
    if liquid_contacts:
        world = json.loads((data / "QuakeBSPMetadata.json").read_bytes())["world"]
        pvs = world["packing"]["face_pvs"]
        planes = tuple(map(tuple, pvs["liquid_boundary_union"]["cameraPlanes"]))
        contacts = pvs["camera_leaf_union"]["liquidContactRows"]
        if not planes or not contacts or 2 * row_count > 65536:
            raise ValueError("invalid liquid contact visibility bank")
        rows.extend(_contact_rows(rows, stride, row_bytes, contacts))
    return VisibilityStream(bytes(rows), row_count, row_bytes, stride, planes)
