"""Atomic, content-verified progress for ordered, restartable build stages."""

from __future__ import annotations

import json
import os
import time
from contextlib import contextmanager
from pathlib import Path
from typing import Iterator

from snes_tooling.shared.evidence import ArtifactIdentity


def identity(path: Path) -> dict[str, object]:
    result = ArtifactIdentity.from_path(path, path.parent).as_dict()
    result["path"] = str(path.resolve())
    return result


def snapshot(directory: Path) -> dict[str, object]:
    return {
        p.name: identity(p) for p in sorted(directory.iterdir()) if p.is_file()
    }


@contextmanager
def exclusive(path: Path) -> Iterator[None]:
    """Use an OS lock, released even if the owning process is killed."""
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("a+b") as stream:
        stream.seek(0, os.SEEK_END)
        if stream.tell() == 0:
            stream.write(b"0")
            stream.flush()
        stream.seek(0)
        if os.name == "nt":
            import msvcrt

            msvcrt.locking(stream.fileno(), msvcrt.LK_NBLCK, 1)
        else:
            import fcntl

            fcntl.flock(stream, fcntl.LOCK_EX | fcntl.LOCK_NB)
        try:
            yield
        finally:
            stream.seek(0)
            if os.name == "nt":
                msvcrt.locking(stream.fileno(), msvcrt.LK_UNLCK, 1)
            else:
                fcntl.flock(stream, fcntl.LOCK_UN)


class StageJournal:
    """Reuse a verified prefix; preserve every attempt and failure."""

    def __init__(self, path: Path, output: Path, *, resume: bool) -> None:
        self.path = path.resolve()
        self.output = output.resolve()
        self.started = time.monotonic()
        if self.output == self.path.parent or self.output in self.path.parents:
            raise ValueError("journal must be outside generated outputs")
        if resume:
            self.document = json.loads(self.path.read_text(encoding="utf-8"))
            if (
                self.document.get("schema") != "verified-stage-journal-v1"
                or self.document.get("outputDirectory") != str(self.output)
            ):
                raise ValueError("journal schema or output directory does not match")
            if self.document.get("outputs") != snapshot(self.output):
                raise ValueError("generated outputs changed; resume rejected; use a new journal")
            for stage in self.document.get("stages", []):
                if stage.get("status") != "pass" or identity(Path(stage["log"]["path"])) != stage["log"]:
                    raise ValueError("completed-stage evidence changed; resume rejected")
        else:
            if self.path.exists():
                raise ValueError("journal already exists; use --resume or a new journal path")
            self.document = {
                "schema": "verified-stage-journal-v1",
                "outputDirectory": str(self.output),
                "outputs": snapshot(self.output),
                "stages": [],
                "attempts": [],
            }
        self.reusing = resume
        self.reused = 0

    def save(self) -> None:
        self.path.parent.mkdir(parents=True, exist_ok=True)
        temporary = self.path.with_name(self.path.name + ".tmp")
        temporary.write_text(
            json.dumps(self.document, indent=2, sort_keys=True) + "\n",
            encoding="utf-8",
        )
        os.replace(temporary, self.path)

    def begin(self, source: dict[str, object], scope: dict[str, object]) -> None:
        self.document["attempts"].append({"source": source, "scope": scope, "status": "running"})
        self.document["status"] = "running"
        self.save()

    def reusable(self, index: int, command: list[str], inputs: object) -> bool:
        stages = self.document["stages"]
        if self.reusing and index < len(stages):
            previous = stages[index]
            if previous["command"] == command and previous["inputs"] == inputs:
                self.reused += 1
                return True
        self.reusing = False
        if stages[index:]:
            self.document["attempts"][-1]["invalidatedStages"] = stages[index:]
        del stages[index:]
        self.save()
        return False

    def completed(self, command: list[str], inputs: object, elapsed: float, log: Path) -> None:
        outputs = snapshot(self.output)
        self.document["stages"].append({
            "command": command, "inputs": inputs, "outputs": outputs,
            "status": "pass", "elapsedSeconds": round(elapsed, 6), "log": identity(log),
            "attempt": len(self.document["attempts"]),
        })
        self.document["outputs"] = outputs
        self.save()

    def finish(self, status: str, error: str | None = None) -> None:
        # Do not bless partially written outputs when a stage fails.
        if status == "pass":
            self.document["outputs"] = snapshot(self.output)
        attempt = self.document["attempts"][-1]
        active = attempt.get("activeStage")
        if active and Path(active["logPath"]).is_file():
            active["log"] = identity(Path(active["logPath"]))
        attempt.update(status=status, error=error, reusedStages=self.reused,
                       elapsedSeconds=round(time.monotonic() - self.started, 6))
        self.document["status"] = status
        self.save()
