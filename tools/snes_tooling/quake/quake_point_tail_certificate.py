"""Derive whole-mover-tail bounds for the stock E1M1 collision hulls."""

from collections import Counter
from functools import cache
from hashlib import sha256
from itertools import product
from struct import iter_unpack

from snes_tooling.quake.quake_playable_footing import _plane_bounds
from snes_tooling.quake.quake_walk_hull import E1M1_EXIT_MOVER_SWEEPS


EMPTY = 0xFFFF
VISIT_LIMIT = 4096


def pack_column_masks(masks):
    """Use one nibble per column when the full set fits a small dictionary."""
    values = bytes(sorted(set(masks)))
    if len(values) > 16 or len(masks) % 2:
        return masks, b""
    codes = {mask: code for code, mask in enumerate(values)}
    packed = bytes(codes[low] | (codes[high] << 4)
                   for low, high in zip(masks[::2], masks[1::2], strict=True))
    return packed, values


def side_bounds(plane, low, high):
    coefficients, plane_low, plane_high = plane
    dot_low = dot_high = 0
    for coefficient, begin, end in zip(coefficients, low, high, strict=True):
        a, b = begin * coefficient, end * coefficient
        dot_low += min(a, b)
        dot_high += max(a, b)
    if min(dot_low, dot_low - plane_high) < -(1 << 31) or max(dot_high, dot_high - plane_low) >= 1 << 31:
        raise ValueError("point-tail proof would overflow the native distance")
    return dot_low >= plane_high, dot_high < plane_low


