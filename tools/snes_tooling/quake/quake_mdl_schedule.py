"""Share a bounded MDL frame-job pool across playable map subprocesses."""
from __future__ import annotations

from concurrent.futures import FIRST_COMPLETED, ProcessPoolExecutor, wait
from contextlib import contextmanager
from itertools import repeat
import multiprocessing
from multiprocessing.connection import Client, Listener
import os
from pathlib import Path
import secrets
from tempfile import TemporaryDirectory
from threading import Lock, Thread
import traceback

from snes_tooling.shared.host_resources import physical_core_count

ADDRESS_ENV = "SNES_QUAKE_MDL_POOL_ADDRESS"
AUTH_ENV = "SNES_QUAKE_MDL_POOL_AUTH"
PREFETCH_ENV = "SNES_QUAKE_E1M1_FINE_PREFETCH"
FINE_PARALLEL_ENV = "SNES_QUAKE_E1M1_FINE_PARALLEL"
COARSE_PARALLEL_ENV = "SNES_QUAKE_E1M1_COARSE_PARALLEL"
COARSE_WORKERS_ENV = "SNES_QUAKE_E1M1_COARSE_WORKERS"
COARSE_DEFAULT_WINDOW = 4
COARSE_MAX_WINDOW = 8


def coarse_support_parallel():
    return os.environ.get(COARSE_PARALLEL_ENV) == "1"


def coarse_height_window(capacity):
    """Choose the broker's coarse admission window, never its process count."""
    if not coarse_support_parallel():
        return 0
    value = os.environ.get(COARSE_WORKERS_ENV, str(COARSE_DEFAULT_WINDOW))
    if value not in tuple(map(str, range(1, COARSE_MAX_WINDOW + 1))):
        raise ValueError(f"{COARSE_WORKERS_ENV} must be an integer from 1 to {COARSE_MAX_WINDOW}")
    if capacity < 1:
        raise ValueError("the playable broker requires a positive worker capacity")
    return min(int(value), capacity)


def fine_support_parallel():
    return os.environ.get(FINE_PARALLEL_ENV) == "1"


def worker_count():
    # Windows wait handles limit ProcessPoolExecutor to 61 workers.
    affinity = getattr(os, "process_cpu_count", os.cpu_count)()
    cores = physical_core_count()
    count = min(cores, affinity or cores)
    return min(count, 61) if os.name == "nt" else count


def client_chunks(jobs):
    """Return None outside the playable pool; never silently bypass a dead pool."""
    address = os.environ.get(ADDRESS_ENV)
    if not address:
        return None
    authkey = bytes.fromhex(os.environ[AUTH_ENV])
    with Client(address, authkey=authkey) as connection:
        connection.send(("chunks", jobs))
        passed, value = connection.recv()
    if not passed:
        raise RuntimeError(f"playable MDL worker failed:\n{value}")
    return value


def prefetch_e1m1_fine_support(workspace, data):
    if os.environ.get(PREFETCH_ENV) != "1":
        return False
    authkey = bytes.fromhex(os.environ[AUTH_ENV])
    with Client(os.environ[ADDRESS_ENV], authkey=authkey) as connection:
        source = (str(Path(workspace).resolve()), str(Path(data).resolve()))
        connection.send(("e1m1-fine-support", source))
        passed, value = connection.recv()
    if not passed:
        raise RuntimeError(f"unable to schedule E1M1 fine support:\n{value}")
    return True


def client_fine_stripes(geometry, stripes):
    """Use the foreground builder's existing worker budget for proof work."""
    address = os.environ.get(ADDRESS_ENV)
    if not address or os.environ.get(PREFETCH_ENV) == "1":
        raise RuntimeError("experimental fine-support stripes require the playable pool without prefetch")
    authkey = bytes.fromhex(os.environ[AUTH_ENV])
    with Client(address, authkey=authkey) as connection:
        connection.send(("fine-support-stripes", (geometry, stripes)))
        passed, value = connection.recv()
    if not passed:
        raise RuntimeError(f"playable fine-support stripe failed:\n{value}")
    return value


def client_coarse_heights(geometry, roster, heights):
    address = os.environ.get(ADDRESS_ENV)
    if not address:
        raise RuntimeError("experimental coarse support requires the playable pool")
    authkey = bytes.fromhex(os.environ[AUTH_ENV])
    with Client(address, authkey=authkey) as connection:
        connection.send(("coarse-support-heights", (geometry, roster, heights)))
        passed, value = connection.recv()
    if not passed:
        raise RuntimeError(f"playable coarse-support height failed:\n{value}")
    return value


def _build_e1m1_fine_support(source):
    from snes_tooling.quake.quake_include_scalars import integer_definitions
    from snes_tooling.quake.quake_playable_footing import build_e1m1_fine_support

    workspace, data_dir = source
    data = Path(data_dir)
    hull = integer_definitions((data/"PlayableWalkHull.i").read_text(encoding="ascii"))
    previous = os.environ.get("SNES_WORKSPACE")
    try:
        os.environ["SNES_WORKSPACE"] = workspace
        # Same producer and same journal. The consumer still validates full key,
        # inputs and artifacts; it waits on the existing lock if we're not done.
        build_e1m1_fine_support(data, hull)
    finally:
        if previous is None:
            os.environ.pop("SNES_WORKSPACE", None)
        else:
            os.environ["SNES_WORKSPACE"] = previous


