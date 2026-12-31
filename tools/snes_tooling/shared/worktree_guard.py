"""Fail fast when a checkout's build/preflight script targets a different HEAD worktree."""
from __future__ import annotations

from pathlib import Path
import subprocess


def _git_output(cwd: Path, *args: str) -> str | None:
    try:
        proc = subprocess.run(
            ["git", "-C", str(cwd), *args],
            capture_output=True,
            text=True,
            check=False,
        )
    except OSError:
        return None
    if proc.returncode != 0:
        return None
    text = proc.stdout.strip()
    return text or None


def _git_toplevel(path: Path) -> Path | None:
    anchor = path if path.is_dir() else path.parent
    raw = _git_output(anchor, "rev-parse", "--show-toplevel")
    return Path(raw).resolve() if raw else None


def require_matching_script_worktree(
    script_path: Path,
    target_worktree: Path,
    *,
    allow_mismatch: bool = False,
) -> None:
    """Reject invoking a script from one Git HEAD against a worktree at another HEAD."""
    if allow_mismatch:
        return
    resolved_script = Path(script_path).resolve()
    script_root = _git_toplevel(resolved_script)
    target_root = _git_toplevel(Path(target_worktree).resolve())
    if script_root is None or target_root is None or script_root == target_root:
        return
    script_head = _git_output(script_root, "rev-parse", "HEAD")
    target_head = _git_output(target_root, "rev-parse", "HEAD")
    if script_head is None or target_head is None or script_head == target_head:
        return
    try:
        rel_script = resolved_script.relative_to(script_root)
        suggested = target_root / rel_script
    except ValueError:
        suggested = target_root / resolved_script.name
    raise RuntimeError(
        f"Script checkout HEAD ({script_head[:9]} at {script_root}) differs from "
        f"--worktree HEAD ({target_head[:9]} at {target_root}). "
        f"Invoke {suggested} instead, or pass --allow-cross-worktree-script to override."
    )