def cell_debts(nodes, planes, models, low, high, *, moving_axes=(2,)):
    first = repeated = stack = cumulative_splits = 0
    for model, next_model in zip(models, (*models[1:], {"root": EMPTY}), strict=True):
        continuation = next_model["root"]
        split_paths = {}

        @cache
        def depth(node):
            if node == continuation:
                return 0, 0
            if node >= 0x8000:
                return None
            if node % 6 or not model["nodeBegin"] <= node < model["nodeEnd"]:
                raise ValueError("point-tail child escapes its authored model")
            reference, front, back = nodes[node // 6]
            front_only, back_only = side_bounds(planes[reference], low, high)
            if front_only or back_only:
                result = depth(front if front_only else back)
                return (result[0] + 1, result[1]) if result is not None else None
            front_result, back_result = depth(front), depth(back)
            if front_result is None or back_result is None:
                return None
            # A plane can split only if the ray changes along its normal.
            split = any(planes[reference][0][axis] for axis in moving_axes)
            if split:
                split_paths[reference] = max(split_paths.get(reference, 0), front_result[0], back_result[0])
            return 1 + max(front_result[0], back_result[0]), split + max(front_result[1], back_result[1])

        result = depth(model["root"])
        if result is None:
            return None
        visits, extra_stack = result
        # Split points are fixed for one ray and the live intervals (lo, hi]
        # are disjoint. Therefore a plane can push only once, across all
        # entries to this model. Its saved interval resumes at a child, not
        # the root. Later models still inherit every potential interval.
        first += visits * (1 + cumulative_splits) + sum(split_paths.values())
        cumulative_splits += len(split_paths)
        repeated += visits
        stack += extra_stack
    # Reserve the additional EMPTY visits created by internal splits. Each
    # outer entry retains its original single EMPTY visit in the runtime path.
    return first + cumulative_splits, repeated, stack


def checked_mover_hull(raw_hull, meta, constants, gameplay):
    if (sha256(raw_hull).hexdigest() != meta["sha256"]
            or meta["positionFractionBits"] != 3 or meta["roots"][0] != 0):
        raise ValueError("point-tail certification requires the checked Q3 E1M1 hull")
    models = tuple(meta["modelRanges"][1:])
    if tuple(model["model"] for model in models[:5]) != (3, 4, 1, 2, 5):
        raise ValueError("point-tail model order changed")
    nodes = tuple(iter_unpack("<3H", raw_hull[:meta["nodes"] * 6]))
    planes = _plane_bounds(raw_hull, nodes, meta, constants, gameplay)
    return nodes, planes, models


def build_table(raw_hull, meta, constants, gameplay, minimum, maximum, cell_size, depth):
    nodes, planes, models = checked_mover_hull(raw_hull, meta, constants, gameplay)
    x_range, y_range, z_range = [range(a, b + 1) for a, b in zip(minimum, maximum, strict=True)]
    if len(z_range) != 8:
        raise ValueError("point-tail column requires eight height cells")
    table = bytearray()
    maximum_debts = [0, 0, 0]
    certified = 0
    for y, x in product(y_range, x_range):
        mask = 0
        for bit, z in enumerate(z_range):
            low = (x * cell_size, y * cell_size, z * cell_size - depth)
            high = ((x + 1) * cell_size - 1, (y + 1) * cell_size - 1, (z + 1) * cell_size - 1)
            if min(low) < -32768 or max(high) > 32767:
                raise ValueError("point-tail grid crosses a signed coordinate boundary")
            debts = cell_debts(nodes, planes, models, low, high)
            if debts is None or debts[0] >= VISIT_LIMIT or debts[2] > meta["stackEntries"]:
                continue
            mask |= 1 << bit
            certified += 1
            maximum_debts = [max(a, b) for a, b in zip(maximum_debts, debts, strict=True)]
        table.append(mask)
    if not certified:
        raise ValueError("point-tail grid did not certify any cells")
    return bytes(table), tuple(maximum_debts), certified


def build_walk_tail(raw_hull, meta, constants, gameplay):
    """Certify horizontal Q4 sweeps after E1M1's first exit mover guard."""
    if (sha256(raw_hull).hexdigest() != meta["sha256"]
            or meta["positionFractionBits"] != 4 or meta["roots"][0] != 0):
        raise ValueError("walk-tail certification requires the checked Q4 E1M1 hull")
    models = tuple(meta["modelRanges"])
    first_mover = next(iter(E1M1_EXIT_MOVER_SWEEPS))
    first = tuple(model["model"] for model in models).index(first_mover)
    nodes = tuple(iter_unpack("<3H", raw_hull[:meta["nodes"] * 6]))
    planes = _plane_bounds(raw_hull, nodes, meta, constants, gameplay)
    # Include two raw Q4 units for endpoint rounding at each cell boundary.
    planes = {key: (normal, low - 2, high + 2) for key, (normal, low, high) in planes.items()}
    cell = 128 * 16
    budget = 256
    rows = bytearray()
    stack = 0
    for y, x in product(range(-14, 14), range(-10, 10)):
        mask = 0
        for bit, z in enumerate(range(-4, 4)):
            low = (x * cell, y * cell, z * cell)
            high = tuple(value + cell - 1 for value in low)
            debts = cell_debts(nodes, planes, models[first:], low, high, moving_axes=(0, 1))
            if debts and debts[0] <= budget and debts[2] <= meta["stackEntries"]:
                mask |= 1 << bit
                stack = max(stack, debts[2])
        rows.append(mask)
    if not any(rows):
        raise ValueError("walk-tail grid did not certify any cells")

    # A nibble table fits the walk bank. Less frequent masks can safely use a
    # subset because a clear bit always returns to the ordinary hull path.
    selected = [0, *(mask for mask, _ in Counter(rows).most_common() if mask)][:16]
    selected.sort(key=lambda mask: (mask.bit_count(), mask), reverse=True)
    retained = bytes(next(mask for mask in selected if mask & row == mask) for row in rows)
    packed, dictionary = pack_column_masks(retained)
    if len(packed) != 280 or len(dictionary) > 16 or not dictionary:
        raise ValueError("walk-tail grid escaped its packed cartridge slot")
    return packed + dictionary, budget, stack
