"""Lazy, content-addressed native/reference captures with verified single-flight reuse."""
from __future__ import annotations

import ast
import hashlib
import json
from pathlib import Path
import time
import uuid

from snes_tooling.shared.evidence import sha256_file
from snes_tooling.shared.stage_journal import exclusive


def key_for(identity):
    return hashlib.sha256(json.dumps(identity, sort_keys=True, separators=(',', ':'),
                                     allow_nan=False).encode()).hexdigest()


def verified_cached_directory(folder):
    """Recheck an immutable producer manifest without allowing implicit recapture."""
    folder = Path(folder).resolve()
    record = json.loads((folder.parent/'entry.json').read_text(encoding='utf-8'))
    def forbidden(_):
        raise ValueError('original capture cache is missing; refusing an implicit recapture')
    result = CaptureCache(folder.parent.parent).get_or_create(record['identity'],forbidden)
    if result['directory'] != folder or not result['reused']:
        raise ValueError('corpus does not refer to the verified cache attempt')
    return result['key']


def code_identity(entrypoints, tools_root):
    """Hash the local Python import closure, including deferred imports.

    Training-only changes do not invalidate native captures. Native runtime
    libraries, settings and asset inputs belong in the caller's identity too.
    """
    tools_root = Path(tools_root).resolve()
    pending = list(map(Path, entrypoints))
    found = {}
    while pending:
        path = pending.pop().resolve()
        if not path.is_file() or not path.is_relative_to(tools_root) or path in found:
            continue
        found[path] = sha256_file(path)
        tree = ast.parse(path.read_text(encoding='utf-8-sig'))
        names = []
        for node in ast.walk(tree):
            if isinstance(node, ast.Import):
                names.extend(a.name for a in node.names)
            elif isinstance(node, ast.ImportFrom):
                module = node.module or ''
                if node.level:
                    parts = list(path.relative_to(tools_root).with_suffix('').parts[:-node.level])
                    module = '.'.join(parts+([module] if module else []))
                names.append(module)
                names.extend(module+'.'+a.name for a in node.names if a.name != '*')
        for name in names:
            parts = name.split('.')
            base = tools_root.joinpath(*parts)
            pending.extend((base.with_suffix('.py'), base/'__init__.py'))
            pending.extend(tools_root.joinpath(*parts[:count])/'__init__.py'
                           for count in range(1, len(parts)))
    return {p.relative_to(tools_root).as_posix(): h for p, h in sorted(found.items())}


class CaptureCache:
    def __init__(self, root):
        self.root = Path(root).resolve()

    def get_or_create(self, identity, producer, *, lock_timeout=3600):
        started = time.monotonic()
        key = key_for(identity)
        entry = self.root/key
        entry.mkdir(parents=True, exist_ok=True)
        entry = entry.resolve()
        guard = exclusive(entry/'entry.lock')
        while True:
            try:
                guard.__enter__()
                break
            except OSError:
                if time.monotonic()-started >= lock_timeout:
                    raise TimeoutError('capture cache entry is still being produced')
                time.sleep(.1)
                guard = exclusive(entry/'entry.lock')
        try:
            manifest = entry/'entry.json'
            if manifest.is_file():
                record = json.loads(manifest.read_text(encoding='utf-8'))
                if record['identity'] != identity or record['key'] != key:
                    raise ValueError('capture cache identity mismatch')
                folder = (entry/record['directory']).resolve()
                if not folder.is_relative_to(entry):
                    raise ValueError('capture cache directory escapes its entry')
                for name, digest in record['artifacts'].items():
                    path = (folder/name).resolve()
                    if not path.is_relative_to(folder) or not path.is_file() or sha256_file(path) != digest:
                        raise ValueError('capture cache artifact changed: '+name)
                return dict(directory=folder, key=key, reused=True,
                            elapsedSeconds=time.monotonic()-started)
            folder = entry/('attempt-'+uuid.uuid4().hex)
            folder.mkdir()
            # Resolve after creation, just as on reuse. Windows can introduce
            # an extended-path prefix only once the long directory exists.
            folder = folder.resolve()
            producer(folder)
            artifacts = {p.relative_to(folder).as_posix(): sha256_file(p)
                         for p in sorted(folder.rglob('*')) if p.is_file()}
            if not artifacts:
                raise ValueError('capture producer returned no artifacts')
            record = dict(schema='quake-capture-cache-v1', key=key, identity=identity,
                          directory=folder.name, artifacts=artifacts,
                          elapsedSeconds=time.monotonic()-started)
            temp = manifest.with_suffix('.tmp.json')
            temp.write_text(json.dumps(record, indent=2)+'\n', encoding='utf-8', newline='\n')
            temp.replace(manifest)
            return dict(directory=folder, key=key, reused=False,
                        elapsedSeconds=time.monotonic()-started)
        finally:
            guard.__exit__(None, None, None)
