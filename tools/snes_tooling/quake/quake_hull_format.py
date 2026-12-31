"""Packed hull constants and transforms shared by map generation and collision proofs.

This module stays independent of map generators. The proof cache already
hashes their exact outputs, including every hull and gameplay input.
"""

EMPTY = -1
SOLID = -2
NORMAL_SCALE = 1 << 14
NODE_BYTES = 6
PLANE_BYTES = 8
ENTRANCE_OWNER = {1: 2, 2: 4}
ENTRANCE_POINT_TERMINAL = {1: -5, 2: -6}
# Stock E1M1 route movers, in native pose-table order. Axis, minimum and
# maximum displacement are checked against the generated QuakeC stops.
E1M1_EXIT_MOVER_SWEEPS = {
    5: (0, -96, 0), 6: (0, 0, 94), 8: (1, -240, 0), 9: (1, -4, 0),
    25: (0, 0, 4), 26: (1, 0, 4), 27: (1, -4, 0), 29: (0, -136, 0),
    7: (2, -152, 0), 22: (2, -400, 0),
    15: (2, -66, 0), 17: (1, 0, 104), 19: (1, -4, 0),
    34: (2, -16, 0), 35: (2, -16, 0), 36: (2, -16, 0), 37: (2, -16, 0), 38: (1, -120, 0),
}
E1M1_EXIT_MOVER_AXES = {model: sweep[0] for model, sweep in E1M1_EXIT_MOVER_SWEEPS.items()}
EXIT_POINT_TERMINALS = {model: -32 - index for index, model in enumerate(E1M1_EXIT_MOVER_AXES)}
# Tags above the exit-team selectors name the two independent horizontal translations.
SECRET_MODELS = (10, 13, 14, 21, 23, 41, 43)
SECRET_SHOOT_TRIGGER_MODEL = 40
ORDINARY_SHOOT_TRIGGER_MODEL = 16
SECRET_SELECTOR_BASE = 128
SECRET_TERMINAL_BASE = -64
EXIT_MOVER_OWNER = 6
EXIT_MOVER_TRANSLATION_BOUND = max(max(-lo, hi) for _, lo, hi in E1M1_EXIT_MOVER_SWEEPS.values())
MOVER_TRANSLATION_BOUND = 232
PLANE_OFFSET_MASK = 0x1FF8
STATIC_PLANE_HIGH_BIT = 0x2000
AXIAL_MOVER_FLAG = 4


def secret_axis_translation_bounds(legs, axis, fraction_bits):
    """Conservatively quantize the complete authored secret-door sweep."""
    factor = 1 << (4 - fraction_bits)
    deltas = [leg["travelQ4"] for leg in legs if leg["axis"] == axis]
    low = sum(min(0, delta) for delta in deltas) // factor
    high = (sum(max(0, delta) for delta in deltas) + factor - 1) // factor
    return low, high


def static_plane_offset(reference):
    return (reference & PLANE_OFFSET_MASK) | ((reference & 2) << 12)


def static_plane_reference(offset):
    return (offset & PLANE_OFFSET_MASK) | ((offset & STATIC_PLANE_HIGH_BIT) >> 12)
