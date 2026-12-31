"""Shared mover indexing for generated map data and collision proofs."""


def collision_lanes(movers):
    """Keep the original mover indices, then the extra axes in model order."""
    return [*movers, *(axis for mover in movers for axis in mover.get("extraAxes", ()))]
