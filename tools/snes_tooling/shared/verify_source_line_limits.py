"""Enforce the repository's 2,048-line first-party source policy.

The scan is limited to paths in Git's index. Vendored checkouts under
``github/`` are outside the active first-party policy. Generated example
``Data`` trees and the canonical generated camera table are also excluded, as
are the two example build-tree conventions. There are no per-source exceptions
or grandfathered limits.
"""

from __future__ import annotations

from snes_tooling import Workspace

import argparse
import subprocess
import time
from dataclasses import dataclass
from pathlib import Path, PurePosixPath
from typing import Sequence


WORKSPACE = Workspace.discover().root
MAX_SOURCE_LINES = 2_048
SOURCE_SUFFIXES = frozenset(
    {
        ".asm",
        ".bat",
        ".c",
        ".cc",
        ".cfg",
        ".cmd",
        ".cmake",
        ".cpp",
        ".cs",
        ".cxx",
        ".go",
        ".h",
        ".hh",
        ".hpp",
        ".hxx",
        ".i",
        ".inc",
        ".java",
        ".js",
        ".jsx",
        ".lua",
        ".make",
        ".mk",
        ".ps1",
        ".psm1",
        ".py",
        ".pyi",
        ".rs",
        ".s",
        ".sgs",
        ".sh",
        ".ts",
        ".tsx",
        ".toml",
    }
)
SOURCE_NAMES = frozenset(("CMakeLists.txt", "Makefile"))
EXCLUDED_ROOTS = frozenset(("github",))
EXCLUDED_BUILD_TREES = frozenset((".build", ".build_libsfx"))
GENERATED_SOURCE = PurePosixPath("src/snes_quake/CameraQ6Tables.i")


class SourceLineLimitError(ValueError):
    """Raised when one or more active first-party sources exceed the limit."""


@dataclass(frozen=True)
class SourceLineCount:
    path: str
    lines: int


def _git(workspace: Path, *arguments: str) -> bytes:
    process = subprocess.run(
        ("git", "-C", str(workspace), "-c", "core.quotepath=false", *arguments),
        check=False,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
    )
    if process.returncode:
        detail = process.stderr.decode("utf-8", errors="replace").strip()
        raise RuntimeError(f"git {' '.join(arguments)} failed: {detail}")
    return process.stdout


def repository_root(workspace: Path) -> Path:
    output = _git(workspace.resolve(), "rev-parse", "--show-toplevel")
    return Path(output.decode("utf-8").strip()).resolve()


def _is_source(path: PurePosixPath) -> bool:
    if path.name in SOURCE_NAMES or path.suffix.lower() in SOURCE_SUFFIXES:
        return True
    return (
        len(path.parts) > 1
        and path.parts[0] == "tools"
        and not path.suffix
        and not path.name.startswith(".")
    )


def _exclusion(path: PurePosixPath) -> str | None:
    parts = path.parts
    if not parts:
        return None
    if parts[0] in EXCLUDED_ROOTS:
        return parts[0]
    if path == GENERATED_SOURCE:
        return "generated"
    if len(parts) >= 3 and parts[0] == "src" and parts[2] == "Data":
        return "generated"
    if parts[0] == "src" and any(
        part in EXCLUDED_BUILD_TREES for part in parts[1:]
    ):
        return "build"
    return None


def tracked_source_line_counts(
    workspace: Path = WORKSPACE,
) -> tuple[SourceLineCount, ...]:
    """Return sorted physical line counts for tracked active first-party source."""
    root = repository_root(workspace)
    raw_paths = _git(root, "ls-files", "--cached", "-z", "--")
    relative_paths = sorted(
        {
            value.decode("utf-8", errors="surrogateescape")
            for value in raw_paths.split(b"\0")
            if value
        }
    )
    result: list[SourceLineCount] = []
    for relative in relative_paths:
        source_path = PurePosixPath(relative)
        if _exclusion(source_path) is not None or not _is_source(source_path):
            continue
        absolute = root.joinpath(*source_path.parts)
        if not absolute.is_file():
            continue
        result.append(
            SourceLineCount(
                path=source_path.as_posix(),
                lines=len(absolute.read_bytes().splitlines()),
            )
        )
    return tuple(result)


def verify_source_line_limits(
    workspace: Path = WORKSPACE,
) -> tuple[SourceLineCount, ...]:
    counts = tracked_source_line_counts(workspace)
    violations = tuple(item for item in counts if item.lines > MAX_SOURCE_LINES)
    if violations:
        detail = "\n".join(
            f"{item.path}: {item.lines} lines (limit {MAX_SOURCE_LINES})"
            for item in violations
        )
        raise SourceLineLimitError(f"first-party source line limit exceeded:\n{detail}")
    return counts


def parse_args(argv: Sequence[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--workspace", type=Path, default=WORKSPACE)
    return parser.parse_args(argv)


def main(argv: Sequence[str] | None = None) -> int:
    started = time.perf_counter()
    args = parse_args(argv)
    try:
        counts = verify_source_line_limits(args.workspace)
    except (OSError, RuntimeError, ValueError) as error:
        print(
            f"ERROR source line limits: {error} "
            f"elapsed={time.perf_counter() - started:.3f}s"
        )
        return 1
    largest = max(counts, key=lambda item: (item.lines, item.path), default=None)
    maximum = (
        "no source files"
        if largest is None
        else f"maximum {largest.lines}/{MAX_SOURCE_LINES} at {largest.path}"
    )
    print(
        f"PASS source line limits: {len(counts)} files, {maximum} "
        f"elapsed={time.perf_counter() - started:.3f}s"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
