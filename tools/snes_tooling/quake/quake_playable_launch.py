"""Choose one bounded worker plan for the playable build entry points."""
from contextlib import contextmanager
import os
import sys

from snes_tooling.quake.quake_mdl_schedule import (
    ADDRESS_ENV, AUTH_ENV, COARSE_MAX_WINDOW, COARSE_PARALLEL_ENV,
    COARSE_WORKERS_ENV, FINE_PARALLEL_ENV, PREFETCH_ENV,
    shared_mdl_pool, worker_count,
)
from snes_tooling.shared.host_resources import physical_core_budget


def _proof_flag(environment, key, automatic):
    value = environment.get(key, str(int(automatic)))
    if value not in ("0", "1"):
        raise ValueError(f"{key} must be 0 or 1")
    return value == "1"


def proof_plan(budget, environment, *, skip_fine=False, local=True):
    """Use one pool; keep at least half the workers available for other map work."""
    if not local:
        return 0, False, 0, False
    workers = budget - min(5, budget // 8)
    suitable = workers >= 8
    coarse = _proof_flag(environment, COARSE_PARALLEL_ENV, suitable)
    fine = _proof_flag(environment, FINE_PARALLEL_ENV, suitable)
    if coarse and workers > 1:
        cap = min(COARSE_MAX_WINDOW, workers // 2)
        requested = environment.get(COARSE_WORKERS_ENV, str(cap))
        if requested not in tuple(map(str, range(1, COARSE_MAX_WINDOW + 1))):
            raise ValueError(f"{COARSE_WORKERS_ENV} must be an integer from 1 to {COARSE_MAX_WINDOW}")
        coarse_window = min(int(requested), workers - 1)
    else:
        coarse_window = 0
    stripes = fine and workers > 1 and not skip_fine
    prefetch = budget > 1 and not skip_fine and not stripes
    return workers, stripes, coarse_window, prefetch


@contextmanager
def _environment(updates):
    previous = {key: os.environ.get(key) for key in updates}
    try:
        for key, value in updates.items():
            if value is None:
                os.environ.pop(key, None)
            else:
                os.environ[key] = value
        yield
    finally:
        for key, value in previous.items():
            if value is None:
                os.environ.pop(key, None)
            else:
                os.environ[key] = value


def run_scheduled(operation, options, *, local):
    """Only delegate to workers imported from the checkout supplying the build."""
    budget = worker_count()
    skip_fine = bool(options.get("sources_only") or options.get("cpu_assembly_only"))
    workers, fine, coarse, prefetch = proof_plan(budget, os.environ, skip_fine=skip_fine, local=local)
    print(
        f"Playable build scheduling: workers={workers} coarse={coarse} "
        f"fine={'stripes' if fine else 'prefetch' if prefetch else 'serial'}",
        file=sys.stderr,
    )
    flags = {
        COARSE_PARALLEL_ENV: str(int(bool(coarse))),
        COARSE_WORKERS_ENV: str(coarse) if coarse else None,
        FINE_PARALLEL_ENV: str(int(fine)),
        ADDRESS_ENV: None,
        AUTH_ENV: None,
        PREFETCH_ENV: None,
    }
    with _environment(flags):
        if not workers:
            return operation(**options)
        with shared_mdl_pool(workers=workers, prefetch_fine=prefetch) as connection, \
                _environment(connection), physical_core_budget(budget - int(prefetch)):
            return operation(**options)
