"""Compile the authored START lava contents and fireball emitter positions."""

from fractions import Fraction
from functools import lru_cache
from math import ceil, floor, lcm
from pathlib import Path
from struct import iter_unpack, pack

from snes_tooling.quake.quake_bsp_assets import lump_data, lump_ranges


_LAVA = -5
_DRY = -1
_NODE_BYTES = 16
_AXIAL = {(1, 0, 0): 0, (0, 1, 0): 2, (0, 0, 1): 4}


def _integer_plane(plane, origin):
    *normal, distance, _ = plane
    scale = min(abs(value) for value in normal if value)
    fractions = [Fraction(value / scale).limit_denominator(64) for value in normal]
    divisor = lcm(*(value.denominator for value in fractions))
    coefficients = tuple(int(value * divisor) for value in fractions)
    scale /= divisor
    if any(abs(value / scale - coefficient) > 0.0001
           for value, coefficient in zip(normal, coefficients, strict=True)):
        raise ValueError("START lava plane normal exceeds the authored rational grid")
    normalized_distance = distance / scale
    grid_distance = round(normalized_distance)
    if abs(normalized_distance - grid_distance) > 0.002:
        raise ValueError("START lava plane distance exceeds the authored integer grid")
    relative = grid_distance - sum(c * value for c, value in zip(coefficients, origin, strict=True))
    # The integer dot is in Q4. The separating plane belongs to the front child.
    return (*coefficients, ceil(relative * 16))


def start_hazards(bsp, entities, models):
    origin = tuple((models[0][axis] + models[0][axis + 3]) * .5 for axis in range(3))
    lumps = lump_ranges(bsp)
    leaves = tuple(iter_unpack("<ii6h2H4B", lump_data(bsp, lumps, 10)))
    nodes = tuple(iter_unpack("<ihh6h2H", lump_data(bsp, lumps, 5)))
    planes = tuple(iter_unpack("<4fi", lump_data(bsp, lumps, 1)))
    records = {}

    @lru_cache(None)
    def visit(node):
        if node < 0:
            return _LAVA if leaves[~node][0] == _LAVA else _DRY
        plane, front, back = nodes[node][:3]
        front, back = visit(front), visit(back)
        if front == back:
            return front
        row = (*_integer_plane(planes[plane], origin), front, back)
        return records.setdefault(row, len(records))

    root = visit(models[0][9])
    lava = [leaf for leaf in leaves if leaf[0] == _LAVA]
    if not lava or root < 0 or len(records) * _NODE_BYTES >= 32768:
        raise ValueError("invalid START lava point-contents tree")
    lower = [floor((min(leaf[2 + axis] for leaf in lava) - base) * 16)
             for axis, base in enumerate(origin)]
    upper = [ceil((max(leaf[5 + axis] for leaf in lava) - base) * 16)
             for axis, base in enumerate(origin)]
    if not all(-32768 <= lo <= hi < 32767 for lo, hi in zip(lower, upper, strict=True)):
        raise ValueError("START lava bounds exceed signed Q4")
    emitters = []
    for number, entity in enumerate(entities, 1):
        if entity.get("classname") != "misc_fireball" or int(entity.get("spawnflags", "0")) & 512:
            continue
        position = tuple(map(float, entity["origin"].split()))
        position_q4 = [round((axis - base) * 16) for axis, base in zip(position, origin, strict=True)]
        speed = int(entity.get("speed", "0")) or 1000
        emitters.append(dict(entityNumber=number, originQ4=position_q4, speed=speed))
    if [(row["entityNumber"], row["speed"]) for row in emitters] != [(55, 600), (124, 600), (125, 600)]:
        raise ValueError("the stock START fireball emitter roster changed")
    return dict(lava=dict(root=root, nodes=list(records), minQ4=lower, maxQ4=upper),
                emitters=emitters, projectileModel="progs/lavaball.mdl")


def hazard_outputs(hazards):
    lava = hazards["lava"]
    constants = dict(QC_START_LAVA_ROOT=lava["root"] * _NODE_BYTES,
                     QC_START_FIREBALL_EMITTERS=len(hazards["emitters"]))
    for axis, lo, hi in zip("XYZ", lava["minQ4"], lava["maxQ4"], strict=True):
        constants[f"QC_START_LAVA_{axis}_MIN"] = lo
        constants[f"QC_START_LAVA_{axis}_SPAN"] = hi - lo + 1
    data = bytearray()
    for nx, ny, nz, distance, front, back in lava["nodes"]:
        axis = _AXIAL.get((nx, ny, nz), 6)
        if axis < 6:
            if not -32768 <= distance <= 32767:
                # The dot still fits a signed dword when the separating plane
                # lies outside the native coordinate range.
                axis = 6
            else:
                distance = (distance & 65535) ^ 32768
        children = [index * _NODE_BYTES if index >= 0 else index for index in (front, back)]
        data.extend(pack("<hhHhhhi", *children, axis, nx, ny, nz, distance))
    constants["QC_START_FIREBALL_ORIGINS"] = len(data)
    for emitter in hazards["emitters"]:
        data.extend(pack("<4h", *emitter["originQ4"], emitter["speed"] * 16 // 20))
    constants["QC_START_HAZARD_BYTES"] = len(data)
    include = "".join(f"{key} = {value}\n" for key, value in constants.items()).encode("ascii")
    return include, {Path("QuakeBSPStartHazards.bin"): bytes(data)}
