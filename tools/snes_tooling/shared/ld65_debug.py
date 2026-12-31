"""Parsers for the ld65 debug-record and VICE-label output formats."""

from __future__ import annotations

import gzip
import re
from collections.abc import Iterable, Mapping
from pathlib import Path


FIELD_PATTERN = re.compile(
    r'(?:^|,)([A-Za-z][A-Za-z0-9_]*)=(?:"((?:\\.|[^"])*)"|([^,]*))'
)
LABEL_PATTERN = re.compile(
    r"^\s*(?P<tag>[A-Za-z]+)\s+"
    # ld65 prints the exclusive end of a bank ending at $FFFFFF without padding.
    r"(?P<address>[0-9A-Fa-f]{6}|[0-9A-Fa-f]{8}|1000000(?=\s+\.__\S+_LAST__\s*$))\s+"
    r"\.(?P<name>\S+)\s*$"
)
LABEL_RECORD_TAG = "al"


def parse_ld65_labels(
    text: str,
    *,
    source: str = "label text",
    names: Iterable[str] | None = None,
) -> dict[str, int]:
    """Parse strict ld65 ``-Ln`` output into unprefixed label names.

    Blank lines and surrounding whitespace are accepted. Exported label names
    retain embedded dots. Scoped ``@`` and generated ``LOCAL-MACRO`` labels
    are omitted because ``-Ln`` does not preserve enough scope information to
    distinguish repeated local names. ld65 2.19 sanitizes the latter to
    ``LOCAL_MACRO``, so both spellings are recognized. Identical duplicate
    exported records are harmless, while an exported label assigned more than
    one address is rejected.
    """
    selected = None if names is None else frozenset(names)
    labels: dict[str, int] = {}
    first_lines: dict[str, int] = {}
    for line_number, line in enumerate(text.splitlines(), start=1):
        if not line.strip():
            continue

        match = LABEL_PATTERN.fullmatch(line)
        if match is None:
            raise ValueError(f"malformed ld65 label record in {source}:{line_number}")
        if match.group("tag") != LABEL_RECORD_TAG:
            raise ValueError(
                f"unsupported ld65 label tag {match.group('tag')!r} "
                f"in {source}:{line_number}"
            )

        name = match.group("name")
        address = int(match.group("address"), 16)
        if name.startswith("@") or name.startswith(("LOCAL-MACRO", "LOCAL_MACRO")):
            continue
        if selected is not None and name not in selected:
            continue
        previous = labels.get(name)
        if previous is not None and previous != address:
            raise ValueError(
                f"conflicting ld65 label {name!r} in {source}:{line_number}: "
                f"0x{address:08X} differs from 0x{previous:08X} "
                f"on line {first_lines[name]}"
            )
        if previous is None:
            labels[name] = address
            first_lines[name] = line_number
    return labels


def load_ld65_labels(path: Path) -> dict[str, int]:
    """Load an ld65 ``-Ln`` file as strict UTF-8 and parse its labels."""
    label_path = Path(path)
    return parse_ld65_labels(
        label_path.read_text(encoding="utf-8"), source=str(label_path)
    )


def load_required_ld65_labels(path: Path, required: Iterable[str]) -> dict[str, int]:
    """Load only requested labels while tolerating unrelated address-space clashes."""
    label_path = Path(path)
    names = tuple(required)
    labels = parse_ld65_labels(
        label_path.read_text(encoding="utf-8"),
        source=str(label_path),
        names=names,
    )
    return require_ld65_labels(labels, names, source=str(label_path))


def require_ld65_labels(
    labels: Mapping[str, int],
    required: Iterable[str],
    *,
    source: str = "symbol file",
) -> dict[str, int]:
    """Select required labels, reporting every missing name together."""
    names = tuple(required)
    missing = [name for name in names if name not in labels]
    if missing:
        raise ValueError(f"{source} lacks required labels: {', '.join(missing)}")
    return {name: labels[name] for name in names}


def parse_debug_int(value: object) -> int:
    if isinstance(value, bool):
        raise ValueError(f"invalid ld65 integer {value!r}")
    if isinstance(value, int):
        return value
    if isinstance(value, str):
        try:
            return int(value, 0)
        except ValueError as error:
            raise ValueError(f"invalid ld65 integer {value!r}") from error
    raise ValueError(f"invalid ld65 integer {value!r}")


def unescape_debug_string(value: str) -> str:
    return value.replace(r'\"', '"').replace(r"\\", "\\")


def parse_debug_record(text: str) -> tuple[str, dict[str, str]] | None:
    line = text.rstrip("\r\n")
    if not line or "\t" not in line:
        return None

    kind, payload = line.split("\t", 1)
    fields: dict[str, str] = {}
    for match in FIELD_PATTERN.finditer(payload):
        quoted, plain = match.group(2), match.group(3)
        fields[match.group(1)] = (
            unescape_debug_string(quoted) if quoted is not None else plain.strip()
        )
    return kind, fields


def load_debug_records(path: Path, *, kinds: Iterable[str] | None = None) -> dict[str, list[dict[str, str]]]:
    """Load selected ld65 record kinds; absent kinds stay absent, as in a full read."""
    if not path.is_file():
        raise FileNotFoundError(path)

    if path.suffix.lower() == ".gz":
        with gzip.open(path, "rt", encoding="utf-8", errors="replace") as debug_file:
            contents = debug_file.read()
    else:
        contents = path.read_text(encoding="utf-8", errors="replace")

    records: dict[str, list[dict[str, str]]] = {}
    # Skip unused line/span tables before allocating field dictionaries or
    # running the field regex. Match the complete tab-delimited kind.
    prefixes = None if kinds is None else tuple(kind + "\t" for kind in kinds)
    for text in contents.splitlines():
        if prefixes is not None and not text.startswith(prefixes):
            continue
        record = parse_debug_record(text)
        if record is None:
            continue
        kind, fields = record
        records.setdefault(kind, []).append(fields)
    return records
