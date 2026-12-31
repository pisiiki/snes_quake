"""Compile the shared QuakeC host around a separately loaded episode map."""

from dataclasses import replace
from hashlib import sha256
from pathlib import Path
from struct import iter_unpack, pack, pack_into

from snes_tooling.quake.quake_bsp_assets import lump_data, lump_ranges, parse_entities
from snes_tooling.quake.quake_brush_replay import BrushEntityState, CanonicalBrushRow
from snes_tooling.quake.quakec_gameplay import (
    ENTITY_FIELDS, ENTITY_STRIDE, Program, _word, build_gameplay, radius_edicts, sparse_initial,
)
from snes_tooling.quake.quakec_grunt import GruntReference
from snes_tooling.quake import quakec_patrol
from snes_tooling.quake.quakec_knight import KNIGHT_MODEL, pack_roster, spawn_roster
from snes_tooling.quake.quakec_shell_pickups import PickupReference, floor_drop


def _stock_template(archive, *, include_knights=False, carry_weapons=False):
    bsp = archive.read("maps/e1m1.bsp")
    lumps = lump_ranges(bsp)
    models = tuple(iter_unpack("<9f7i", lump_data(bsp, lumps, 14)))
    entities = parse_entities(lump_data(bsp, lumps, 0))
    brushes = tuple(BrushEntityState(i, int(e["model"][1:]) + 1,
        int(e["model"][1:]), 0, (0., 0., 0.), (0., 0., 0.))
        for i, e in enumerate(entities, 1) if e.get("model") in ("*1", "*2", "*3", "*4"))
    row = CanonicalBrushRow(0, 0, 0, 0., None, ())
    _, include, metadata, payloads = build_gameplay(
        archive, bsp, entities, models, row, brushes, cover_soldier_cooldown=carry_weapons,
        include_exit=False, include_knights=include_knights, carry_weapons=carry_weapons,
    )
    constants = {key: int(value) for line in include.decode("ascii").splitlines()
                 for key, value in (line.split(" = "),)}
    return constants, metadata, payloads


