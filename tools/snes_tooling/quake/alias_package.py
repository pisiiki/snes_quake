"""Checked QBA asset access, including layout-independent relocation proofs."""
from __future__ import annotations

import hashlib
import json
import re
import struct
from pathlib import Path


ROW = struct.Struct("<BBHBBH")
SPRITE = struct.Struct("<BBHBBBBBBhh")
GROUP = struct.Struct("<HHB")


def constants(path: Path) -> dict[str, int]:
    result = {}
    for name, value in re.findall(r"^\s*(\w+)\s*=\s*(\$[0-9a-fA-F]+|-?\d+)\s*(?:;[^\n]*)?$",
                                  path.read_text(), re.MULTILINE):
        result[name] = int(value[1:], 16) if value.startswith("$") else int(value)
    return result


class AliasPackage:
    def __init__(self, directory: Path):
        self.directory = directory
        self.metadata = json.loads((directory / "QuakeBSPAliasAssets.json").read_text())
        self.defines = constants(directory / "QuakeBSPAliasAssets.i")
        # Relocation checks can compare a pre-rename package with a new one.
        for key in ("ROW", "ROW_COUNT", "FACING_COUNT", "FACING_RECORD_BYTES", "FACING_BANK", "FACING_ADDRESS"):
            old = "BSP_ALIAS_FLY_" + key
            if old in self.defines:
                current = "BSP_ALIAS_" + ("VIEW_" if key.startswith("ROW") else "") + key
                if self.defines.setdefault(current, self.defines[old]) != self.defines[old]:
                    raise ValueError(f"inconsistent alias constants: {old} and {current}")
        self.physical = self.metadata["format"]["storagePhysicalHalfbanks"]
        self.chunks = []
        for index in range(self.metadata["format"]["chunkCount"]):
            name = f"QuakeBSPAliasRuntime{index}.bin"
            payload = (directory / name).read_bytes()
            expected = self.metadata["outputs"][name]
            if len(payload) != 32768 or hashlib.sha256(payload).hexdigest() != expected["sha256"]:
                raise ValueError(f"alias asset does not match its inventory: {name}")
            self.chunks.append(payload)

    def location(self, bank: int, address: int) -> tuple[int, int]:
        if bank >= 0x80:
            bank &= 0x7F  # S-CPU LoROM mirror used by rotation constants.
        physical = (bank if bank < 0x40 else (bank - 0x60) * 2 + 64 + (address >> 15))
        if physical not in self.physical:
            raise ValueError("alias pointer leaves its reserved banks")
        return self.physical.index(physical), address & 0x7FFF

    def read(self, bank: int, address: int, length: int) -> bytes:
        if length == 0:
            return b""
        chunk, offset = self.location(bank, address)
        if chunk >= len(self.chunks) or length < 0 or offset + length > 32768:
            raise ValueError("alias read crosses a halfbank")
        return self.chunks[chunk][offset:offset + length]

    def named(self, name: str, length: int) -> bytes:
        return self.read(self.defines[name + "_BANK"], self.defines[name + "_ADDRESS"], length)

    def semantic_hash(self) -> str:
        """Hash every referenced row, sprite, facing and rotation value, without pointers."""
        d = self.defines
        h = hashlib.sha256()
        def add(payload: bytes):
            h.update(struct.pack("<I", len(payload)))
            h.update(payload)
        for name in ("ASSET_VERSION", "ROW_COUNT", "VIEW_ROW", "VIEW_ROW_COUNT",
                     "VIEW_COUNT", "SPRITE_COUNT", "STATIC_STATE_COUNT", "FACING_COUNT"):
            add(struct.pack("<I", d["BSP_ALIAS_" + name]))
        add(self.named("BSP_ALIAS_STATIC_STATES", d["BSP_ALIAS_STATIC_STATE_COUNT"] * 8))
        add(self.named("BSP_ALIAS_FACING", d["BSP_ALIAS_FACING_COUNT"] * 2))
        for name, length in (("BASES", 512), ("PHASES", d["BSP_ALIAS_VIEW_ROW"] * 2)):
            address = d[f"BSP_ALIAS_ROTATION_{name}_CPU_ADDRESS"]
            add(self.read(address >> 16, address & 65535, length))
        rows = self.named("BSP_ALIAS_ROW_DIRECTORY", d["BSP_ALIAS_ROW_COUNT"] * ROW.size)
        for bank, count, address, gb, gc, ga in ROW.iter_unpack(rows):
            add(self.read(bank, address, count * 8))
            groups = bytearray()
            for _ in range(gc):
                header = self.read(gb, ga, GROUP.size)
                tokens = GROUP.unpack(header)[2]
                groups += header + self.read(gb, ga + GROUP.size, tokens)
                ga += GROUP.size + tokens
            add(bytes(groups))
        sprites = self.named("BSP_ALIAS_SPRITE_DIRECTORY", d["BSP_ALIAS_SPRITE_COUNT"] * SPRITE.size)
        for entry in SPRITE.iter_unpack(sprites):
            bank, model, address, width, height, *rest = entry
            add(struct.pack("<7H2h", model, width, height, *rest))
            add(self.read(bank, address, width * height))
        return h.hexdigest()


def verify_alias_relocation(previous: Path, current: Path) -> dict:
    old, new = AliasPackage(previous), AliasPackage(current)
    before, after = old.semantic_hash(), new.semantic_hash()
    if before != after:
        raise ValueError("alias relocation changes referenced rendering data")
    return {"schema": "quake-alias-relocation-proof-v1", "semanticSha256": after,
            "rows": old.defines["BSP_ALIAS_ROW_COUNT"],
            "sprites": old.defines["BSP_ALIAS_SPRITE_COUNT"],
            "previousMetadataSha256": hashlib.sha256((previous / "QuakeBSPAliasAssets.json").read_bytes()).hexdigest(),
            "currentMetadataSha256": hashlib.sha256((current / "QuakeBSPAliasAssets.json").read_bytes()).hexdigest()}