class _Coordinator:
    def __init__(self, executor, execute, *, coarse_window=0):
        self.executor = executor
        self.execute = execute
        self.coarse_window = coarse_window
        self.lock = Lock()
        self.pending = {}
        self.fine_support = None
        self.fine_source = None
        self.fine_stripes_requested = False
        self.coarse_heights_requested = False

    def futures(self, jobs):
        # Deduplicate across maps by the content and conversion inputs, not by
        # model name or request order. The chunk function is independent of name.
        with self.lock:
            pending = []
            for model, context, density, first, end in jobs:
                key = (context.model_key, context.cache_root, context.palette_words,
                       str(density), first, end)
                future = self.pending.get(key)
                if future is None:
                    future = self.executor.submit(
                        self.execute, (model, context, density, first, end))
                    self.pending[key] = future
                pending.append(future)
        return pending

    def prefetch(self, source):
        if self.fine_stripes_requested:
            raise ValueError("fine-support prefetch cannot run with experimental stripes")
        if self.fine_support is None:
            self.fine_source = source
            self.fine_support = self.executor.submit(_build_e1m1_fine_support, source)
        elif self.fine_source != source:
            raise ValueError("the playable build cannot prefetch from two staged sources")

    def fine_stripes(self, work):
        from snes_tooling.quake.quake_playable_footing import _prove_fine_cells

        geometry, stripes = work
        with self.lock:
            if self.fine_support is not None or self.fine_stripes_requested:
                raise ValueError("only one fine-support strategy may use the playable pool")
            self.fine_stripes_requested = True
        # The foreground only requests these after all map source producers
        # have joined. Reuse their idle workers, not another executor.
        return list(self.executor.map(_prove_fine_cells, repeat(geometry), stripes, chunksize=1))

    def coarse_heights(self, work):
        from snes_tooling.quake.quake_playable_footing import _prove_coarse_height

        geometry, roster, heights = work
        if not self.coarse_window:
            raise ValueError("experimental coarse support is disabled in this playable broker")
        with self.lock:
            if self.coarse_heights_requested:
                raise ValueError("only one E1M1 coarse proof may use the playable pool")
            self.coarse_heights_requested = True

        # The other map producers are still active. Retain the same shared
        # executor and keep their queue free of coarse work beyond this window.
        pending, results = set(), []
        remaining = iter(heights)

        def fill():
            while len(pending) < self.coarse_window:
                layer = next(remaining, None)
                if layer is None:
                    break
                pending.add(self.executor.submit(_prove_coarse_height, geometry, roster, layer))

        try:
            fill()
            while pending:
                done, pending = wait(pending, return_when=FIRST_COMPLETED)
                results.extend(future.result() for future in done)
                fill()
        finally:
            # Never keep adding jobs after a failed height. Already-running
            # jobs use immutable in-memory inputs and cannot publish anything.
            for future in pending:
                future.cancel()
        return results

    def send(self, connection, request):
        with connection:
            try:
                kind, value = request
                if kind == "chunks":
                    reply = (True, [future.result() for future in self.futures(value)])
                elif kind == "fine-support-stripes":
                    reply = (True, self.fine_stripes(value))
                elif kind == "coarse-support-heights":
                    reply = (True, self.coarse_heights(value))
                elif kind == "e1m1-fine-support":
                    with self.lock:
                        self.prefetch(value)
                    reply = (True, None)
                else:
                    raise ValueError(f"unknown playable pool request: {kind}")
            except Exception:
                reply = (False, traceback.format_exc())
            try:
                connection.send(reply)
            except (BrokenPipeError, EOFError, ConnectionResetError):
                # The corresponding source subprocess was interrupted; its
                # independent immutable cache results may still serve others.
                pass

    def serve(self, listener):
        clients = []
        while True:
            connection = listener.accept()
            try:
                jobs = connection.recv()
            except (BrokenPipeError, EOFError, ConnectionResetError):
                connection.close()
                continue
            if jobs is None:
                connection.close()
                break
            client = Thread(target=self.send, args=(connection, jobs))
            client.start()
            clients.append(client)
        for client in clients:
            client.join()


@contextmanager
def shared_mdl_pool(*, workers=None, prefetch_fine=False):
    """File/named-pipe IPC stays local to this invocation (no TCP listener)."""
    from snes_tooling.quake.quake_mdl_bakes import _retain_model_chunk

    capacity = workers or worker_count()
    coarse_window = coarse_height_window(capacity)
    authkey = secrets.token_bytes(32)
    family = "AF_PIPE" if os.name == "nt" else "AF_UNIX"
    with TemporaryDirectory(prefix="quake-mdl-pool-") as directory:
        address = (r"\\.\pipe\quake-mdl-" + secrets.token_hex(16) if os.name == "nt"
                   else str(Path(directory)/"socket"))
        with Listener(address, family=family, authkey=authkey) as listener, \
                ProcessPoolExecutor(max_workers=capacity,
                                    mp_context=multiprocessing.get_context("spawn")) as executor:
            coordinator = _Coordinator(executor, _retain_model_chunk, coarse_window=coarse_window)
            server = Thread(target=coordinator.serve, args=(listener,))
            server.start()
            try:
                yield {ADDRESS_ENV: address, AUTH_ENV: authkey.hex(),
                       PREFETCH_ENV: "1" if prefetch_fine else "0"}
            finally:
                with Client(address, family=family, authkey=authkey) as connection:
                    connection.send(None)
                server.join()
            if coordinator.fine_support is not None:
                coordinator.fine_support.result()