def build_basic_gameplay(archive, bsp, entities, models, row, brushes, *, map_name=""):
    include_knights = any(entity["classname"] == "monster_knight" for entity in entities)
    campaign = map_name in ("e1m2", "e1m3")
    constants, stock, payloads = _stock_template(
        archive, include_knights=include_knights, carry_weapons=campaign)
    program = Program(archive.read("progs.dat"))
    if campaign:
        constants["QC_CAMPAIGN_ITEMS"] = 1
    solid_ids = tuple(sorted({b.inline_model for b in brushes
        if entities[b.entity_number - 1]["classname"] not in ("func_illusionary", "func_water")}))
    drop = floor_drop(bsp, models[0][10],
                      supporting_roots=tuple(models[i][10] for i in solid_ids))
    spawn = GruntReference(program, models, archive, drop) if include_knights else PickupReference(
        program, models, archive, drop)
    spawn.add(0, {"classname": "worldspawn"})
    spawn.add(1, {"classname": "player", "health": 100})
    shells = spawn.spawn_shells(entities, expected_count=None, all_skills=map_name == "e1m2")
    if len(shells) > 16:
        raise ValueError("basic gameplay supports at most 16 shell pickup triggers")
    first_slot = 4 + len(shells)
    grunt_start = first_slot * ENTITY_STRIDE
    actors = spawn_roster(spawn, entities, first_slot, castle=map_name == "e1m2") if include_knights else []
    knights = [actor for actor in actors if actor["model"] == KNIGHT_MODEL]
    drop_slot = first_slot + len(actors)
    original = payloads[Path("QuakeBSPQuakeCEdicts.bin")]
    edicts = bytearray(grunt_start if knights else grunt_start + ENTITY_STRIDE)
    edicts[:2 * ENTITY_STRIDE] = original[:2 * ENTITY_STRIDE]
    # Reuse the hash-qualified stock item callback/model/string encoding. The
    # map supplies placement and trigger bounds, independently of this ABI.
    shell_template = original[4*ENTITY_STRIDE:5*ENTITY_STRIDE]
    for i, shell in enumerate(shells):
        at = (4+i) * ENTITY_STRIDE
        edicts[at:at+ENTITY_STRIDE] = shell_template
        # item_shells supplies aflag=20/40; the shared ammo_touch callback
        # consumes this scalar. Its opaque nonzero VM model handle means
        # visible; the independent BSP sprite records select the authored
        # small/large model and are hidden through the shell bitmask.
        pack_into("<H", edicts, at+program.fields["aflag"][1]*2, shell["amount"]*64)
    start = next(e for e in entities if e["classname"] == "info_player_start")
    origin = tuple(map(float, start["origin"].split()))
    hull_origin = tuple(round((models[0][i]+models[0][i+3])*.5) - (22 if i == 2 else 0)
                        for i in range(3))
    for axis in range(3):
        word = round((origin[axis]-hull_origin[axis]) * 8)
        pack_into("<H", edicts, ENTITY_STRIDE+constants["QC_FIELD_ORIGIN"]+2*axis, word & 0xffff)
    constants = {key: value for key, value in constants.items()
                 if not key.startswith("QC_SHELL_") or key in ("QC_SHELL_COUNT", "QC_SHELL_SOUND")}
    constants.update(QC_BASIC_GAMEPLAY=1, QC_HAS_PUSHERS=0,
        QC_ENTRANCE_COUNT=0, QC_ENTRANCE_INIT_OFFSET=0,
        QC_ENTRANCE_INIT_TARGET=0, QC_ENTRANCE_INIT_BYTES=0,
        QC_EDICT_BYTES=(drop_slot + 1) * ENTITY_STRIDE, QC_SHELL_COUNT=len(shells),
        QC_GRUNT=grunt_start, QC_GRUNT_DROP=drop_slot * ENTITY_STRIDE,
        QC_GRUNT_COUNT=0, QC_GRUNT_INIT_WORDS=0)
    for i, shell in enumerate(shells):
        for axis, lower, upper in zip("XYZ", shell["triggerEyeMinQ4"], shell["triggerEyeMaxQ4"], strict=True):
            constants[f"QC_SHELL_{i}_{axis}_MIN"] = lower
            constants[f"QC_SHELL_{i}_{axis}_MAX"] = upper
    payloads[Path("QuakeBSPQuakeCEdicts.bin")] = bytes(edicts)
    payloads[Path("QuakeBSPQuakeCGruntFields.bin")] = b""
    payloads[Path("QuakeBSPGruntFrames.bin")] = bytes(90)
    metadata = {**stock, "schema": "quake-basic-gameplay-v1",
        "bspSha256": sha256(bsp).hexdigest(), "edictsBytes": constants["QC_EDICT_BYTES"],
        "buttonEntity": None, "doorEntity": None, "stockTrace": [],
        "stockEntranceDoors": [], "entranceTrigger": None, "stockEntranceTrace": [],
        "stockGrunts": [], "stockGrunt": None,
        "stockShells": {**stock["stockShells"], "boxes": shells},
        "scope": {"movers": "authored-static", "monsterAi": False,
                  "walk": True, "jump": True, "shotgun": True, "shellPickups": True}}
    if knights:
        spawn.string_ids = metadata.pop("knightStringIds")
        roster, fields = pack_roster(
            spawn, actors, hull_origin, ENTITY_FIELDS, _word, ENTITY_STRIDE)
        payloads[Path("QuakeBSPQuakeCEdicts.bin")] = bytes(edicts) + roster
        payloads[Path("QuakeBSPQuakeCGruntFields.bin")] = fields
        from snes_tooling.quake.quake_grunt_assets import knight_frame_rows
        payloads[Path("QuakeBSPGruntFrames.bin")] = knight_frame_rows()
        constants.update(QC_GRUNT_COUNT=len(actors), QC_GRUNT_INIT_WORDS=len(fields) // 2)
        metadata.update(stockGrunts=actors, stockGrunt=actors[0], stockKnights=knights)
        if map_name == "e1m2":
            from snes_tooling.quake.quake_grunt_assets import castle_frame_rows
            corners = quakec_patrol.pack_corners(spawn.path_corners, hull_origin)
            constants.update(QC_PATROL_TOKEN=quakec_patrol.TOKEN_BASE, QC_PATROL_TABLE=len(fields))
            payloads[Path("QuakeBSPQuakeCGruntFields.bin")] += corners
            constants.update(radius_edicts(actors))
            for kind, model in (("SOLDIER", "progs/soldier.mdl"), ("OGRE", "progs/ogre.mdl"),
                                ("FIEND", "progs/demon.mdl"), ("SCRAG", "progs/wizard.mdl")):
                first = next(actor["slot"] for actor in actors if actor["model"] == model)
                constants[f"QC_{kind}_FIRST"] = first * ENTITY_STRIDE
            constants["QC_CASTLE_PACK_COUNT"] = (
                constants["QC_FIEND_FIRST"] - constants["QC_SOLDIER_FIRST"]) // ENTITY_STRIDE
            payloads[Path("QuakeBSPGruntFrames.bin")] = castle_frame_rows(constants)
        metadata["scope"]["monsterAi"] = True
    if campaign:
        payloads[Path("QuakeBSPQuakeCInitSparse.bin")] = sparse_initial(
            payloads[Path("QuakeBSPQuakeCGlobals.bin")] + edicts[:grunt_start])
    if map_name in ("e1m2", "e1m4"):
        from snes_tooling.quake.quake_liquid_hull import liquid_hull

        water, packed = liquid_hull(
            bsp, (*hull_origin[:2], hull_origin[2] + 22), fractional_planes=True)
        metadata["stockLiquids"] = water
        constants.update(QC_LIQUID_ROOT=water["root"] * 16, QC_LIQUID_CEILING=water["ceilingQ4"])
        constants.setdefault("QC_FIELD_RADSUIT_FINISHED", 2 * program.fields["radsuit_finished"][1])
        payloads[Path("QuakeBSPLiquids.bin")] = packed
    # Inline models retain their signon poses. Only the subsequently merged
    # pickup visibility states belong to this frame's mutable brush row.
    rows = (replace(row, index=0, brushes=()),)
    has_machinery = map_name in ("e1m2", "e1m3", "e1m4")
    if has_machinery:
        from snes_tooling.quake.quake_e1m2_machinery import (
            add_e1m2_alerts, add_e1m2_pose_rows, build_e1m2_machinery,
            e1m2_machinery_constants, e1m2_machinery_outputs,
        )

        builder = build_e1m2_machinery
        key_kind = "silverKey"
        if map_name == "e1m3":
            from snes_tooling.quake.quake_e1m3_machinery import build_e1m3_machinery
            builder = build_e1m3_machinery
            key_kind = "goldKey"
        elif map_name == "e1m4":
            from snes_tooling.quake.quake_e1m4_machinery import build_e1m4_machinery

            builder = build_e1m4_machinery
        machinery = builder(program, archive, models, entities, drop)
        if map_name == "e1m2":
            from snes_tooling.quake.quake_e1m2_secret import add_castle_panel
            from snes_tooling.quake.quake_e1m2_trap import add_castle_trap
            from snes_tooling.quake.quakec_ambush import compile_ambushes

            machinery["ambushes"] = compile_ambushes(spawn, entities, actors, hull_origin, constants)
            add_e1m2_alerts(machinery, entities, models, actors)
            add_castle_trap(machinery, entities, models)
            add_castle_panel(machinery, entities, models, program)
            from snes_tooling.quake.quake_e1m2_audio import castle_emitters, castle_mover_cues

            ambience, emitters = castle_emitters(entities, hull_origin)
            metadata["castleEmitters"] = emitters
            constants["QC_CASTLE_EMITTERS"] = len(emitters)
            payloads[Path("QuakeBSPCastleAmbience.bin")] = ambience
            from snes_tooling.quake.quake_start_torches import CASTLE_FLAMES, torch_roster
            flames = torch_roster(archive, bsp, entities, models, families=CASTLE_FLAMES)
            payloads[Path("QuakeBSPCastleFlamePoses.bin")] = b"".join(
                pack("<H3h", 0xfe00 + constants["QC_CASTLE_FLAME_BASE"] +
                     (6 if a["model"] == CASTLE_FLAMES[1][1] else 0), *a["renderOriginQ2"])
                for a in flames
            )
            payloads[Path("QuakeBSPCastleMoverAudio.bin")] = castle_mover_cues(
                entities, machinery, models, hull_origin)
            constants["QC_ALERT_THINK"] = program.function_ids["FoundTarget"]
        rows = add_e1m2_pose_rows(rows, brushes, machinery)
        from snes_tooling.quake.quake_start_ambient import key_actor

        metadata["stockExitMachinery"] = machinery
        metadata["staticAmbientMdls"] = [key_actor(machinery[key_kind], models)]
        metadata["scope"]["movers"] = "authored-route-machinery"
        payloads.update(e1m2_machinery_outputs(machinery))
        if knights or campaign:
            from snes_tooling.quake.quake_grunt_assets import KNIGHT_FRAMES
            key = metadata["staticAmbientMdls"][0]
            key_row = len(KNIGHT_FRAMES) if knights else 0
            constants.update(QC_KNIGHT_KEY_ROW=key_row, QC_KNIGHT_KEY_YAW=key["yaw"])
            if campaign:
                constants["QC_SPIKE_ROW"] = key_row + 1
            if map_name == "e1m2":
                add_castle_items(archive, bsp, entities, models, program, drop, constants, metadata)
            constants.update({f"QC_KNIGHT_KEY_{axis}": coordinate
                              for axis, coordinate in zip("XYZ", key["renderOriginQ2"], strict=True)})
    include = "".join(f"{key} = {value}\n" for key, value in constants.items()).encode("ascii")
    if has_machinery:
        include += e1m2_machinery_constants(machinery)
    return rows, include, metadata, payloads


def add_castle_items(archive, bsp, entities, models, program, drop, constants, metadata):
    """Use the level's actual solid submodels for the stock droptofloor callbacks."""
    from snes_tooling.quake.quakec_armor import armor_constants, stock_armor
    from snes_tooling.quake.quakec_health_pickups import stock_health_boxes
    from snes_tooling.quake.quakec_nailgun import stock_nailgun
    from snes_tooling.quake.quakec_powerups import powerup_constants, stock_powerups
    from snes_tooling.quake.quakec_super_shotgun import stock_pickup

    args = archive, bsp, entities, models
    health = stock_health_boxes(*args, drop=drop)
    nails = stock_nailgun(*args, program, drop=drop)
    armor = stock_armor(*args, program, drop=drop)
    row = constants["QC_SPIKE_ROW"] + 1
    constants.update(armor_constants(armor, row, program))
    powers = stock_powerups(*args, program, row + len(armor), drop=drop)
    constants.update(powerup_constants(powers, program))
    shotgun = stock_pickup(*args, program, row + len(armor) + len(powers), drop=drop)
    constants.update(QC_PICKUP_NOTICES=4, QC_E1M2_NAIL_COUNT=len(nails["boxes"]), QC_SSG_ROW=shotgun["spriteRow"],
                     QC_SSG_AMOUNT=shotgun["amount"])
    for i, item in enumerate(nails["boxes"]):
        prefix = f"QC_NAIL_PICKUP_{i}_"
        constants[prefix + "AMOUNT"] = item["amount"]
        for axis, lo, hi in zip("XYZ", item["triggerEyeMinQ4"], item["triggerEyeMaxQ4"], strict=True):
            constants[prefix + axis + "_MIN"] = lo
            constants[prefix + axis + "_MAX"] = hi
    for axis, pos, lo, hi in zip("XYZ", shotgun["renderOriginQ2"], shotgun["triggerEyeMinQ4"],
                                 shotgun["triggerEyeMaxQ4"], strict=True):
        constants[f"QC_SSG_{axis}"] = pos
        constants[f"QC_SSG_{axis}_MIN"] = lo
        constants[f"QC_SSG_{axis}_MAX"] = hi
    metadata.update(stockHealth={"boxes": health}, stockNailgun=nails, stockArmor=armor,
                    stockPowerups=powers, stockSuperShotgun=dict(pickup=shotgun,
                    **metadata["campaignWeapons"]["superShotgun"]))
