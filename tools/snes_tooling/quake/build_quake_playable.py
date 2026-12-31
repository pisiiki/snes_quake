"""Build the mandatory-MSU playable cartridge independently of demos."""
from __future__ import annotations

import argparse
from concurrent.futures import FIRST_EXCEPTION, ThreadPoolExecutor, wait
from dataclasses import replace
from hashlib import sha256
import json
import os
from pathlib import Path
import shutil
from struct import iter_unpack, pack, unpack_from
import subprocess
import sys
import time

_TOOLS_ROOT = str(Path(__file__).resolve().parents[2])
if _TOOLS_ROOT not in sys.path:
    sys.path.insert(0, _TOOLS_ROOT)
elif sys.path[0] != _TOOLS_ROOT:
    sys.path.remove(_TOOLS_ROOT)
    sys.path.insert(0, _TOOLS_ROOT)

from snes_tooling import Workspace
from snes_tooling.quake.build_quake_project import stage_target
from snes_tooling.quake.generate_quake_snes_weapon_sprites import PREFIX as WEAPON_PREFIX, build_live_outputs
from snes_tooling.quake.quake_bsp_assets import PakArchive, locate_quake_pak
from snes_tooling.quake.quake_bsp_validation import parse_cpu_symbols
from snes_tooling.quake.quake_playable_archive import binding_include, compose
from snes_tooling.quake.quake_playable_layout import LevelLayout, Placement, Span, read_spans, brush_vertex_group, cpu_address, HALFBANK, GSU_ROM_BYTES, ROM_BYTES
from snes_tooling.quake.quake_playable_layout import (
    PACKED_CAMERA_COLLISION_PREFIX, RomAllocationError, share_stock_quakec_program,
)
from snes_tooling.quake.quake_playable_maps import MAP_NAMES, config_for, id_for, read_tape_boot
from snes_tooling.quake import quake_mover_tail_rom as mover_tail
from snes_tooling.quake import quake_footing_band as footing_band
from snes_tooling.quake import quake_walk_empty_atlas as walk_empty
from snes_tooling.quake import quake_walk_impact_halfspace as walk_halfspace
from snes_tooling.quake.quake_playable_walk_hull import (
    COMPACT_POINT_MAPS, INLINE_WALK_MAPS, build_explobox_walk_resume,
    prepare_compact_point_hull, prepare_inline_walk_hull,
)
from snes_tooling.quake.quake_compiled_walk_hull import (
    SHOT_COMPILED_SEGMENT, build_walk_resume_grid, compile_e1m2_shot_resume,
    compile_e1m2_static_tree, compile_shot_resume, compile_walk_resume,
    e1m2_empty_node_weights,
)
from snes_tooling.quake.quake_playable_materials import plan_materials, replace_pixel_spans
from snes_tooling.quake.quake_playable_alias_budget import (
    compact_empty_alias_spans, compact_start_ambient_banks, split_live_sprite_tail,
)
from snes_tooling.quake.quake_playable_structural_budget import compact_brush_structure_spans
from snes_tooling.quake.quake_playable_link import prepare_module_files, require_segment_declarations
from snes_tooling.quake.quake_linked_vector_blocks import VECTOR_BLOCK_ROM_RESERVATION
from snes_tooling.quake.quake_linked_ai_blocks import ROM_BYTES as AI_BLOCK_BYTES, SEGMENT as AI_BLOCK_SEGMENT
from snes_tooling.quake.quakec_gameplay import sparse_initial
from snes_tooling.quake.quake_playable_validation import capture_module_manifest
from snes_tooling.quake.quake_status_hud import build_status_hud
from snes_tooling.quake.quake_status_hud_obj import pack_status_hud_overlays, textureless_display_palette
from snes_tooling.quake.quake_pickup_notice import (
    FONT_VRAM as PICKUP_FONT_VRAM, MAP_VRAM as PICKUP_MAP_VRAM, build_pickup_blend, build_pickup_display,
)
from snes_tooling.quake.quake_menu_font import build_runtime_menu_font
from snes_tooling.quake.quake_start_hub import hub_centerprints
from snes_tooling.quake.quake_face_colors import bake_face_colors, brush_material_location
from snes_tooling.quake.quake_weapon_obj import (
    OAM_PAD, alias_pixel_ranges, build_weapon_assets, centerprint_rows, encode_centerprints, encode_display_tints,
    encode_obj_assets, permute_alias_pixels,
    permute_colormap, permute_words,
)
from snes_tooling.quake.quake_playable_visibility_stream import build_visibility_stream
from snes_tooling.quake.quake_playable_world_lightmap import (
    build_resident_lightmaps, build_world_lightmap_plan, compact_stream_directory,
    pack_resident_lightmap_banks, select_general_resident_lightmaps,
)
from snes_tooling.quake.quake_playable_relocation import (
    COMPACT_FACE_PLANE_MAPS, compact_face_planes, dense_node_planes, inline_axial_face_flags, restore_dense_node_planes,
    WORLD_NODE, WORLD_PLANE, compact_face_owners, face_owner_format, index_quakec_functions, integer_definitions,
)
from snes_tooling.quake.quake_playable_raw_contours import build_raw_contours, contour_budget
from snes_tooling.quake.quake_playable_world_coordinates import build_world_affine_uv
from snes_tooling.quake.quake_playable_texture_budget import (
    prune_unused_world_texture_spans, compact_last_world_texture_span, compact_brush_texture_spans,
)
from snes_tooling.shared.processes import python_child_environment
from snes_tooling.shared.snes_example_build import default_libsfx, project_layout
from snes_tooling.shared.worktree_guard import require_matching_script_worktree

MAPS = tuple((name, config_for(name)) for name in MAP_NAMES)
E1M1_LATE_CPU_SEGMENTS = (
    ("BSP_CPU_BRR_INSTALL", 176),
    ("BSP_CPU_BRR_BULK", 304),
    ("BSP_CPU_POINT_RANKED_SPLIT", 32),
    ("BSP_CPU_WEAPON_BOB", 224),
)
POINT_ALIGNED_DIVIDE_SEGMENT = "BSP_CPU_POINT_ALIGNED_DIVIDE"
POINT_ALIGNED_DIVIDE_BYTES = 15488 + 4096
POINT_WIDE_CACHE_SEGMENT = "BSP_CPU_POINT_WIDE_CACHE"
POINT_WIDE_CACHE_BYTES = 512
WALK_RESUME_SEGMENT = "BSP_CPU_WALK_RESUME"
WALK_COMPILED_SEGMENT = "BSP_CPU_WALK_COMPILED"
LIFT_COLLISION_SEGMENT = "BSP_CPU_LIFT_COLLISION"
SHOT_PAIR_SEGMENT = "BSP_CPU_SHOT_PAIR"
PICKUP_PALETTE_SEGMENT = "BSP_CPU_PICKUP_PALETTE"
FOOTING_SEGMENT = "BSP_CPU_FOOTING_LOOKUP"
WORLD_AFFINE_VARIANT_MAPS = {"start", "e1m1", "e1m2", "e1m4"}
RESIDENT_LIGHTMAP_PROFILES = {
    name: Path(f"config/snes_quake/{name}-resident-lightmap-faces.json")
    for name in (
    )
}


def _json(path, value):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(value, indent=2, sort_keys=True)+"\n", encoding="utf-8")


def source_asset_records(data):
    """Bind all original packed inputs needed by production C++ consumers."""
    names = {"QuakeBSPAliasAssets.json", "QuakeBSPQuakeCGameplay.json",
             "QuakeBSPMetadata.json", "QuakeBSPBrushAssets.json",
             "QuakeBSPTexturePalette.bin", "QuakeBSPReciprocal.bin",
             "QuakeBSPTurbulenceTable.bin"}
    families = ("QuakeBSPAliasRuntime", "QuakeBSPWorld", "QuakeBSPBrushRuntime",
                "QuakeBSPBrushFragments", "QuakeBSPBrushTexturePixels")
    names.update(path.name for path in data.iterdir()
                 if path.suffix == ".bin" and path.name.startswith(families))
    result = []
    for filename in sorted(names):
        payload = (data / filename).read_bytes()
        result.append(dict(file=filename, bytes=len(payload), sha256=sha256(payload).hexdigest()))
    return result

def _map_results(tasks, stage):
    """Report a broken map while the executor drains sibling builds. Preserve map order."""
    done, pending = wait(tasks, return_when=FIRST_EXCEPTION)
    if pending:
        for index, task in enumerate(tasks):
            if task in done and (error := task.exception()) is not None:
                lines = str(error).splitlines()
                # ca65 and ld65 can print an entire command before the first diagnostic.
                detail = next((line for line in lines if "error:" in line.lower()
                               or "overflow" in line.lower()), lines[0] if lines else type(error).__name__)
                print(f"{MAPS[index][0]} {stage} failed, finishing {len(pending)} other builds: {detail[:400]}",
                      file=sys.stderr, flush=True)
                break
    return [task.result() for task in tasks]


def _run(command, workspace, example, log):
    env = python_child_environment(workspace.root/"tools", environment=dict(os.environ,
        SNES_WORKSPACE=str(workspace.root), SNES_QUAKE_EXAMPLE=str(example)))
    log.parent.mkdir(parents=True, exist_ok=True)
    with log.open("w", encoding="utf-8") as stream:
        result = subprocess.run(command, cwd=workspace.root, env=env, stdout=stream,
                                stderr=subprocess.STDOUT)
    if result.returncode:
        # JSON tool receipts may occupy one very long line. Keep the diagnostic
        # tail bounded without hiding ordinary assembler/linker failures.
        lines = log.read_text(encoding="utf-8", errors="replace").splitlines()
        tail = "\n".join(line[:1200] for line in lines[-12:] if not line.startswith("{"))
        raise RuntimeError(f"command failed ({result.returncode}); log={log}\n{tail}")


def _check_baseline(example, config, receipt, libsfx, *, allow_dirty=False, require_current_source=False):
    """Reuse only the existing variant/native/asset contracts, without rewriting provenance."""
    from snes_tooling.quake import build_quake_variant as variant
    from snes_tooling.quake.quake_asset_preflight import require_asset_chain_receipt
    from snes_tooling.shared import snes_example_build as native

    started = time.monotonic()
    example, config, receipt, libsfx = map(Path, (example, config, receipt, libsfx))
    source = variant.source_state()
    if not allow_dirty and not source["clean"]:
        raise RuntimeError("baseline reuse requires a clean tracked worktree; use --allow-dirty for local iteration")
    document = json.loads(receipt.read_bytes())
    if document.get("schema") != "quake-bsp-variant-build-v1":
        raise ValueError("unsupported source variant receipt")
    if require_current_source:
        recorded = document.get("source", {})
        if not recorded.get("clean") or recorded.get("commit") != source["commit"]:
            raise ValueError("source variant requires a fresh build at the current commit")
    config, config_sha256 = variant.assets.validated_config_identity(config)
    require_asset_chain_receipt(config)
    variant.assets.require_config_identity(config, config_sha256)
    asset_path = example/"Data"/variant.assets.ASSET_CHAIN_RECEIPT
    asset_document = json.loads(asset_path.read_bytes())
    for role, recorded, current in (
        ("config", document.get("config"), config),
        ("asset receipt", document.get("assetGeneration", {}).get("receipt"), asset_path),
    ):
        if recorded != variant.fingerprint(current):
            raise ValueError(f"source variant {role} changed")
    if (document.get("selection") != asset_document["selection"]
            or document["assetGeneration"].get("outputAggregateSha256")
            != asset_document["outputs"]["aggregateSha256"]):
        raise ValueError("source variant asset binding changed")
    # Reject stale native inputs before recomputing the derived hulls.
    fresh = native.require_snes_example_build_fresh(example, "quake")
    fresh_path = Path(fresh["receipt"])
    fresh_document = json.loads(fresh_path.read_bytes())
    recorded_tools = {row["path"] for row in fresh_document["linkInputs"]}
    for name in ("ca65", "ld65"):
        if str(native.require_cc65_tool(libsfx, name).resolve()) not in recorded_tools:
            raise ValueError("source variant libSFX tool path changed")
    layout = native.project_layout(example)
    rom = layout.output_dir/"quake.sfc"
    for role, current in (("rom", rom), ("freshnessReceipt", fresh_path)):
        if document.get("build", {}).get(role) != variant.fingerprint(current):
            raise ValueError(f"source variant {role} changed")
    if config.name in tuple(map(config_for, INLINE_WALK_MAPS)):
        prepare_inline_walk_hull(example, check=True)
    elif config.name in tuple(map(config_for, COMPACT_POINT_MAPS)):
        prepare_compact_point_hull(example, check=True)
    native.run_example_source_generator(example, check=True)
    kernels = native.validate_cache_kernels(Path(fresh["debugInfo"]), segment_name=None, require=True)
    native.validate_cache_manifest(kernels, layout.cache_kernel_manifest, segment_name=None)
    return dict(passed=True, reusedBuild=True, receipt=str(receipt),
        originalSource=document["source"], romSha256=document["build"]["rom"]["sha256"],
        dependencyCount=fresh["dependencyCount"], cacheKernelCount=len(kernels),
        elapsedSeconds=round(time.monotonic()-started, 3))


def _try_reuse_baseline(workspace, output, name, example, config, receipt, libsfx, allow_dirty,
                        require_current_source=False):
    log = output / f"{name}-source-reuse.log"
    if not receipt.is_file():
        log.write_text(f"No previous playable source build receipt: {receipt}\n", encoding="utf-8")
        return False

    # Asset modules bind SNES_QUAKE_EXAMPLE during import. Each map therefore
    # checks its existing contracts in the same isolated child environment as a build.
    check = ("import json,sys; from snes_tooling.quake.build_quake_playable import _check_baseline; "
             "print(json.dumps(_check_baseline(*sys.argv[1:5], allow_dirty=sys.argv[5]=='1', "
             "require_current_source=sys.argv[6]=='1')))")
    command = [sys.executable, "-c", check, str(example), str(config), str(receipt), str(libsfx),
               "1" if allow_dirty else "0", "1" if require_current_source else "0"]
    try:
        _run(command, workspace, example, log)
    except RuntimeError:
        # A stale or missing contract uses the ordinary build path, retaining
        # --reuse-assets so an invalid asset receipt still fails closed there.
        return False
    print(f"Reusing validated playable {name} source build", flush=True)
    return True


def baseline(workspace, output, module, libsfx, *, reuse_assets=False, allow_dirty=False,
             weapon_obj=True, cpu_assembly_only=False, recorded_tape=False, require_current_source=False,
             renderer_telemetry=False):
    name, config_name = MAPS[module]
    # Stage the same CPU feature for the size probe and relocated link.
    cpu_preamble = b"QC_QUEUED_INPUT = 1\nPLAYABLE_MENU_FONT_PLACEMENT = 1\n"
    cpu_preamble += f"RENDERER_TELEMETRY = {int(renderer_telemetry)}\n".encode("ascii")
    if recorded_tape:
        cpu_preamble += b"PLAYABLE_RECORDED_TAPE = 1\n"
    if name in INLINE_WALK_MAPS:
        cpu_preamble += b"PLAYABLE_REGISTER_WALK_TRACE = 1\n"
    elif name in COMPACT_POINT_MAPS:
        cpu_preamble += b"PLAYABLE_REGISTER_POINT_TRACE = 1\n"
    if name in ("start", "e1m1", "e1m2"):
        cpu_preamble += b"PLAYABLE_E1M1_TERMINAL_SELECTOR_CPU = 1\nPLAYABLE_E1M1_PREFETCH_GAMEPLAY_CODE = 1\n"
        cpu_preamble += b"PLAYABLE_E1M1_DUE_REFILL_WAIT = 256\n"
    if name in ("e1m1", "e1m2"):
        cpu_preamble += b"PLAYABLE_FX3_PLANE_DISTANCE = 1\nPLAYABLE_E1M1_ACTOR_BOUNDS = 1\n"
        cpu_preamble += b"PLAYABLE_E1M1_STATEMENT_BATCH = 1\nPLAYABLE_E1M1_LOCAL_COPY_END = 1\n"
    if name == "e1m2":
        cpu_preamble += b"PLAYABLE_E1M1_LAZY_QC_OPERANDS = 1\nPLAYABLE_E1M2_OBLIQUE_OPT = 1\nPLAYABLE_GRUNT_DP = 1\n"
    if name == "e1m1":
        cpu_preamble += b"PLAYABLE_LARGE_DISTANCE_CACHE = 1\nPLAYABLE_E1M1_TRACE_LAYOUT = 1\n"
        cpu_preamble += b"PLAYABLE_E1M1_POINT_OBLIQUE = 1\nPLAYABLE_POINT_MOVING_RANK = 1\n"
    cpu_preamble += b"PLAYABLE_PAIRED_WORLD_CODE = 1\nPLAYABLE_SELECTOR_COOP = 1\nPLAYABLE_COORDINATE_COOP = 1\n"
    gsu_preamble = b"PLAYABLE_WORLD_AFFINE_UV_CODE = 1\n"
    gsu_preamble += f"GSU_RENDERER_TELEMETRY = {int(renderer_telemetry)}\n".encode("ascii")
    if name in ("start", "e1m1", "e1m2"):
        gsu_preamble += b"PLAYABLE_E1M1_TERMINAL_SELECTOR = 1\n"
        gsu_preamble += b"PLAYABLE_E1M1_X3_WORLD_CLIP = 1\nPLAYABLE_WORLD_AFFINE_UV_DESCRIPTOR_CODE = 1\n"
        gsu_preamble += b"PLAYABLE_E1M1_CULL_STREAMED_ALIAS = 1\n"
    if name in ("e1m1", "e1m2"):
        gsu_preamble += b"PLAYABLE_FX3_PLANE_DISTANCE = 1\n"
    if name in ("start", "e1m1"):
        gsu_preamble += b"PLAYABLE_T4_DEFER_EDGE_ADVANCE = 1\n"
    brush_fragment = b"PLAYABLE_FLAT_BRUSH_FRAGMENT = 1\nPLAYABLE_FLAT_BRUSH_FRAGMENT_SELECTOR = 1\n"
    cpu_preamble += brush_fragment
    gsu_preamble += brush_fragment
    if name in ("start", "e1m1", "e1m2", "e1m3", "e1m4"):
        gsu_preamble += b"PLAYABLE_Q12_QUOTIENT_PROOF = 1\n"
    if name == "e1m4":
        gsu_preamble += b"PLAYABLE_Q12_COMPACT_RETURN = 1\n"
    gsu_preamble += b"PLAYABLE_E1M1_T4_RIGHT_STAGE_CODE = 1\n"
    if name in ("start", "e1m1", "e1m2"):
        gsu_preamble += b"PLAYABLE_ENDPOINT_RANGE_CHECK = 1\n"
    gsu_preamble += b"PLAYABLE_PAIRED_WORLD_CODE = 1\n"
    if name in ("start", "e1m1", "e1m2", "e1m3", "e1m4") and weapon_obj:
        resident_world = b"PLAYABLE_RESIDENT_WORLD = 1\n"
        if name in ("start", "e1m1", "e1m2"):
            resident_world += b"PLAYABLE_RESIDENT_WORLD_X3 = 1\n"
        cpu_preamble += resident_world
        gsu_preamble += resident_world
        if name in ("start", "e1m1", "e1m2", "e1m4"):
            snapshot = b"PLAYABLE_RESIDENT_WORLD_SNAPSHOT = 1\n"
            cpu_preamble += snapshot
            gsu_preamble += snapshot
    gsu_preamble += b"PLAYABLE_SELECTOR_FAN_CACHE = 1\n"
    if weapon_obj and name in ("e1m2", "e1m4"):
        cpu_preamble += b"PLAYABLE_POINT_SIGHT_CACHE = 1\nPLAYABLE_KNIGHT_POINT_FRACTIONS = 1\n"
    if name in ("start", "e1m1", "e1m2"):
        cpu_preamble += b"PLAYABLE_LIGHTMAP_REGIONS = 1\n"
    if name in ("start", "e1m2", "e1m3", "e1m4"):
        cpu_preamble += b"PLAYABLE_FAST_WALK_PPU_MUL = 1\n"
    if name in ("start", "e1m1", "e1m2", "e1m3"):
        cpu_preamble += b"PLAYABLE_WALK_FOLD_XY = 1\nPLAYABLE_WALK_THREE_AXIS_DELTA = 1\n"
    if name == "e1m3":
        gsu_preamble += b"PLAYABLE_PAIRED_MIN_SPAN_WIDTH = 17\n"
    if name in ("e1m1", "start", "e1m2", "e1m3"):
        cpu_preamble += b"PLAYABLE_RESIDENT_NIBBLE_LIGHTMAPS = 1\n"
        gsu_preamble += b"PLAYABLE_RESIDENT_NIBBLE_LIGHTMAPS = 1\n"
    if name == "e1m4":
        gsu_preamble += b"PLAYABLE_PAIRED_MIN_SPAN_WIDTH = 17\n"
    if name in ("e1m2", "e1m3", "e1m4"):
        gsu_preamble += b"PLAYABLE_T4_DEFER_EDGE_ADVANCE = 1\n"
    gsu_preamble += b"PLAYABLE_PAIRED_FAST_INTERPOLATION = 1\n"
    if name in ("start", "e1m1", "e1m2"):
        gsu_preamble += b"PLAYABLE_PAIRED_MIN_SPAN_WIDTH = 5\nPLAYABLE_PAIRED_NO_PIXEL_REPEAT = 1\n"
        cpu_preamble += b"PLAYABLE_PAIRED_CARRY_TABLE = 1\n"
        gsu_preamble += b"PLAYABLE_PAIRED_CARRY_TABLE = 1\n"
    if name in ("start", "e1m1", "e1m2", "e1m3"):
        gsu_preamble += b"PLAYABLE_PAIRED_EXPANDED_GRID = 1\n"
    gsu_preamble += b"PLAYABLE_PAIRED_TEXEL_REUSE = 1\n"
    if name in ("start", "e1m1", "e1m2"):
        gsu_preamble += b"PLAYABLE_PAIRED_CACHED_SHORT_SPANS = 1\n"
    if name in WORLD_AFFINE_VARIANT_MAPS:
        gsu_preamble += b"PLAYABLE_WORLD_AFFINE_UV_VARIANTS_CODE = 1\n"
    gsu_preamble += b"PLAYABLE_BRUSH_PROJECTED_REUSE_CODE = 1\n"
    if name in ("start", "e1m1", "e1m2", "e1m3"):
        brush_affine = b"PLAYABLE_BRUSH_FRAGMENT_AFFINE = 1\n"
        cpu_preamble += brush_affine
        gsu_preamble += brush_affine
    if name in ("e1m2", "e1m4"):
        gsu_preamble += b"PLAYABLE_PACKET_SCREEN_REUSE_CODE = 1\n"
    target = f"playable-{name}-source"
    if renderer_telemetry:
        target = "dev-" + target
    example = stage_target(workspace, target, config_name=config_name,
                           cache_kernel_manifest="GSUCacheKernels-playable.json",
                           reuse_playable_shader=reuse_assets, cpu_preamble=cpu_preamble,
                           gsu_preamble=gsu_preamble)
    receipt_name = "quake.cpu-assembly.json" if cpu_assembly_only else "quake.variant-build.json"
    receipt = project_layout(example).build_dir / receipt_name
    config = workspace.root/"config/snes_quake"/config_name
    source_stage = "--cpu-assembly-only" if cpu_assembly_only else "--playable-source-cache"
    command = [sys.executable, "-m", "snes_tooling.quake.build_quake_variant",
        "--config", str(config),
        "--libsfx", str(libsfx), "--receipt", str(receipt), source_stage]
    if reuse_assets:
        command.append("--reuse-assets")
    if allow_dirty:
        command.append("--allow-dirty")
    if cpu_assembly_only:
        _run(command, workspace, example, output/f"{name}-cpu-assembly.log")
        return json.loads(receipt.read_bytes())
    reused = reuse_assets and _try_reuse_baseline(
        workspace, output, name, example, config, receipt, libsfx, allow_dirty, require_current_source)
    if not reused:
        print(f"Building playable {name} source assets", flush=True)
        _run(command, workspace, example, output/f"{name}-source.log")
    document = json.loads(receipt.read_bytes())
    rom = Path(document["build"]["rom"]["path"])
    if sha256(rom.read_bytes()).hexdigest() != document["build"]["rom"]["sha256"]:
        raise ValueError(f"source ROM changed after build: {name}")
    return dict(example=example, rom=rom, receipt=receipt, reusedBuild=bool(reused),
                spans=read_spans(module, rom, rom.with_suffix(".dnfo")))


def package_binding(workspace, baselines, hud_payload=b"", weapon_payload=b"", *, tape_boot=None):
    digest = sha256(b"quake-playable-msu-v1\0")
    if tape_boot is not None:
        digest.update(b"tape boot\0" + bytes((id_for(tape_boot.initial_map), tape_boot.skill, tape_boot.always_run)))
    digest.update(sha256(hud_payload).digest())
    digest.update(sha256(weapon_payload).digest())
    for row in baselines:
        digest.update(sha256(row["rom"].read_bytes()).digest())
    source = workspace.root/"src/snes_quake"
    files = sorted(p for p in source.rglob("*") if p.is_file()
        and p.suffix in (".s", ".sgs", ".i")
        and "Data" not in p.relative_to(source).parts
        and "fixtures" not in p.relative_to(source).parts)
    tools = workspace.root/"tools/snes_tooling/quake"
    files += [tools/name for name in (
        "build_quake_playable.py", "quake_playable_archive.py", "quake_playable_layout.py",
        "quake_playable_link.py", "quake_linked_vector_blocks.py", "quake_linked_ai_blocks.py",
        "quake_linked_ai_cfg.py", "quake_linked_local_frames.py", "quake_switchable_lights.py",
        "quake_include_scalars.py", "quake_playable_relocation.py", "quake_playable_texture_budget.py",
        "quake_playable_validation.py", "quake_playable_maps.py", "quake_playable_structural_budget.py",
        "quake_playable_materials.py", "quake_playable_sprite_stream.py", "quake_playable_alias_budget.py",
        "quake_castle_sprites.py",
        "quake_playable_visibility_stream.py", "quake_playable_world_lightmap.py", "quake_playable_walk_hull.py",
        "quake_walk_floor_certificate.py", "quake_point_tail_certificate.py", "quake_playable_footing.py",
        "quake_castle_lights.py", "quake_e1m2_trap.py", "quake_mover_lanes.py", "quake_playable_liquids.py",
        "quake_e1m2_footing.py", "quake_e1m2_walk_floor.py", "quake_e1m2_clear_grid.py", "quake_start_clear_boxes.py", "quake_castle_clear_boxes.py",
        "quake_point_prefix_certificate.py", "quake_e1m1_sight.py", "quake_e1m1_walk_floor.py",
        "quake_compiled_walk_hull.py", "quake_mover_tail_rom.py", "quake_footing_band.py", "quake_walk_empty_atlas.py",
        "quake_walk_impact_halfspace.py",
        "quake_playable_world_coordinates.py", "quake_status_hud.py", "quake_status_hud_obj.py", "quake_face_colors.py",
        "generate_quake_snes_weapon_sprites.py")]
    files.extend(workspace.root / path for path in RESIDENT_LIGHTMAP_PROFILES.values())
    if weapon_payload.startswith(b"OBJ\0"):
        files.extend((tools/"quake_weapon_obj.py", tools/"quake_pickup_notice.py"))
    for path in files:
        digest.update(path.relative_to(workspace.root).as_posix().encode()+b"\0")
        digest.update(sha256(path.read_bytes()).digest())
    return digest.digest()[:16]


def build_module(workspace, output, module, baseline_row, layout, binding, libsfx, weapon, *, tape_boot=None):
    name = MAPS[module][0]
    example = output/"modules"/name/"src/snes_quake"
    if example.exists():
        # This is one bounded generated module directory, never a checkout.
        if not example.resolve().is_relative_to(output.resolve()):
            raise ValueError("playable module path escaped its build root")
        shutil.rmtree(example)
    shutil.copytree(baseline_row["example"], example)
    bins = output/"modules"/name/"segments"
    bins.mkdir(parents=True, exist_ok=True)
    prepared = prepare_module_files(example, layout, module, bins, tape_boot=tape_boot)
    for relative, payload in (prepared.files | {f"Data/{name}": data for name, data in weapon.items()}).items():
        path = example/relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(payload)
    if hasattr(layout, "weapon_obj"):
        forward = layout.weapon_obj[0]
        data = example/"Data"
        for filename in ("QuakeBSPTexturePalette.bin", "QuakeBSPFlashPalette.bin"):
            path = data/filename
            path.write_bytes(permute_words(path.read_bytes(), forward))
        for filename in ("QuakeBSPLightmapColormap.bin", "QuakeBSPLightmapLevelZeroColormap.bin"):
            path = data/filename
            path.write_bytes(permute_colormap(path.read_bytes(), forward))
        for index, ranges in enumerate(layout.weapon_alias_ranges[module]):
            path = data/f"QuakeBSPAliasRuntime{index}.bin"
            path.write_bytes(permute_alias_pixels(path.read_bytes(), ranges, forward))
    (example/"Data/QuakeBSPPlayableBinding.i").write_bytes(binding_include(binding))
    menu_normal, menu_highlight, menu_palette = layout.runtime_menu_font
    (example/"Data/QuakeBSPRuntimeMenuFont.bin").write_bytes(menu_normal)
    (example/"Data/QuakeBSPRuntimeMenuHighlightFont.bin").write_bytes(menu_highlight)
    (example/"Data/QuakeBSPRuntimeMenuPalette.bin").write_bytes(menu_palette)
    if name == "e1m1":
        corner_support, corner_include = layout.corner_support
        (example/"Data/PlayableShotCornerSupport.bin").write_bytes(corner_support)
        (example/"Data/PlayableShotCornerSupport.i").write_bytes(corner_include)
        _, fine_include = layout.fine_support
        (example/"Data/PlayableShotFineSupport.i").write_bytes(fine_include)
        (example/"Data/QuakeIndustrialAmbient.i").write_bytes(layout.industrial_audio.include)
        spc = example/"quake.s700"
        spc.write_bytes(b"PLAYABLE_E1M1_SPC_CARRIER = 1\n" + spc.read_bytes())
    hud, graphics_off, maps_off, glyphs_off = layout.status_hud
    hud_msu = getattr(layout, "status_hud_chr", None)
    hud_seek = 64 + 2 * hud_msu[1] if hud_msu is not None else None
    (example/"Data/QuakeBSPStatusHud.i").write_bytes(
        hud.assembly(cpu_address(graphics_off) if graphics_off is not None else 0,
                     cpu_address(maps_off), cpu_address(glyphs_off),
                     graphics_msu_seek=hud_seek)
    )
    if hasattr(layout, "weapon_obj"):
        from snes_tooling.quake.quake_weapon_obj import assembly_include
        offsets = layout.weapon_obj_offsets
        lines = 4
        if name in ("e1m1", "e1m2"):
            offsets = (*offsets[:-1], offsets[-1] + getattr(layout, f"{name}_message_offset"))
            lines = getattr(layout, f"{name}_message_lines")
        constants = assembly_include(offsets, chr_seek=64 + 2*layout.weapon_obj_chr[1], centerprint_lines=lines)
        if name in ("e1m1", "e1m2"):
            base = layout.weapon_obj_offsets[-1]
            pf_msu = getattr(layout, "pickup_font_chr", None)
            pf_line = (
                f"PICKUP_FONT_MSU_SEEK = ${64 + 2 * pf_msu[1]:08X}\n"
                if pf_msu is not None
                else f"PICKUP_FONT = ${cpu_address(base + layout.pickup_font_offset):06X}\n"
            )
            constants += (
                f"PICKUP_ROWS = ${cpu_address(base + layout.pickup_row_offset):06X}\n"
                + pf_line +
                f"PICKUP_FONT_BYTES = {layout.pickup_font_bytes}\n"
                f"PICKUP_MAP_VRAM = ${PICKUP_MAP_VRAM:04X}\n"
                f"PICKUP_FONT_VRAM = ${PICKUP_FONT_VRAM:04X}\n"
                f"PICKUP_BLEND = ${cpu_address(layout.presentation_offsets['pickup-blend']):06X}\n"
            ).encode("ascii")
            if getattr(layout, "pickup_blend_packed", False):
                constants += b"PICKUP_BLEND_PACKED = 1\n"
        if module:
            first = layout.placements[0, "BSP_WEAPON_TABLES"]
            palette = first.cpu + first.size - 512
            constants += f"PLAYABLE_SHARED_FLASH_PALETTE = ${palette:06X}\n".encode("ascii")
        (example/"Data/QuakeBSPWeaponObj.i").write_bytes(constants)
    manifest = json.loads((example/"snes-project.json").read_bytes())
    # The source view has already passed its normal receipt/source generator.
    # This derived view contains deliberately relocated pointers and must not
    # be overwritten by a generator for the original fixed layout.
    manifest.pop("sourceGenerator", None)
    manifest["assetGenerator"] = Path(os.path.relpath(
        workspace.root/"tools/commands/snes_quake/generate_snes_example_assets.py", example)).as_posix()
    relocated_manifest = "GSUCacheKernels-relocated-playable.json"
    # A failed relocated link cannot leave a source-view profile looking valid.
    (example/relocated_manifest).unlink(missing_ok=True)
    manifest["cacheKernelManifest"] = relocated_manifest
    _json(example/"snes-project.json", manifest)
    cache_profile = capture_module_manifest(example, libsfx, manifest_name=relocated_manifest)
    _json(output/f"{name}-module-cache-profile.json", cache_profile)
    command = [sys.executable, str(workspace.root/"tools/commands/shared/snes_example_build.py"),
        str(example), "--libsfx", str(libsfx), "--name", "quake-playable", "--skip-asset-generation", "--json"]
    print(f"Linking playable {name} module", flush=True)
    _run(command, workspace, example, output/f"{name}-module.log")
    rom = project_layout(example).output_dir/"quake-playable.sfc"
    if not rom.is_file():
        raise ValueError("missing linked playable module: " + str(rom))
    _json(output/f"{name}-module-preparation.json", prepared.report)
    return dict(example=example, rom=rom, symbols=rom.with_suffix(".cpu.sym"),
                segment_files={(module, key): value for key, value in prepared.segment_files.items()})


def split_world_planes(nodes, planes):
    """Keep the original indices of all world nodes, archiving only unreferenced trailing planes."""
    if len(nodes) % WORLD_NODE.size or len(planes) % WORLD_PLANE.size:
        raise ValueError("truncated world node or plane record")
    count = 1 + max((row[0] for row in WORLD_NODE.iter_unpack(nodes)), default=-1)
    end = count * WORLD_PLANE.size
    if not 0 < end <= len(planes):
        raise ValueError("world nodes require a nonempty, complete plane table")
    return planes[:end], planes[end:]


def discard_empty_composed_directory(spans):
    composed = [span for span in spans if span.name.startswith("BSP_COMPOSED_")]
    if (len(composed) != 1 or composed[0].name != "BSP_COMPOSED_DIRECTORY"
            or len(composed[0].payload) % 2
            or composed[0].payload.count(0xFF) != len(composed[0].payload)):
        raise ValueError("playable requires a composed directory containing only miss entries")
    return [span for span in spans if span.name != "BSP_COMPOSED_DIRECTORY"], len(composed[0].payload)


def compact_q12_reciprocal_spans(spans):
    prefix = "BSP_DIVIDE_Q12_RECIPROCAL_"
    original = sorted((span for span in spans if span.name.startswith(prefix)),
                      key=lambda span: span.name)
    if [len(span.payload) for span in original] != [HALFBANK] * 3 + [HALFBANK - 4]:
        raise ValueError("Unexpected Q12 reciprocal table layout")
    cold = b"".join(span.payload for span in original[1:])
    if any(cold[0::4]) or any(cold[1::4]):
        raise ValueError("Packed Q12 reciprocal tail has a nonzero high limb")
    lows = b"".join(cold[offset:offset + 2] for offset in range(2, len(cold), 4))
    upper = pack_upper_q12_reciprocals(lows[HALFBANK:])
    return [span for span in spans if not span.name.startswith(prefix)] + [
        original[0], replace(original[1], payload=lows[:HALFBANK]),
        replace(original[2], payload=upper),
    ]


def pack_upper_q12_reciprocals(payload):
    """Encode eight consecutive reciprocals as one base and eight 2-bit drops."""
    if len(payload) != 0x3FFE:
        raise ValueError("Unexpected upper Q12 reciprocal table size")
    values = [int.from_bytes(payload[i:i + 2], "little") for i in range(0, len(payload), 2)]
    packed = bytearray()
    for start in range(0, len(values), 8):
        group = values[start:start + 8]
        base = group[0]
        deltas = [base - value for value in group]
        if not all(0 <= delta <= 3 for delta in deltas):
            raise ValueError("Upper Q12 reciprocal difference does not fit in two bits")
        bits = sum(delta << (2 * i) for i, delta in enumerate(deltas))
        packed.extend(base.to_bytes(2, "little"))
        packed.extend(bits.to_bytes(2, "little"))
    return bytes(packed)


def weapon_display_palettes(source, forward):
    """Reuse the linked diagnostic palette and the map's two production palettes."""
    rom = source['rom']
    symbols = parse_cpu_symbols(rom.with_suffix('.cpu.sym').read_text(encoding='utf-8'))
    address = symbols['QuakeBSPUntexturedPalette']
    offset = ((address >> 16) & 0x7f)*HALFBANK + (address & 0x7fff)
    diagnostic = rom.read_bytes()[offset:offset + 512]
    data = source['example'] / 'Data'
    normal = (data / 'QuakeBSPTexturePalette.bin').read_bytes()
    flash = (data / 'QuakeBSPFlashPalette.bin').read_bytes()
    if diagnostic[-32:] != normal[-32:]:
        raise ValueError('linked diagnostic palette does not carry the original font colors')
    if forward is not None:
        normal = permute_words(normal, forward)
        flash = permute_words(flash, forward)
    return normal, diagnostic, flash


# Leave GSU ROM for the castle lift, switched lights and pose directory.
# Less visible light grids stay in the ordinary cached MSU stream.
START_RESIDENT_LIGHTMAP_BYTES = 52 * 1024
E1M2_RESIDENT_LIGHTMAP_BYTES = 64 * 1024
E1M2_AI_BLOCK_BYTES = 8368  # 8351 bytes with the compiled combat CFG and range entry.


def allocate_resident_lightmaps(workspace, layout, baselines, name, *, low, high,
                                max_bytes=START_RESIDENT_LIGHTMAP_BYTES, bank_bytes=HALFBANK,
                                visibility=None, excluded=()):
    module = MAP_NAMES.index(name)
    directory = (baselines[module]["example"] / "Data/QuakeBSPWorldLightmapDirectory.bin").read_bytes()
    nibbles = name in ("start", "e1m2", "e1m3")
    if name in RESIDENT_LIGHTMAP_PROFILES:
        selected = json.loads((workspace.root / RESIDENT_LIGHTMAP_PROFILES[name]).read_bytes())
    else:
        selected = select_general_resident_lightmaps(
            directory, layout.world_lightmap_plans[module],
            max_bytes=max_bytes, nibbles=nibbles, visibility=visibility, excluded=excluded,
        )
    selected = tuple(face for face in selected if face not in excluded)
    plan = build_resident_lightmaps(directory, layout.world_lightmap_plans[module], selected,
                                    nibbles=nibbles)
    offset = layout.allocator.allocate(len(plan.payload), (name, "resident lightmaps"),
                                       low=low, high=high, alignment=16, bank_bytes=bank_bytes)
    layout.resident_world_lightmaps[module] = plan, offset


def require_shared_spc(baselines):
    reference = None
    for module, row in enumerate(baselines):
        name = MAPS[module][0]
        images = [span for span in row["spans"] if span.name == "SMPCODE"]
        if len(images) != 1:
            raise ValueError(f"{name}: expected one staged SMPCODE image, found {len(images)}")
        image = images[0]
        if reference is None:
            reference = image
        elif image.run != reference.run or image.payload != reference.payload:
            def describe(span):
                return (f"run={span.run:#x}, bytes={len(span.payload)}, "
                        f"SHA-256={sha256(span.payload).hexdigest()}")

            raise ValueError(f"{name}: staged SMPCODE differs from {MAPS[0][0]}: "
                             f"{describe(image)} versus {describe(reference)}; "
                             "regenerate the map staging with the same sound driver and samples")


def compact_entrance_edicts(spans, data):
    constants = integer_definitions((data / "QuakeBSPBrushAssets.i").read_text(encoding="ascii"))
    roster_at = constants["QC_GRUNT"]
    entrance_at = constants["QC_ENTRANCE_INIT_OFFSET"]
    size = constants["QC_ENTRANCE_INIT_BYTES"]
    edicts = (data / "QuakeBSPQuakeCEdicts.bin").read_bytes()
    if not 0 <= roster_at < entrance_at or not 0 < size <= 0x8000 or size & 1 or entrance_at + size != len(edicts):
        raise ValueError("unexpected E1M1 entrance-edict extent")
    roster_and_entrance = edicts[roster_at:]
    initial = next(span for span in spans if span.name == "BSP_QUAKEC_INIT")
    if initial.payload.count(roster_and_entrance) != 1:
        raise ValueError("E1M1 roster and entrance edicts not unique in bootstrap ROM")
    words = iter_unpack("<H", edicts[entrance_at:])
    packed = b"".join(pack("<HH", 2 * index, value)
                      for index, (value,) in enumerate(words) if value) + pack("<H", 0xFFFF)
    if len(packed) >= size:
        raise ValueError("packed E1M1 entrance edicts exceed the raw template")
    replacement = edicts[roster_at:entrance_at] + packed
    spans[spans.index(initial)] = replace(initial, payload=initial.payload.replace(roster_and_entrance, replacement))
    return packed


def compact_sparse_initial(layout, name, data):
    """Stream the one-time sparse QuakeC initializer and roster edicts from MSU-1."""
    module = MAP_NAMES.index(name)
    key = (module, "BSP_QUAKEC_INIT")
    initial = layout.spans[key]
    sparse_path = data / "QuakeBSPQuakeCInitSparse.bin"
    edicts = (data / "QuakeBSPQuakeCEdicts.bin").read_bytes()
    constants = integer_definitions((data / "QuakeBSPBrushAssets.i").read_text(encoding="ascii"))
    roster_at = constants["QC_GRUNT"]
    if name == "e1m4":
        globals_data = (data / "QuakeBSPQuakeCGlobals.bin").read_bytes()
        fields = (data / "QuakeBSPQuakeCGruntFields.bin").read_bytes()
        if not 0 < roster_at < len(edicts) or initial.payload != globals_data + edicts + fields:
            raise ValueError("E1M4 initial globals, edicts and roster layout changed")
        packed = sparse_initial(globals_data + edicts[:roster_at])
        roster_payload = edicts[roster_at:]
        # Reserve 128 B in BSP_QUAKEC_INIT for the roster MSU-1 stream helpers.
        payload = fields + bytes(128)
    else:
        packed = sparse_path.read_bytes()
        if module in getattr(layout, "entrance_edicts", {}):
            entrance_at = constants["QC_ENTRANCE_INIT_OFFSET"]
            roster_payload = edicts[roster_at:entrance_at] + layout.entrance_edicts[module]
        else:
            roster_payload = edicts[roster_at:]
        prefix = packed + roster_payload
        if not initial.payload.startswith(prefix):
            raise ValueError(f"{name.upper()} BSP_QUAKEC_INIT does not begin with sparse initial and roster edicts")
        # Reserve 224 B in BSP_QUAKEC_INIT for QCE1M4RestoreInitial + roster MSU helpers.
        payload = initial.payload[len(prefix):] + bytes(224)
    layout.spans[key] = replace(initial, payload=payload)
    if not hasattr(layout, "sparse_initial_payloads"):
        layout.sparse_initial_payloads = {}
    layout.sparse_initial_payloads[module] = packed
    if not hasattr(layout, "roster_initial_payloads"):
        layout.roster_initial_payloads = {}
    layout.roster_initial_payloads[module] = roster_payload
    if name == "e1m4":
        layout.e1m4_sparse_initial = packed


def place_explobox_walk_resume(layout, module, data):
    # Keep the shared Mode 1 sizing reservation so the playable asset
    # allocation order is identical. Playable modes use other tilemaps.
    keys = [(index, "BSP_CPU_MAP_TILEMAP") for index in layout.modules]
    placement = layout.placements[keys[0]]
    if (placement.storage != "cpu" or placement.size != 2048
            or any(layout.placements[key] != placement for key in keys)):
        raise ValueError("playable Mode 1 tilemaps must share one 2 KiB CPU ROM reservation")
    payload, _, _ = build_walk_resume_grid(
        (data / "PlayableWalkHull.bin").read_bytes(),
        integer_definitions((data / "PlayableWalkHull.i").read_text(encoding="ascii")),
        build_explobox_walk_resume(data),
    )
    for key in keys:
        del layout.placements[key]
        del layout.spans[key]
    span = Span(module, WALK_RESUME_SEGMENT, 0, 0, payload)
    layout.spans[span.key] = span
    layout.placements[span.key] = placement


def place_walk_empty_atlas(layout, module, data):
    include, blobs = walk_empty.build_walk_empty_atlas(data)
    sizes = (len(blobs[0]) + walk_empty.CODE_BYTES, *map(len, blobs[1:]))
    # A different playable layout may need the former camera windows for
    # existing data. Only enable the index if every shard fits in place.
    for (_, _, offset, capacity), size in zip(walk_empty.SLOTS, sizes, strict=True):
        if size > capacity or any(offset < end and start < offset + size
                                  for start, end, _ in layout.allocator.intervals):
            return b""
    for (segment, _, offset, _), size, payload in zip(walk_empty.SLOTS, sizes, blobs, strict=True):
        span = Span(module, segment, 0, 0, payload)
        layout.allocator.reserve(offset, size, span.key)
        layout.spans[span.key] = span
        layout.placements[span.key] = Placement(offset, size, "cpu")
    layout.walk_empty_include = include
    return b"".join(blobs)


def place_walk_and_shot_compiled(layout, module, data, *, include_shot=True):
    """Allocate WalkCompiled and optional ShotCompiled from the largest free FastROM windows."""
    constants = integer_definitions((data / "PlayableWalkHull.i").read_text(encoding="ascii"))
    windows = sorted(
        layout.allocator.free_windows(
            low=GSU_ROM_BYTES, high=ROM_BYTES, alignment=16, bank_bytes=0x10000
        ),
        key=lambda row: row[1],
        reverse=True,
    )
    if not windows:
        raise ValueError("no free FastROM window for WalkCompiled/ShotCompiled")
    # Compile ShotCompiled into the largest window, reserving at least 15 KiB for
    # WalkCompiled if no second window can host it.
    second_cap = windows[1][1] if len(windows) > 1 else 0
    shot_offset, shot_cap = windows[0]
    shot_budget = (
        (min(shot_cap, 46_000) if second_cap >= 15_000 else min(max(0, shot_cap - 15_000), 46_000))
        if include_shot else 0
    )
    shot_binding = b""
    if shot_budget >= 8_000:
        result = compile_shot_resume(
            (data / "PlayableShotHull.bin").read_bytes(),
            constants,
            (data / "PlayableShotResume.bin").read_bytes(),
            shot_budget,
        )
        if result is not None:
            resume_grid, program, size = result
            span = Span(module, SHOT_COMPILED_SEGMENT, 0, 0, bytes(size))
            layout.allocator.reserve(shot_offset, size, span.key)
            layout.spans[span.key] = span
            layout.placements[span.key] = Placement(shot_offset, size, "cpu")
            layout.shot_resume_grid = resume_grid
            layout.shot_compiled = program
            shot_binding = resume_grid + program
    walk_windows = sorted(
        layout.allocator.free_windows(
            low=GSU_ROM_BYTES, high=ROM_BYTES, alignment=16, bank_bytes=0x10000
        ),
        key=lambda row: row[1],
        reverse=True,
    )
    if not walk_windows:
        raise ValueError("no free FastROM window for WalkCompiled")
    walk_offset, walk_cap = walk_windows[0]
    walk_budget = min(walk_cap, 6_224)
    _, walk_program, walk_size = compile_walk_resume(
        (data / "PlayableWalkHull.bin").read_bytes(),
        constants,
        build_explobox_walk_resume(data),
        budget=walk_budget,
    )
    walk_span = Span(module, WALK_COMPILED_SEGMENT, 0, 0, bytes(walk_size))
    layout.allocator.reserve(walk_offset, walk_size, walk_span.key)
    layout.spans[walk_span.key] = walk_span
    layout.placements[walk_span.key] = Placement(walk_offset, walk_size, "cpu")
    layout.walk_compiled = walk_program
    layout.walk_compiled_bytes = walk_size
    return walk_program + shot_binding


def place_e1m1_shot_compiled(layout, module, data):
    """Allocate E1M1 ShotCompiled from the largest remaining free FastROM window."""
    constants = integer_definitions((data / "PlayableWalkHull.i").read_text(encoding="ascii"))
    windows = sorted(
        layout.allocator.free_windows(
            low=GSU_ROM_BYTES, high=ROM_BYTES, alignment=16, bank_bytes=0x10000
        ),
        key=lambda row: row[1],
        reverse=True,
    )
    if not windows:
        return b""
    shot_offset, shot_cap = windows[0]
    shot_budget = min(shot_cap, 46_000)
    if shot_budget < 8_000:
        return b""
    result = compile_shot_resume(
        (data / "PlayableShotHull.bin").read_bytes(),
        constants,
        (data / "PlayableShotResume.bin").read_bytes(),
        shot_budget,
    )
    if result is None:
        return b""
    resume_grid, program, size = result
    span = Span(module, SHOT_COMPILED_SEGMENT, 0, 0, bytes(size))
    layout.allocator.reserve(shot_offset, size, span.key)
    layout.spans[span.key] = span
    layout.placements[span.key] = Placement(shot_offset, size, "cpu")
    layout.shot_resume_grid = resume_grid
    layout.shot_compiled = program
    return resume_grid + program


def place_e1m2_walk_and_shot_compiled(layout, module, data):
    """Compile E1M2 vertical shot resume + ShotCompiled and WalkCompiled into free FastROM."""
    constants = integer_definitions((data / "PlayableWalkHull.i").read_text(encoding="ascii"))
    if "PLAYABLE_WALK_HULL_E1M2_COLD_END" not in constants:
        return b""
    from snes_tooling.quake.quake_e1m2_footing import build_e1m2_footing_indexed
    from snes_tooling.quake.quake_e1m2_walk_floor import build_e1m2_walk_floor_indexed

    footing_payload, footing_info = build_e1m2_footing_indexed(data)
    walk_floor_payload, walk_floor_info = build_e1m2_walk_floor_indexed(data)
    binding = footing_payload + walk_floor_payload
    layout.e1m2_footing = module, footing_payload, footing_info
    if walk_floor_payload:
        layout.e1m2_walk_floor = module, walk_floor_payload, walk_floor_info
    footing_extra = len(footing_payload) + 256
    walk_floor_extra = (len(walk_floor_payload) + 256) if walk_floor_payload else 0
    walk_buf = (data / "PlayableWalkHull.bin").read_bytes()
    shot_buf = (data / "PlayableShotHull.bin").read_bytes()
    geometry = json.loads((data / "QuakeBSPMetadata.json").read_bytes())

    def largest_window():
        windows = sorted(
            layout.allocator.free_windows(
                low=GSU_ROM_BYTES, high=ROM_BYTES, alignment=16, bank_bytes=0x10000
            ),
            key=lambda row: row[1],
            reverse=True,
        )
        return windows[0] if windows else None

    mover_planes_path = data / "PlayableE1M2MoverPlanes.i"
    mover_planes = (
        integer_definitions(mover_planes_path.read_text(encoding="ascii"))
        if mover_planes_path.is_file()
        else None
    )
    walk_mover_cfg = (
        ("qc_e1m2_threshold_q4", mover_planes["QC_E1M2_Q4_FIRST"], mover_planes["QC_E1M2_Q4_BYTES"])
        if mover_planes is not None
        else None
    )
    shot_mover_cfg = (
        ("qc_e1m2_threshold_q3", mover_planes["QC_E1M2_Q3_FIRST"], mover_planes["QC_E1M2_Q3_BYTES"])
        if mover_planes is not None
        else None
    )

    # Place WalkCompiled (static + oblique guards + inlined movers) first,
    # reserving balanced headroom in the same bank for ShotCompiled + footing.
    windows = sorted(
        layout.allocator.free_windows(
            low=GSU_ROM_BYTES, high=ROM_BYTES, alignment=16, bank_bytes=0x10000
        ),
        key=lambda row: row[1],
        reverse=True,
    )
    win = windows[0] if windows else None
    if win is not None:
        offset, cap = win
        second_cap = windows[1][1] if len(windows) > 1 else 0
        # When ShotCompiled + Footing share this bank, split compiled space ~58/42
        # so WalkCompiled expands while keeping Footing in the same bank and
        # preserving any secondary >= 8 KiB window for E1M1 ShotCompiled.
        if "PLAYABLE_SHOT_HULL_E1M2_COLD_END" in constants and second_cap < 18_000:
            est_footing = footing_extra + 3_500
            walk_budget = min(cap, max(16_000, ((cap - est_footing) * 58) // 100))
        else:
            walk_budget = min(cap, 36_000)
        walk_tail = constants.get("PLAYABLE_WALK_HULL_E1M2_TAIL_ROOT")
        walk_weights = e1m2_empty_node_weights(
            walk_buf,
            constants["PLAYABLE_WALK_HULL_ROOT"],
            constants["PLAYABLE_WALK_HULL_E1M2_COLD_END"],
            constants["PLAYABLE_WALK_HULL_PLANES"],
            walk_tail,
            geometry,
            4,
        )
        # Leave tail_root uncompiled so E1M2_TAIL_ROOT exits to @TestTail
        # (E1M2TailColumns + 3D TryE1M2WalkBoxes) instead of running all 64 movers,
        # freeing ~1.6 KiB for extra world-tree nodes.
        result = compile_e1m2_static_tree(
            walk_buf,
            constants["PLAYABLE_WALK_HULL_ROOT"],
            constants["PLAYABLE_WALK_HULL_E1M2_COLD_END"],
            constants["PLAYABLE_WALK_HULL_PLANES"],
            WALK_COMPILED_SEGMENT, "WalkCompiled", "Ordinary", walk_budget,
            clear_grid_asm=None,
            mover_config=walk_mover_cfg,
            tail_root=None,
            node_weights=walk_weights,
        )
        if result is not None:
            program, size = result
            span = Span(module, WALK_COMPILED_SEGMENT, 0, 0, bytes(size))
            layout.allocator.reserve(offset, size, span.key)
            layout.spans[span.key] = span
            layout.placements[span.key] = Placement(offset, size, "cpu")
            layout.e1m2_walk_compiled = (module, program)
            binding += program

    if "PLAYABLE_SHOT_HULL_E1M2_COLD_END" in constants:
        windows = sorted(
            layout.allocator.free_windows(
                low=GSU_ROM_BYTES, high=ROM_BYTES, alignment=16, bank_bytes=0x10000
            ),
            key=lambda row: row[1],
            reverse=True,
        )
        if windows:
            offset, cap = windows[0]
            shot_tail = constants.get("PLAYABLE_SHOT_HULL_E1M2_TAIL_ROOT")
            sf_reserve = 1600 if shot_tail is not None else 0
            shot_budget = min(cap - sf_reserve, 26_000 - sf_reserve)
            # Leave E1M2_TAIL_ROOT uncompiled so static-first exits to @TestTail
            # instead of walking straight into unchained mover nodes.
            shot_mover_arg = None if shot_tail is not None else shot_mover_cfg
            shot_stop_nodes = (shot_tail,) if shot_tail is not None else ()
            res = compile_e1m2_shot_resume(
                shot_buf, constants, geometry, shot_budget,
                grid_external=True, clear_grid_asm=None,
                mover_config=shot_mover_arg,
                tail_root=None,
                stop_nodes=shot_stop_nodes,
            )
            if res is not None:
                grid, program, size = res
                footing_size = len(grid) + footing_extra + walk_floor_extra
                second_cap = windows[1][1] if len(windows) > 1 else 0
                keep_local_footing = (second_cap < footing_size) or (second_cap >= 8_000)
                if keep_local_footing and cap - (size + sf_reserve) < footing_size + 2:
                    adjusted = min(cap - footing_size - sf_reserve - 16, 26_000 - sf_reserve)
                    res = (
                        compile_e1m2_shot_resume(
                            shot_buf, constants, geometry, adjusted,
                            grid_external=True, clear_grid_asm=None,
                            mover_config=shot_mover_arg,
                            tail_root=None,
                            stop_nodes=shot_stop_nodes,
                        )
                        if adjusted > 0 else None
                    )
            if res is not None:
                grid, program, size = res
                span_size = size + sf_reserve
                footing_size = len(grid) + footing_extra + walk_floor_extra
                span = Span(module, SHOT_COMPILED_SEGMENT, 0, 0, bytes(span_size))
                layout.allocator.reserve(offset, span_size, span.key)
                layout.spans[span.key] = span
                layout.placements[span.key] = Placement(offset, span_size, "cpu")
                grid_span = Span(module, FOOTING_SEGMENT, 0, 0, bytes(footing_size))
                local_grid_offset = (offset + span_size + 1) & -2
                if local_grid_offset + footing_size <= offset + cap:
                    grid_offset = local_grid_offset
                    layout.allocator.reserve(grid_offset, footing_size, grid_span.key)
                else:
                    grid_offset = layout.allocator.allocate_cpu(footing_size, grid_span.key, alignment=2)
                layout.spans[grid_span.key] = grid_span
                layout.placements[grid_span.key] = Placement(grid_offset, footing_size, "cpu")
                layout.e1m2_shot_compiled = (module, program, grid)
                binding += grid + program
    return binding


def place_walk_impact_halfspace(layout, module, data):
    windows = layout.allocator.free_windows(
        low=GSU_ROM_BYTES, high=ROM_BYTES, alignment=16, bank_bytes=0x10000
    )
    result = walk_halfspace.build_walk_impact_halfspace_dynamic(data, windows)
    if result is None:
        return b""
    include, placed, _ = result
    blobs = tuple(blob for _, blob in placed)
    sizes = len(blobs[0]) + walk_halfspace.CODE_BYTES, len(blobs[1])
    for (segment, _, _, _), (offset, payload), size in zip(walk_halfspace.SLOTS, placed, sizes, strict=True):
        span = Span(module, segment, 0, 0, payload)
        layout.allocator.reserve(offset, size, span.key)
        layout.spans[span.key] = span
        layout.placements[span.key] = Placement(offset, size, "cpu")
    layout.walk_halfspace_include = include
    return b"".join(blobs)


def reserve_fx3_mover_tail_gsu(layout, module, data):
    hull = integer_definitions((data / "PlayableWalkHull.i").read_text(encoding="ascii"))
    scene = integer_definitions((data / "QuakeBSPScene.i").read_text(encoding="utf-8"))
    payload, guard = mover_tail.pack_hull(
        (data / "PlayableWalkHull.bin").read_bytes(),
        hull["PLAYABLE_WALK_HULL_MOVER_TAIL_ROOT"],
        hull["PLAYABLE_WALK_HULL_PLANES"],
        scene["WALK_EXIT_PLANE_TABLE"],
        scene["WALK_EXIT_PLANE_FIRST"],
    )
    kernel_rel = (len(payload) + 15) & -16
    gsu_bytes = kernel_rel + (mover_tail.ROM_END - mover_tail.KERNEL_START)
    try:
        gsu_offset = layout.allocator.allocate(
            gsu_bytes, (module, mover_tail.GSU_SEGMENT),
            low=0x200000, high=GSU_ROM_BYTES, alignment=16, bank_bytes=0x10000,
        )
    except RomAllocationError:
        return None
    gsu = Span(module, mover_tail.GSU_SEGMENT, 0, 0, bytes(gsu_bytes))
    layout.spans[gsu.key] = gsu
    layout.placements[gsu.key] = Placement(gsu_offset, gsu_bytes, "gsu")
    return payload, guard, kernel_rel


def place_fx3_mover_tail(layout, module, reserved):
    if reserved is None:
        return
    payload, guard, kernel_rel = reserved
    allocator = layout.allocator
    upper = dict(low=GSU_ROM_BYTES, high=ROM_BYTES, alignment=2, bank_bytes=0x10000)
    cpu = Span(module, mover_tail.CPU_SEGMENT, 0, 0, bytes(mover_tail.CPU_BYTES))
    try:
        cpu_offset = allocator.allocate_cpu(mover_tail.CPU_BYTES, cpu.key, alignment=2)
    except RomAllocationError:
        return
    layout.fx3_mover_tail = {module: (payload, guard, kernel_rel)}
    layout.spans[cpu.key] = cpu
    layout.placements[cpu.key] = Placement(cpu_offset, mover_tail.CPU_BYTES, "cpu")


def _resolve_workspace(worktree=None):
    if worktree is not None:
        return Workspace.discover(worktree)
    if os.environ.get("SNES_WORKSPACE"):
        return Workspace.discover()
    return Workspace.containing(Path(__file__))


def playable_output(workspace, renderer_telemetry):
    return workspace.root / "out/snes_quake" / ("playable-dev" if renderer_telemetry else "playable")


def build(*, libsfx=None, reuse_assets=False, allow_dirty=False, sources_only=False, require_current_source=False,
          layout_only=None, cpu_assembly_only=None, weapon_obj=True, tape_boot=None,
          fx3_mover_tail=True, worktree=None, allow_cross_worktree_script=False, renderer_telemetry=False):
    started = time.monotonic()
    if require_current_source and allow_dirty:
        raise ValueError("--require-current-source needs a clean build and conflicts with --allow-dirty")
    tape_boot = read_tape_boot(tape_boot) if tape_boot is not None else None
    workspace = _resolve_workspace(worktree)
    require_matching_script_worktree(
        Path(__file__), workspace.root, allow_mismatch=allow_cross_worktree_script
    )
    if cpu_assembly_only is None:
        from snes_tooling.quake.quake_x3_codegen import preflight_copy_budgets

        preflight_copy_budgets(workspace.root / 'src/snes_quake')
    if not sources_only and cpu_assembly_only is None:
        template = (workspace.root / "src/snes_quake/Map.cfg").read_text(encoding="utf-8")
        require_segment_declarations(template, (WALK_RESUME_SEGMENT, WALK_COMPILED_SEGMENT,
                                                SHOT_COMPILED_SEGMENT, POINT_ALIGNED_DIVIDE_SEGMENT,
                                                POINT_WIDE_CACHE_SEGMENT,
                                                PICKUP_PALETTE_SEGMENT, FOOTING_SEGMENT, AI_BLOCK_SEGMENT,
                                                footing_band.SEGMENT,
                                                *(slot[0] for slot in walk_empty.SLOTS),
                                                *(slot[0] for slot in walk_halfspace.SLOTS),
                                                mover_tail.GSU_SEGMENT, mover_tail.CPU_SEGMENT,
                                                "GSU_BRUSH_MIXED_ROM_CODE",
                                                "GSU_BRUSH_SETUP_ROM_CODE",
                                                "GSU_BRUSH_STAGE_ROM_CODE",
                                                "F3_GSU_BRUSH_STAGE_ROM_CODE",
                                                *(name for name, _ in E1M1_LATE_CPU_SEGMENTS)))
    output = playable_output(workspace, renderer_telemetry)
    output.mkdir(parents=True, exist_ok=True)
    libsfx = (libsfx or default_libsfx(workspace.root)).resolve()
    with ThreadPoolExecutor(max_workers=len(MAPS)) as executor:
        tasks = [executor.submit(baseline, workspace, output, module, libsfx,
                 reuse_assets=reuse_assets, allow_dirty=allow_dirty, weapon_obj=weapon_obj,
                 require_current_source=require_current_source, renderer_telemetry=renderer_telemetry,
                 cpu_assembly_only=cpu_assembly_only is not None, recorded_tape=tape_boot is not None)
                 for module in range(len(MAPS))]
        baselines = _map_results(tasks, "source")
    if cpu_assembly_only is not None:
        result = dict(schema="quake-playable-cpu-assembly-v1", passed=True,
            maps={name: row for (name, _), row in zip(MAPS, baselines, strict=True)},
            elapsedSeconds=round(time.monotonic()-started, 3))
        _json(cpu_assembly_only, result)
        return result
    require_shared_spc(baselines)
    if sources_only:
        result = dict(schema="quake-playable-source-build-v1", passed=True,
            maps=[dict(map=MAPS[i][0], rom=str(row["rom"]), receipt=str(row["receipt"]),
                       reusedBuild=row["reusedBuild"])
                  for i, row in enumerate(baselines)], elapsedSeconds=round(time.monotonic()-started, 3))
        _json(output/"source-build.json", result)
        return result
    pak = locate_quake_pak(None)
    pak_digest = sha256(pak.read_bytes()).hexdigest()
    gameplay = [json.loads((row["example"] / "Data/QuakeBSPQuakeCGameplay.json").read_bytes())
                for row in baselines]
    def weapon_source(metadata):
        return metadata["pakSha256"], metadata["stockShotgun"]["viewSequence"], metadata["stockAxe"]["viewSequence"]

    source = weapon_source(gameplay[0])
    if source[0] != pak_digest or any(weapon_source(row) != source for row in gameplay):
        raise ValueError("playable modules must share the selected PAK and weapon animations")
    weapon = build_live_outputs(PakArchive(pak), source[1], axe_sequence=source[2], playable=True, nailgun="stockNailgun" in gameplay[0])
    weapon_payload = weapon[Path(WEAPON_PREFIX + "Data0.bin")]
    obj = None
    if weapon_obj:
        import re
        fixed = set()
        palettes = set()
        for row in baselines:
            data = row["example"]/"Data"
            palettes.add((data/"QuakeBSPTexturePalette.bin").read_bytes())
            sky = (data/"QuakeBSPSkyAssets.i").read_text(encoding="ascii")
            fixed.update(int(i) for i in re.findall(
                r"^BSP_SKY_TOKEN_(?:START|BODY|END|SINGLE) = (\d+)$", sky, re.M))
        if len(palettes) != 1:
            raise ValueError("playable OBJ modules require a shared scene palette")
        forward, poses, core = build_weapon_assets(weapon, palettes.pop(), fixed=fixed)
        weapon_payload = weapon[Path(WEAPON_PREFIX + ".i")]
        if core != (58, 88, 69, 100):
            raise ValueError("generated weapon no longer covers the assembly occlusion rectangle")
        weapon_ids = integer_definitions(weapon_payload.decode("ascii"))
        obj = (forward, core, *encode_obj_assets(poses, super_idle=weapon_ids.get("BSP_WEAPON_SSG_IDLE")))
    spans, material_plans, visibility_plans, lightmap_plans = [], {}, {}, {}
    sprite_tails = {}
    face_owner_formats = {}
    compact_planes = {}
    dense_nodes = {}
    world_plane_tails = {}
    entrance_edicts = {}
    if obj:
        tilemap = b"".join((0x4000 if y >= 28 else (
            y // 2 * 16 + 15 - x // 2 | (x & 1) << 14 | (y & 1) << 15
        )).to_bytes(2, "little") for y in range(32) for x in range(32))
        flash_palette = (baselines[0]["example"]/"Data/QuakeBSPFlashPalette.bin").read_bytes()
        # Both schedules include their final tick. Frame zero hides the weapon.
        shared_weapon_table = bytes(weapon_ids["BSP_WEAPON_LIVE_TICKS"] + 1
                                    + weapon_ids["BSP_WEAPON_AXE_TICKS"] + 1
                                    + weapon_ids["BSP_WEAPON_FRAME_COUNT"] + 1)
    e1m1 = MAP_NAMES.index("e1m1")
    shot_pair = next((span for span in baselines[e1m1]["spans"]
                      if span.name == SHOT_PAIR_SEGMENT), None)
    lift_collision = next(span for span in baselines[e1m1]["spans"]
                          if span.name == LIFT_COLLISION_SEGMENT)
    indexed_quakec = {}
    map_sound_payloads = {}
    weapon_sound_payloads = {}
    for module, row in enumerate(baselines):
        kept, budget = prune_unused_world_texture_spans(row["example"]/"Data", row["spans"], module=module)
        kept, world_tail = compact_last_world_texture_span(row["example"]/"Data", kept, module=module)
        # The sizing link uses the standalone software weapon. OBJ poses have
        # their own tile storage and leave the collision kernel independent.
        kept = [span for span in kept
                if span.name not in ("BSP_WEAPON_DATA1", "BSP_WORLD_SHADING", SHOT_PAIR_SEGMENT, LIFT_COLLISION_SEGMENT)
                and not (obj and span.name in ("BSP_WEAPON_FX3_CODE", "BSP_WEAPON_DATA0"))
                and not span.name.startswith(PACKED_CAMERA_COLLISION_PREFIX)]
        kept, brush_tails = compact_brush_texture_spans(row["example"]/"Data", kept, module=module)
        kept, structure = compact_brush_structure_spans(row["example"]/"Data", kept, module=module)
        kept, empty_alias = compact_empty_alias_spans(row["example"]/"Data", kept, module=module)
        if MAP_NAMES[module] == "start":
            kept = compact_start_ambient_banks(row["example"]/"Data", kept, module=module, stream_extra_banks=True)
        if MAPS[module][0] == "e1m1" or gameplay[module].get("stockKnights"):
            kept, sprite_tails[module] = split_live_sprite_tail(row["example"]/"Data", kept, module)
        material_plans[module] = plan_materials(row["example"]/"Data", module,
                                                palette_map=obj[0] if obj else None)
        kept = replace_pixel_spans(kept, material_plans[module])
        kept, empty_composed_bytes = discard_empty_composed_directory(kept)
        kept = compact_q12_reciprocal_spans(kept)
        dense = (row["example"] / "Data/QuakeBSPQuakeCFunctions.bin").read_bytes()
        indexed = index_quakec_functions(dense)
        if indexed is not None:
            # START and E1M3 keep the descriptors inside the CPU overlay.
            # Its remaining code is relinked at the reduced offsets normally.
            carriers = [span for span in kept if span.name in ("BSP_QUAKEC_FUNCTIONS", "BSP_QUAKEC")
                        and dense in span.payload]
            if len(carriers) != 1 or carriers[0].payload.count(dense) != 1:
                raise ValueError("cannot uniquely locate the original QuakeC function table")
            carrier = carriers[0]
            kept[kept.index(carrier)] = replace(carrier, payload=carrier.payload.replace(dense, indexed))
            indexed_quakec[module] = indexed
        nodes = next(span for span in kept if span.name == "BSP_WORLD_NODES")
        planes = next(span for span in kept if span.name == "BSP_WORLD_PLANES")
        resident, tail = split_world_planes(nodes.payload, planes.payload)
        packed = dense_node_planes(nodes.payload, resident)
        if not packed[1] or restore_dense_node_planes(*packed) != (nodes.payload, resident):
            raise ValueError("world node plane order cannot be recovered losslessly")
        dense_nodes[module] = packed
        kept[kept.index(nodes)] = replace(nodes, payload=packed[0])
        kept[kept.index(planes)] = replace(planes, payload=packed[1])
        if tail:
            world_plane_tails[module] = tail
        if MAP_NAMES[module] in COMPACT_FACE_PLANE_MAPS:
            faces = next(span.payload for span in kept if span.name == "BSP_WORLD_FACES")
            planes = next(span for span in kept if span.name == "BSP_WORLD_FACE_PLANES")
            tagged = inline_axial_face_flags(faces, planes.payload)
            compact_planes[module] = compact_face_planes(tagged, planes.payload)
            kept[kept.index(planes)] = replace(planes, payload=compact_planes[module])
        owners = next(span for span in kept if span.name == "BSP_WORLD_FACE_OWNERS")
        packed_owners = compact_face_owners(owners.payload)
        if packed_owners is not None:
            kept[kept.index(owners)] = replace(owners, payload=packed_owners)
            face_owner_formats[module] = face_owner_format(packed_owners)
        visibility_plans[module] = build_visibility_stream(
            row["example"] / "Data", liquid_contacts=module == e1m1)
        # E1M1's long combat steps overlap the renderer best with resident grids.
        if MAPS[module][0] != "e1m1":
            lightmap_plans[module] = build_world_lightmap_plan(row["example"]/"Data")
            directory = (row["example"] / "Data/QuakeBSPWorldLightmapDirectory.bin").read_bytes()
            packed = compact_stream_directory(directory, groups=MAPS[module][0] in ("e1m3", "e1m4"))
            if len(packed) > HALFBANK:
                raise ValueError("compact lightmap directory exceeds one ROM half-bank")
            head = next(span for span in kept if span.name == "BSP_WORLD_LIGHTMAP_DIRECTORY")
            kept[kept.index(head)] = replace(head, payload=packed)
            kept = [span for span in kept if span.name != "BSP_WORLD_LIGHTMAP_DIRECTORY_TAIL"]
            lightmap_plans[module] = replace(lightmap_plans[module], compact_directory=packed)
        # The final playable link adds the X2 alias HUD clip and the boot-only
        # VBlank arm. The standalone sizing link has neither path.
        link_growth = {"GSU_ALIAS_VISIBILITY_CODE": 16, "BSP_QUAKEC": 26,
                       "GSUCODE": 32, "F3_GSUCODE": 32,
                       "GSU_MATERIAL_SAMPLER_ROM_CODE": 80, "F3_GSU_MATERIAL_SAMPLER_ROM_CODE": 80}
        if MAPS[module][0] == "e1m2":
            link_growth["GSU_ALIAS_VISIBILITY_CODE"] += 16
            link_growth["F3_GSU_ALIAS_VISIBILITY_CODE"] = 56
        # Only the relocated link includes the packed upper reciprocal decoder.
        # E1M1 also puts its checked and two-lamp variant dispatcher here.
        sky_growth = 64 if MAPS[module][0] == "e1m1" else (0 if MAPS[module][0] == "start" else 64)
        link_growth["BSP_CPU_MENU_FONT"] = 64
        link_growth["GSU_SKY_ROM_CODE"] = sky_growth
        link_growth["F3_GSU_SKY_ROM_CODE"] = 96 if MAPS[module][0] == "e1m1" else (0 if MAPS[module][0] == "start" else 64)
        if MAPS[module][0] == "e1m2":
            # Both scales decode the compact combat pose directory.
            link_growth["GSU_SKY_ROM_CODE"] += 160
            link_growth["F3_GSU_SKY_ROM_CODE"] += 160
        # Warm-switch, archived sound initialization and campaign mailbox code
        # only exist in a relocated playable module, after the sizing link.
        link_growth["BSP_CPU_WALK_RUN"] = (1408, 114, 114, 190, 67)[module] + 592
        link_growth["BSP_CPU_WALK_RUN"] += 192  # Split staging gates and their shared DMA routine.
        # The playable-only death camera shares the CPU walk tail and the X2
        # material code bank. Both display scales call the same GSU entry.
        link_growth["BSP_CPU_WALK_RUN"] += 224
        if MAPS[module][0] != "e1m1":
            link_growth["BSP_CPU_WALK_RUN"] += 224  # Live weapon bob and its speed thresholds.
        link_growth["GSU_MATERIAL_SAMPLER_ROM_CODE"] += 233 if MAPS[module][0] == "e1m2" else (240 if MAPS[module][0] in ("start", "e1m1") else 176)
        if MAPS[module][0] in ("start", "e1m1", "e1m2"):
            # Cached X2/X3 Flat brush edge + span walk + XOrder + projection/brush S/T skip installer/restorer.
            link_growth["BSP_CPU_WALK_RUN"] += 608 if MAPS[module][0] == "e1m2" else (576 if MAPS[module][0] == "start" else 432)
            link_growth["BSP_CPU_MAP_PALETTE"] = 32
            link_growth["BSP_QUAKEC"] += 96 if MAPS[module][0] == "e1m1" else (48 if MAPS[module][0] == "e1m2" else 32)
            # 64-byte unrolled FastROM checked sprite stream copy + Flat<->Full idle-cache handoff.
            link_growth["BSP_CPU_WALK_RUN"] += 896 if MAPS[module][0] == "e1m2" else (864 if MAPS[module][0] == "e1m1" else 768)
            link_growth["F3_GSU_SKY_ROM_CODE"] += 160 if MAPS[module][0] in ("start", "e1m2") else 192
            # Single shared 256B ROM popcount table in X2 ROM2 (X3 shares the same bank).
            link_growth["GSU_MATERIAL_SAMPLER_ROM_CODE"] += 184
        if MAPS[module][0] in ("e1m1", "e1m2"):
            # PointFractionShiftedDivide + PointFractionRecipDivide (+ WalkSquaredMagnitudeFast on E1M1)
            # + GruntSquareTable256 + unrolled 1-digit GruntSquareAllThreeFitted.
            link_growth["BSP_CPU_WALK_RUN"] += (416 + 864) if MAPS[module][0] == "e1m1" else (528 + 768)
        if MAPS[module][0] == "start":
            link_growth["BSP_CPU_WALK_RUN"] += 576  # Leaf selection, two fade voices, and the packed mask.
            link_growth["BSP_CPU_WALK_RUN"] += 144  # Defer live gameplay while the painter starts.
            link_growth["BSP_CPU_START_HAZARDS"] = 24  # Sample the lowered death eye for the palette.
            link_growth["BSP_QUAKEC"] += 224  # Checked empty volumes for live hazard traces.
        if MAPS[module][0] == "e1m1":
            # The packed X3 alias mask scans live X bounds and clipped bytes.
            link_growth["F3_GSU_SKY_ROM_CODE"] += 128
            # The relocated walk and point loaders both shorten mover adds.
            link_growth["BSP_QUAKEC"] += 32 + 224
            # Lazy QuakeC handlers grow beyond the standalone sizing bank.
            link_growth["BSP_QUAKEC"] += 176
            # The linked comparison and IFNOT handlers share one result tail.
            link_growth["BSP_QUAKEC"] += 176
            # Recover bank-local VM space from the compact startup template.
            entrance_edicts[module] = compact_entrance_edicts(kept, row["example"] / "Data")
            link_growth["BSP_QUAKEC"] += 608 + 512
            link_growth["BSP_QUAKEC_FUNCTIONS"] = 320
            # The generated vector blocks and fused state-call handlers live beside bytecode in the VM bank.
            link_growth["BSP_QUAKEC_BYTECODE"] = VECTOR_BLOCK_ROM_RESERVATION + 768
            # The X2 lighting link stores its Flat brush depth+material patch templates and
            # 1-byte paired stride patcher in ROM.
            link_growth["GSU_PAIRED_WORLD_ROM_CODE"] = 29 + 56 + 20
            # The X3 Flat brush link stores the same patch templates in ROM3.
            link_growth["F3_GSU_TEXTURE_GENERAL_ROM_CODE"] = 29
            # BrushAppendExternalStaticBatchROM (+144B) lives in GSU_LIGHTMAP_UNPACK_ROM_CODE.
            link_growth["GSU_LIGHTMAP_UNPACK_ROM_CODE"] = 96 + 144
            link_growth["F3_GSU_LIGHTMAP_UNPACK_ROM_CODE"] = 48 + 144
            for prefix in ("", "F3_"):
                link_growth[prefix + "GSU_FACE_COLOR_CODE"] = 16
        if MAPS[module][0] in ("e1m1", "start", "e1m2"):
            pass  # F3_GSU_T4_REPLAY_BOUNDS_CODE fits without extra growth; reclaim 315 B for GSU ROM contours.
        if obj:
            link_growth["GSU_T4_REPLAY_BOUNDS_CODE"] = 54
            link_growth["BSP_QUAKEC"] += 72
            table = next(span for span in kept if span.name == "BSP_WEAPON_TABLES")
            world = next(span for span in kept if span.name == "BSP_WORLD_TEXTURE_AUX")
            data = row["example"]/"Data"
            if (len(flash_palette) != 512 or not table.payload.endswith(flash_palette)
                    or (data/"QuakeBSPFlashPalette.bin").read_bytes() != flash_palette
                    or (data/"QuakeBSPTextureDisplayTilemap.bin").read_bytes() != tilemap
                    or world.payload.count(tilemap) != 1):
                raise ValueError("playable palette or X2 tilemap differs from its native boot contract")
            kept[kept.index(world)] = replace(world, payload=world.payload.replace(tilemap, b""))
            kept[kept.index(table)] = replace(
                table, payload=shared_weapon_table + (flash_palette if module == 0 else b""))
        if MAPS[module][0] in ("start", "e1m2", "e1m3", "e1m4"):
            # The final link installs and restores both Flat world GSU entry points.
            link_growth["BSP_QUAKEC"] += 38
        if MAPS[module][0] == "e1m2" and not obj:
            # Even without the OBJ path, the near handlers live beside bytecode.
            link_growth["BSP_QUAKEC_BYTECODE"] = VECTOR_BLOCK_ROM_RESERVATION + 768
        if MAPS[module][0] in ("start", "e1m2"):
            # START and E1M2 enable X3 world clip, paired X2/X3 world raster, and signed/zero-T lightmap helpers.
            link_growth["F3_GSU_SKY_ROM_CODE"] += 64
            link_growth["GSU_PAIRED_WORLD_ROM_CODE"] = 29 + 56 + 20
            link_growth["F3_GSU_TEXTURE_GENERAL_ROM_CODE"] = 0x230 if MAPS[module][0] == "start" else 32
            link_growth["GSU_LIGHTMAP_UNPACK_ROM_CODE"] = 80 + (144 if MAPS[module][0] == "e1m2" else 0)
            link_growth["F3_GSU_LIGHTMAP_UNPACK_ROM_CODE"] = 16 + (144 if MAPS[module][0] == "e1m2" else 0)
            for prefix in ("", "F3_"):
                link_growth[prefix + "GSU_FACE_COLOR_CODE"] = 16
        if MAPS[module][0] in ("e1m1", "start", "e1m2"):
            # X2/X3 sky/turbulence TextureRasterFinishRightROM + X2 large-reciprocal ROM2 helpers + fast BrushMaskReuse + single-bank brush streams + shared X2/X3 N-span BrushStageCoveredROM.
            link_growth["GSU_SKY_ROM_CODE"] = link_growth.get("GSU_SKY_ROM_CODE", 0) + (240 if MAPS[module][0] == "e1m2" else (464 if MAPS[module][0] == "start" else 336))
            link_growth["F3_GSU_SKY_ROM_CODE"] = link_growth.get("F3_GSU_SKY_ROM_CODE", 0) + (208 if MAPS[module][0] == "start" else (0 if MAPS[module][0] == "e1m2" else 32)) + (0 if MAPS[module][0] == "e1m2" else 64)
            if MAPS[module][0] in ("start", "e1m1"):
                link_growth["F3_GSU_ALIAS_VISIBILITY_CODE"] = link_growth.get("F3_GSU_ALIAS_VISIBILITY_CODE", 0) + 16
            if MAPS[module][0] == "start":
                link_growth["BSP_QUAKEC_FUNCTIONS"] = link_growth.get("BSP_QUAKEC_FUNCTIONS", 0) + 384
            if MAPS[module][0] == "e1m2":
                link_growth["BSP_QUAKEC_FUNCTIONS"] = link_growth.get("BSP_QUAKEC_FUNCTIONS", 0) + 256
            if MAPS[module][0] in ("start", "e1m1", "e1m2"):
                link_growth["BSP_CPU_WALK_RUN"] = link_growth.get("BSP_CPU_WALK_RUN", 0) + (48 if MAPS[module][0] == "start" else (80 if MAPS[module][0] == "e1m2" else 96))
            link_growth["F3_GSU_PAIRED_WORLD_ROM_CODE"] = 29 + 56 + 8 + 20
            # Per-frame X2 world screen-cache builder + X2 Flat post-loop + MVN loader (upper CPU ROM) + X2/X3 T4 world-screen replay.
            # Include the X2 Flat mask projector in the staged screen code.
            link_growth["BSP_CPU_MAP_PALETTE"] = link_growth.get("BSP_CPU_MAP_PALETTE", 0) + 488 + 128
            link_growth["GSU_T4_PROJECTION_CODE"] = link_growth.get("GSU_T4_PROJECTION_CODE", 0) + 56
            link_growth["F3_GSU_T4_PROJECTION_CODE"] = link_growth.get("F3_GSU_T4_PROJECTION_CODE", 0) + 64
            # Direct compact ROM reciprocal lookup for TextureShadeDepthMissCold + WorldScreenDepthMissDirect in GSUCODE/F3_GSUCODE.
            link_growth["GSUCODE"] = link_growth.get("GSUCODE", 0) + (40 if MAPS[module][0] == "e1m2" else 56)
            link_growth["F3_GSUCODE"] = link_growth.get("F3_GSUCODE", 0) + 168
            # X3 Flat cold stubs: BakedDrawTileSpanColored trampoline in F3_GSU_BRUSH_CODE (<= $AA70),
            # FlatX3EdgeDivideQ12Slow in F3_GSU_AUX_CODE, and cold span/edge fallbacks in F3_GSU_TEXTURE_GENERAL_ROM_CODE.
            link_growth["F3_GSU_BRUSH_CODE"] = link_growth.get("F3_GSU_BRUSH_CODE", 0) + 16
            link_growth["F3_GSU_TEXTURE_GENERAL_ROM_CODE"] = link_growth.get("F3_GSU_TEXTURE_GENERAL_ROM_CODE", 0) + 160
            # X2 BrushAliasDepthProof helpers in GSU_ALIAS_VISIBILITY_CODE and GSU_SKY_ROM_CODE,
            # plus X2 Flat 2-pass DDA cold helpers in GSUCODE, GSU_AUX_CODE, and GSU_TEXTURE_GENERAL_ROM_CODE.
            link_growth["GSU_SKY_ROM_CODE"] = link_growth.get("GSU_SKY_ROM_CODE", 0) + 80
            if MAPS[module][0] == "e1m2":
                link_growth["GSU_AUX_CODE"] = link_growth.get("GSU_AUX_CODE", 0) + 24
            link_growth["GSU_TEXTURE_GENERAL_ROM_CODE"] = link_growth.get("GSU_TEXTURE_GENERAL_ROM_CODE", 0) + 288
            # Direct brush projection in MSU-stored GSU_BRUSH_CODE + Flat cold helpers in GSUCODE (0 GSU ROM bytes).
            link_growth["GSU_BRUSH_CODE"] = link_growth.get("GSU_BRUSH_CODE", 0) + 128
            link_growth["F3_GSU_BRUSH_CODE"] = link_growth.get("F3_GSU_BRUSH_CODE", 0) + 128
            link_growth["GSUCODE"] = link_growth.get("GSUCODE", 0) + (48 if MAPS[module][0] == "e1m2" else 80)
            if MAPS[module][0] in ("start", "e1m1"):
                link_growth["GSUCODE"] += 48  # BrushMixedShortFracCold relocated to GSUCODE (MSU-1 staged, 0 ROM bytes).
            link_growth["BSP_QUAKEC"] = link_growth.get("BSP_QUAKEC", 0) + 64
            link_growth["BSP_CPU_WALK_RUN"] = link_growth.get("BSP_CPU_WALK_RUN", 0) + 32
        if MAPS[module][0] == "start":
            # FlatPrepareProjectionDivide patching in InstallFlatWorldRaster/RestoreFullWorldRaster.
            link_growth["BSP_QUAKEC"] += 16
        if MAPS[module][0] in ("e1m2", "e1m3"):
            # The relocated module validates mover-aware mixed tokens and copies
            # the cached exit-variant table through WRAM.
            link_growth["BSP_QUAKEC"] += 85
        if MAPS[module][0] == "e1m3":
            # The relocated module receives campaign inventory and stages live projectiles.
            link_growth["BSP_QUAKEC"] += 64
            link_growth["BSP_CPU_WALK_RUN"] += 96
        if MAPS[module][0] in ("e1m1", "e1m2", "e1m3"):
            # PlayableBrushOverrideFaceMasks table in GSU_SKY_ROM_CODE and F3_GSU_SKY_ROM_CODE.
            override_reserve = 80 if MAPS[module][0] == "e1m2" else (48 if MAPS[module][0] == "e1m1" else 32)
            link_growth["GSU_SKY_ROM_CODE"] = link_growth.get("GSU_SKY_ROM_CODE", 0) + override_reserve
            link_growth["F3_GSU_SKY_ROM_CODE"] = link_growth.get("F3_GSU_SKY_ROM_CODE", 0) + override_reserve
        if MAPS[module][0] == "e1m2":
            # Only the combined cartridge can retain an opaque world.
            link_growth["BSP_CPU_QUAKEC_BOOT"] = 80
            link_growth["BSP_CPU_WALK_RUN"] += 192  # Campaign mailbox writer.
            # E1M2Footing moves into BSP_CPU_FOOTING_LOOKUP when ShotCompiled fits.
            link_growth["BSP_CPU_WALK_RUN"] += 128
            # E1M2 mover groups, GruntClearOfActors and the linked player-floor call.
            link_growth["BSP_QUAKEC"] += 96 + 3
        if obj and MAPS[module][0] == "e1m4":
            # Queued brush uploads and the relocated liquid/intermission paths.
            link_growth["BSP_QUAKEC"] += 96
        if obj and MAPS[module][0] == "e1m2":
            # Bracket simulation for deferred uploads and invalidate the
            # resident framebuffer when a collision mover changes pose.
            link_growth["BSP_QUAKEC"] += 8 + 377 + 48 + 32  # Carried weapon OBJ, HUD, queue-wait, compiled hull.
            link_growth["BSP_QUAKEC_BYTECODE"] = VECTOR_BLOCK_ROM_RESERVATION + 480
            link_growth["BSP_CPU_WALK_RUN"] += 256  # Prefetched gameplay defer/capture helpers.
        if obj and MAPS[module][0] in ("e1m2", "e1m4"):
            # The final streamed link services opaque-frame snapshot DMA.
            link_growth["BSP_QUAKEC"] += 128
        if MAPS[module][0] == "e1m1" and obj:
            # Keep the existing packing size class when the point trace shrinks.
            # Its order leaves bank-local tails for the late CPU audio code.
            qc_size = next(len(span.payload) for span in kept if span.name == "BSP_QUAKEC")
            link_growth["BSP_QUAKEC"] = max(link_growth["BSP_QUAKEC"], 0x80E9 - qc_size) + 32
            # PointTraceVerticalResume adds a 3-byte JML to ShotCompiled::VerticalDispatch.
            link_growth["BSP_WALK_HULL"] = link_growth.get("BSP_WALK_HULL", 0) + 4
        # Stream the 16 KiB natural lightmap colormap from MSU-1 at boot/mode-switch,
        # leaving only the 256 B level-zero colormap resident in Fast CPU ROM.
        lm_span = next((s for s in kept if s.name == "BSP_LIGHTMAP_COLORMAPS"), None)
        if lm_span is not None and len(lm_span.payload) == 256 + 16384:
            kept[kept.index(lm_span)] = replace(lm_span, payload=lm_span.payload[:256])
        # Stream RuntimeMenuFont + RuntimeMenuHighlightFont (2,816 B) from MSU-1 at boot,
        # leaving only the 123 B highlight glyph table + CONCHARS palette in Fast CPU ROM.
        mf_span = next((s for s in kept if s.name == "BSP_CPU_MENU_FONT"), None)
        if mf_span is not None and len(mf_span.payload) > 224:
            kept[kept.index(mf_span)] = replace(mf_span, payload=bytes(224))
            link_growth["BSP_CPU_MENU_FONT"] = 0
        vp_span = next((s for s in kept if s.name == "VIEWPORT_DATA"), None)
        if obj and vp_span is not None and len(vp_span.payload) > 1088:
            kept[kept.index(vp_span)] = replace(vp_span, payload=vp_span.payload[:1088])
        # Reclaim unused sizing-link GSU-ROM slack from relocated AUX/TAIL segments into world contours.
        aux_trims = {"e1m3": (("GSU_AUX_CODE", 640), ("F3_GSU_AUX_CODE", 640)),
                     "e1m4": (("GSU_AUX_CODE", 640), ("F3_GSU_AUX_CODE", 640)),
                     "start": (("F3_GSU_AUX_CODE", 256), ("GSU_TEXTURE_TAIL_CODE", 32), ("F3_GSU_TEXTURE_TAIL_CODE", 32)),
                     "e1m1": (("F3_GSU_AUX_CODE", 192), ("GSU_TEXTURE_TAIL_CODE", 32), ("F3_GSU_TEXTURE_TAIL_CODE", 32)),
                     "e1m2": (("F3_GSU_AUX_CODE", 192), ("GSU_TEXTURE_TAIL_CODE", 32), ("F3_GSU_TEXTURE_TAIL_CODE", 32))}
        for trim_seg, trim_bytes in aux_trims.get(MAPS[module][0], ()):
            t_span = next((s for s in kept if s.name == trim_seg), None)
            if t_span is not None and len(t_span.payload) > trim_bytes + 64:
                kept[kept.index(t_span)] = replace(t_span, payload=t_span.payload[:-trim_bytes])
        # WalkProduct11585/7327 tables move into the shared
        # BSP_CPU_POINT_ALIGNED_DIVIDE placement in the playable link.
        if MAPS[module][0] in ("e1m1", "e1m2"):
            carrier = "BSP_QUAKEC_INIT" if MAPS[module][0] == "e1m2" else "BSP_QUAKEC_BYTECODE"
            tables = next(s for s in kept if s.name == carrier)
            kept[kept.index(tables)] = replace(tables, payload=tables.payload[:-4096])
        # Stream map-specific SPC BRR samples (BSP_CPU_MAP_SOUND) from MSU-1 once at map load,
        # freeing ~30.6 KiB of Fast CPU ROM for compiled E1M1 walk/shot hulls.
        ms_span = next((s for s in kept if s.name == "BSP_CPU_MAP_SOUND"), None)
        if ms_span is not None:
            map_sound_payloads[module] = ms_span.payload
            kept = [s for s in kept if s.name != "BSP_CPU_MAP_SOUND"]
            link_growth["BSP_CPU_WALK_RUN"] = link_growth.get("BSP_CPU_WALK_RUN", 0) + 160
        # Stream shared weapon BRR samples (BSP_CPU_WEAPON_SOUND, 6,921 B) from MSU-1
        # at boot and on SSG/Nailgun swaps, reclaiming contiguous Fast CPU ROM.
        ws_span = next((s for s in kept if s.name == "BSP_CPU_WEAPON_SOUND"), None)
        if ws_span is not None:
            weapon_sound_payloads[module] = ws_span.payload
            kept = [s for s in kept if s.name != "BSP_CPU_WEAPON_SOUND"]
            link_growth["BSP_CPU_WALK_RUN"] = link_growth.get("BSP_CPU_WALK_RUN", 0) + 144
        link_growth["BSP_CPU_WALK_RUN"] = link_growth.get("BSP_CPU_WALK_RUN", 0) + 272 + 96  # +96 for ShotClipActorBounds.
        if MAPS[module][0] == "e1m1":
            link_growth["BSP_CPU_WALK_RUN"] += 6400; link_growth["BSP_QUAKEC"] = link_growth.get("BSP_QUAKEC", 0) + 208
        elif MAPS[module][0] == "e1m2":
            link_growth["BSP_CPU_WALK_RUN"] += 4128; link_growth["BSP_QUAKEC"] = link_growth.get("BSP_QUAKEC", 0) + 160
        elif MAPS[module][0] == "e1m4":
            link_growth["BSP_CPU_WALK_RUN"] -= 64
        spans.extend(replace(span, payload=span.payload + b"\xff" * link_growth[span.name])
                     if span.name in link_growth else
                     replace(span, payload=weapon_payload) if span.name == "BSP_WEAPON_DATA0" else span
                     for span in kept)
        if obj:
            # The source link has no hardware HUD. Reserve its relocated CPU code.
            spans.append(Span(module, "BSP_CPU_STATUS_HUD_OBJ", 0, 0, bytes(0xF0)))
        if MAP_NAMES[module] in ("start", "e1m2") and not any(span.name == "F3_GSU_TEXTURE_GENERAL_ROM_CODE" for span in kept):
            # The START/E1M2 X3 walker is emitted only in the relocated playable module.
            # Group it with the other executable images in the sizing ROM3 bank.
            general = next(span for span in kept if span.name == "GSU_TEXTURE_GENERAL_ROM_CODE")
            spans.append(Span(module, "F3_GSU_TEXTURE_GENERAL_ROM_CODE",
                              general.original_offset, 0, bytes(0x220 if MAP_NAMES[module] == "start" else 32)))
        for prefix in ('', 'F3_'):
            # E1M1, START, and E1M2 X3 install their alias ownership helper in the adjacent
            # window that holds the paired and Flat world code at X2.
            size = 0x400 if prefix == 'F3_' and MAPS[module][0] in ("e1m1", "start", "e1m2") else 0x200
            spans.append(Span(module, prefix + 'GSU_FACE_COLOR_CODE', 0, 0x703400, bytes(size)))
        spans.append(Span(module, "GSU_FLAT_MONOTONE_CODE", 0, 0x703600, bytes(0x200)))
        if MAP_NAMES[module] in ("e1m1", "start", "e1m2"):
            for prefix in ("", "F3_"):
                spans.append(Span(module, prefix + "GSU_FLAT_BRUSH_STAGE_CODE", 0, 0x70DB40, bytes(0x2F0)))
        if MAP_NAMES[module] in ("e1m1", "start", "e1m2"):
            # X3 paired world code + ROM3 helper are emitted only when PLAYABLE_E1M1_SHADED_PROJECTOR is defined.
            if not any(span.name == "F3_GSU_PAIRED_WORLD_CODE" for span in kept):
                spans.append(Span(module, "F3_GSU_PAIRED_WORLD_CODE", 0, 0x703400, bytes(0x400)))
            if not any(span.name == "F3_GSU_PAIRED_WORLD_ROM_CODE" for span in kept):
                paired_rom = next(span for span in kept if span.name == "GSU_PAIRED_WORLD_ROM_CODE")
                spans.append(Span(module, "F3_GSU_PAIRED_WORLD_ROM_CODE",
                                  paired_rom.original_offset, 0, bytes(len(paired_rom.payload) + 32 + 56 + 8 + 32 + 20)))
        budget.update(materialPool=material_plans[module].report(),
                      emptyAliasCompaction=empty_alias, emptyComposedDirectoryBytes=empty_composed_bytes,
                      worldTailCompaction=world_tail, brushTextureCompaction=brush_tails,
                      structuralCompaction=structure)
        _json(output/f"{MAPS[module][0]}-texture-budget.json", budget)
    from snes_tooling.quake.quake_switchable_lights import DIRECTORY_SEGMENT, build_switchable_lights
    e1m1_idx = MAP_NAMES.index("e1m1")
    e1m1_source_data = baselines[e1m1_idx]["example"] / "Data"
    lights = build_switchable_lights(e1m1_source_data, PakArchive(pak), palette_map=obj[0] if obj else None)
    e1m1_lm_plan = build_world_lightmap_plan(e1m1_source_data)
    e1m1_packed_lm = pack_resident_lightmap_banks(
        (e1m1_source_data / "QuakeBSPWorldLightmapDirectory.bin").read_bytes(),
        e1m1_lm_plan,
        excluded_faces={face for face, _ in lights.faces[0]},
        nibbles=True,
    )
    for idx, chunk in enumerate(e1m1_packed_lm.chunks):
        key = (e1m1_idx, f"BSP_WORLD_LIGHTMAP_{idx}")
        pos = next(i for i, span in enumerate(spans) if span.key == key)
        spans[pos] = replace(spans[pos], payload=chunk)
    vertex_groups = [brush_vertex_group(row['example']/'Data', module)
                     for module, row in enumerate(baselines)]
    # ld65 bounds every module's code to this reserved prefix and compose
    # independently checks the reclaimed window before writing cartridge data.
    # Keep the reclaimed E1M4 asset space and allow for the boot/mode-switch
    # colormap loader and the recorded-input code in each module.
    # E1M2 also snapshots the animation clock at both command fences.
    cpu_code_limits = ((0x6883, 0x552E, 0x5FA5, 0x69B0, 0x5625) if tape_boot is not None
                       else (0x6800, 0x5490, 0x5F10, 0x6920, 0x5620))
    layout = LevelLayout(spans, classic_groups=vertex_groups, reclaim_module_tails=True,
                         cpu_code_limits=cpu_code_limits,
                         hardware_weapon_obj=obj is not None)
    layout.face_owner_formats = face_owner_formats
    layout.compact_face_planes = compact_planes
    layout.dense_nodes = dense_nodes
    layout.world_plane_tails = world_plane_tails
    layout.entrance_edicts = entrance_edicts
    layout.material_plans = material_plans
    layout.world_lightmap_plans = lightmap_plans
    layout.packed_resident_lightmaps = {e1m1_idx: e1m1_packed_lm}
    layout.world_coordinate_modules = tuple(range(len(MAPS)))
    layout.empty_composed = True
    layout.compact_q12_reciprocals = True
    layout.stream_smpcode = True
    layout.world_affine_uv = {
        module: build_world_affine_uv(
            row["example"]/"Data",
            extra_modes=MAP_NAMES[module] in WORLD_AFFINE_VARIANT_MAPS,
            descriptor_modes=MAP_NAMES[module] in ("start", "e1m1", "e1m2"),
        )
        for module, row in enumerate(baselines)
    }
    # Keep the densest PVS-visible grids resident alongside the moving castle geometry.
    # Allocate START first so it always keeps bank $60 ($200000), then E1M2.
    visible = {
        module: plan.without_backfaces(baselines[module]["example"] / "Data")
        for module, plan in visibility_plans.items()
        if MAP_NAMES[module] in ("start", "e1m1", "e1m2")
    }
    layout.resident_world_lightmaps = {}
    allocate_resident_lightmaps(workspace, layout, baselines, "start",
                               low=0x200000, high=GSU_ROM_BYTES,
                               max_bytes=START_RESIDENT_LIGHTMAP_BYTES, bank_bytes=0x10000,
                               visibility=visible[MAP_NAMES.index("start")])
    from snes_tooling.quake.quake_castle_lights import place_castle_lights
    castle_styles = build_switchable_lights(baselines[MAP_NAMES.index("e1m2")]["example"] / "Data",
                                           PakArchive(pak), palette_map=obj[0] if obj else None, map_name="e1m2")
    allocate_resident_lightmaps(workspace, layout, baselines, "e1m2",
                               excluded={face for face, _ in castle_styles.faces[0]},
                               low=0x200000, high=GSU_ROM_BYTES,
                               max_bytes=E1M2_RESIDENT_LIGHTMAP_BYTES, bank_bytes=0x10000,
                               visibility=visible[MAP_NAMES.index("e1m2")])
    reserved_mover_tail = (
        reserve_fx3_mover_tail_gsu(layout, e1m1_idx, e1m1_source_data) if fx3_mover_tail else None
    )
    forward = obj[0] if obj else None
    hud = build_status_hud(palette_map=forward)
    display_palettes = []
    layout.textureless_palettes = []
    for row in baselines:
        natural, diagnostic, flash = weapon_display_palettes(row, forward)
        textureless, lightmap_rows = textureless_display_palette(
            hud, natural, diagnostic, weapon_obj=obj is not None)
        display_palettes.append((natural, textureless, flash))
        layout.textureless_palettes.append((textureless, lightmap_rows))
    if obj:
        hud = pack_status_hud_overlays(hud, tuple(dict.fromkeys(
            palette for scene in display_palettes for palette in scene)), poses)
    hud_parts = {"hud-maps": hud.maps, "hud-glyphs": hud.glyphs}
    layout.presentation_parts = dict(hud_parts)
    layout.runtime_menu_font = build_runtime_menu_font(pak)
    if obj:
        layout.weapon_obj = obj
        start = MAP_NAMES.index('start')
        _, start_messages = hub_centerprints(gameplay[start]['hub'])
        _, messages = hub_centerprints(gameplay[MAP_NAMES.index("e1m1")]["hub"])
        start_centerprints = encode_centerprints(start_messages)
        layout.e1m1_message_offset = len(start_centerprints)
        layout.e1m1_message_lines = max(len(centerprint_rows(message)) for message in messages)
        centerprints = start_centerprints + encode_centerprints(
            messages, line_capacity=layout.e1m1_message_lines, pickup_rows=True)
        _, castle_messages = hub_centerprints(gameplay[MAP_NAMES.index("e1m2")]["hub"])
        layout.e1m2_message_offset = len(centerprints)
        layout.e1m2_message_lines = max(len(centerprint_rows(message)) for message in castle_messages)
        centerprints += encode_centerprints(castle_messages, line_capacity=layout.e1m2_message_lines, pickup_rows=True)
        pickup_rows, pickup_font = build_pickup_display(pak)
        layout.pickup_row_offset = len(centerprints)
        layout.pickup_font_offset = len(centerprints) + len(pickup_rows)
        layout.pickup_font_bytes = len(pickup_font)
        layout.pickup_font_data = pickup_font
        layout.pickup_blend = build_pickup_blend()
        layout.presentation_parts["pickup-blend"] = layout.pickup_blend
        display = (encode_display_tints(display_palettes[start]), centerprints + pickup_rows)
        # Each page has its own descriptors and compact OAM DMA source, all within one CPU bank.
        placements = obj[3]
        payloads = (obj[0], *placements, OAM_PAD, *display)
        layout.weapon_obj_payloads = payloads
        weapon_parts = {f"weapon-{i}": data for i, data in enumerate(payloads)}
        layout.presentation_parts.update(weapon_parts)
        layout.weapon_alias_ranges = {}
        for module, row in enumerate(baselines):
            data = row["example"]/"Data"
            alias = json.loads((data/"QuakeBSPAliasAssets.json").read_bytes())["format"]
            chunks = [(data/f"QuakeBSPAliasRuntime{i}.bin").read_bytes() for i in range(alias["chunkCount"])]
            layout.weapon_alias_ranges[module] = alias_pixel_ranges(chunks, alias["storagePhysicalHalfbanks"])
    from snes_tooling.quake.quake_castle_sprites import make_castle_sprites
    e1m2_idx = MAP_NAMES.index("e1m2")
    castle_poses = make_castle_sprites(PakArchive(pak), baselines[e1m2_idx]["example"] / "Data", obj[0] if obj else None)
    layout.castle_pose_address = layout.allocator.allocate(
        len(castle_poses.directory), (e1m2_idx, "castle pose directory"), low=0, high=GSU_ROM_BYTES, alignment=2)
    layout.indexed_quakec = indexed_quakec
    # The playable modules discard the source-only camera tables. Reserve the
    # fixed footing bank before filling that newly available CPU ROM space.
    e1m1_data = baselines[e1m1]["example"] / "Data"
    band, layout.footing_band_include = footing_band.build_footing_band(e1m1_data)
    size = footing_band.CODE_BYTES + len(band)
    footing = Span(e1m1, footing_band.SEGMENT, 0, 0, band)
    layout.allocator.reserve(footing_band.ROM_START, size, footing.key)
    layout.spans[footing.key] = footing
    layout.placements[footing.key] = Placement(footing_band.ROM_START, size, "cpu")
    clear_geometry = place_walk_empty_atlas(layout, e1m1, e1m1_data)
    for sparse_name in ("e1m1", "e1m2", "e1m4"):
        compact_sparse_initial(layout, sparse_name, baselines[MAP_NAMES.index(sparse_name)]["example"] / "Data")
    share_stock_quakec_program(layout, [row["example"] / "Data" for row in baselines])
    # This deterministic texture-preserving order leaves room for the late
    # CPU segments after the tape modules consume the extra lower ROM space.
    layout.allocate(preferred_seed=2 if tape_boot is not None else None)
    place_explobox_walk_resume(layout, e1m1, baselines[e1m1]["example"] / "Data")
    layout.status_hud = (hud, None, layout.presentation_offsets["hud-maps"], layout.presentation_offsets["hud-glyphs"])
    if obj:
        offsets = tuple(layout.presentation_offsets[name] for name in weapon_parts)
        # All modules read the same far pointers. Keep one table in upper CPU ROM.
        pointers = b"".join(cpu_address(offset).to_bytes(3, "little") for offset in offsets[1:-3])
        directory = layout.allocator.allocate(len(pointers), ("shared", "weapon page pointers"),
            low=GSU_ROM_BYTES, high=ROM_BYTES, alignment=2, bank_bytes=65536)
        layout.weapon_obj_offsets = (*offsets[:-2], directory, *offsets[-2:])
        layout.weapon_obj_payloads = (*payloads[:-2], pointers, *payloads[-2:])
    with ThreadPoolExecutor(max_workers=len(MAPS)) as executor:
        data = [row['example'] / 'Data' for row in baselines]
        layout.face_colors = dict(enumerate(executor.map(bake_face_colors, data)))
    if obj:
        layout.face_colors = {module: tuple(colors.translate(obj[0]) for colors in pair)
                              for module, pair in layout.face_colors.items()}
    layout.brush_color_locations = dict(enumerate(
        brush_material_location(json.loads((path / 'QuakeBSPBrushAssets.json').read_bytes()))[0]
        for path in data))
    # E1M1's BRR and point-trace helpers fit in bank-local CPU tails.
    # Allocate after GSU placement. Spill to its remaining CPU mirrors
    # only when upper ROM has no bank-local slot.
    packed_blend = getattr(layout, "pickup_blend_packed", False)
    late_cpu_segments = [(e1m1, name, size) for name, size in E1M1_LATE_CPU_SEGMENTS]
    late_cpu_segments.append((e1m1, PICKUP_PALETTE_SEGMENT, 448 if packed_blend else 384))
    if packed_blend:
        late_cpu_segments.append((MAP_NAMES.index("e1m2"), PICKUP_PALETTE_SEGMENT, 320))
    for module, name, size in late_cpu_segments:
        if name == PICKUP_PALETTE_SEGMENT:
            size += 257  # Static pickup masks plus the final A16 guard byte.
        span = Span(module, name, 0, 0, bytes(size))
        offset = layout.allocator.allocate_cpu(size, span.key, alignment=16)
        layout.spans[span.key] = span
        layout.placements[span.key] = Placement(offset, size, "cpu")
    directory_offset = layout.allocator.allocate_cpu(lights.directory_bytes, (e1m1, DIRECTORY_SEGMENT))
    layout.switched_grid_directory = {e1m1: directory_offset}
    # Far loads let the support directory travel with its lookup routine,
    # leaving the rectangle records in the existing interpreter bank.
    hull = integer_definitions((data[e1m1] / "PlayableWalkHull.i").read_text(encoding="ascii"))
    from snes_tooling.quake.quake_playable_footing import build_e1m1_corner_support, build_e1m1_fine_support
    from snes_tooling.quake.quake_e1m1_walk_floor import build_e1m1_walk_floor_indexed
    layout.corner_support = build_e1m1_corner_support(data[e1m1], hull)
    actor_ray_filter_bytes = 0xB0
    layout.fine_support = build_e1m1_fine_support(data[e1m1], hull)
    e1m1_wf_payload, e1m1_wf_info = build_e1m1_walk_floor_indexed(data[e1m1])
    if e1m1_wf_payload:
        layout.e1m1_walk_floor = e1m1, e1m1_wf_payload, e1m1_wf_info
    e1m1_wf_bytes = (len(e1m1_wf_payload) + 192) if e1m1_wf_payload else 0
    footing_bytes = (336 + hull["PLAYABLE_SHOT_SUPPORT_BYTES"] + 192 + len(layout.corner_support[0])
                     + 256 + actor_ray_filter_bytes + 8 + e1m1_wf_bytes)
    late_spans = [(shot_pair, 16)] if shot_pair is not None else []
    late_spans.append((Span(e1m1, FOOTING_SEGMENT, 0, 0, bytes(footing_bytes)), 2))
    late_spans.append((lift_collision, 16))
    for span, alignment in late_spans:
        size = len(span.payload)
        offset = layout.allocator.allocate_cpu(size, span.key, alignment=alignment)
        layout.spans[span.key] = span
        layout.placements[span.key] = Placement(offset, size, "cpu")
    layout.switched_grid_records = lights.allocate_grid_records(layout.allocator, e1m1)
    castle_lights = place_castle_lights(castle_styles, layout, e1m2_idx)
    for brush_mod in (e1m2_idx, e1m1, MAP_NAMES.index("start")):
        mixed_span = Span(brush_mod, "GSU_BRUSH_MIXED_ROM_CODE", 0, 0, bytes(560))
        mixed_offset = layout.allocator.allocate(
            560, mixed_span.key, low=0, high=GSU_ROM_BYTES, alignment=16, bank_bytes=0x8000,
        )
        layout.spans[mixed_span.key] = mixed_span
        layout.placements[mixed_span.key] = Placement(mixed_offset, 560, "gsu")
    # Allocate raw world contour shards after E1M1's switched lightmap grids so
    # E1M1 switched grids never spill to MSU-1. Share the remaining space
    # between E1M1, START, and the castle (3:2:3 split).
    layout.raw_world_contours = {}
    # Reserve the mandatory contiguous brush code before using spare space
    # for optional world contours. A fractional share may be fragmented.
    for brush_mod in (e1m2_idx, e1m1, MAP_NAMES.index("start")):
        setup_span = Span(brush_mod, "GSU_BRUSH_SETUP_ROM_CODE", 0, 0, bytes(656))
        setup_offset = layout.allocator.allocate(
            656, setup_span.key, low=0, high=GSU_ROM_BYTES, alignment=16, bank_bytes=0x8000,
        )
        layout.spans[setup_span.key] = setup_span
        layout.placements[setup_span.key] = Placement(setup_offset, 656, "gsu")
    from snes_tooling.quake.quake_playable_sprite_stream import plan_castle_sprite_copies
    layout.sprite_copies = plan_castle_sprite_copies(layout, e1m2_idx, baselines[e1m2_idx]["example"] / "Data")
    for brush_mod in (e1m2_idx, e1m1, MAP_NAMES.index("start")):
        stage_size = 4720 if brush_mod == e1m2_idx else (1232 if brush_mod == e1m1 else 3968)
        stage_span = Span(brush_mod, "GSU_BRUSH_STAGE_ROM_CODE", 0, 0, bytes(stage_size))
        stage_offset = layout.allocator.allocate(
            stage_size, stage_span.key, low=0, high=GSU_ROM_BYTES, alignment=16, bank_bytes=0x8000,
        )
        layout.spans[stage_span.key] = stage_span
        layout.placements[stage_span.key] = Placement(stage_offset, stage_size, "gsu")
    shares = {e1m1: 3, e1m2_idx: 3, MAP_NAMES.index("start"): 2}
    remaining = sum(shares.values())
    for module, share in shares.items():
        budget = contour_budget(layout.allocator, share, remaining)
        layout.raw_world_contours[module] = build_raw_contours(
            layout.allocator, layout.world_affine_uv[module], baselines[module]["example"]/"Data",
            visible[module], map_name=MAP_NAMES[module], budget=budget)
        contours = layout.raw_world_contours[module]
        used = sum(len(blob) for _, _, blob in contours.regions)
        print(f"GSU ROM contours {MAP_NAMES[module]}: {contours.face_count} faces, {used}/{budget} bytes", flush=True)
        remaining -= share
    for ai_module, ai_size in ((e1m1, AI_BLOCK_BYTES - 128), (e1m2_idx, E1M2_AI_BLOCK_BYTES)):
        ai_blocks = Span(ai_module, AI_BLOCK_SEGMENT, 0, 0, bytes(ai_size))
        offset = layout.allocator.allocate_cpu(ai_size, ai_blocks.key, alignment=16)
        layout.spans[ai_blocks.key] = ai_blocks
        layout.placements[ai_blocks.key] = Placement(offset, ai_size, "cpu")
    if clear_geometry:
        clear_geometry += place_walk_impact_halfspace(layout, e1m1, e1m1_data)
    div_offset = layout.allocator.allocate_cpu(
        POINT_ALIGNED_DIVIDE_BYTES, ("shared", POINT_ALIGNED_DIVIDE_SEGMENT), alignment=16
    )
    for div_module in (e1m1, MAP_NAMES.index("e1m2")):
        div_span = Span(div_module, POINT_ALIGNED_DIVIDE_SEGMENT, 0, 0, bytes(POINT_ALIGNED_DIVIDE_BYTES))
        layout.spans[div_span.key] = div_span
        layout.placements[div_span.key] = Placement(div_offset, POINT_ALIGNED_DIVIDE_BYTES, "cpu")
    shot_compiled_binding = place_walk_and_shot_compiled(layout, e1m1, e1m1_data, include_shot=False)
    wp_span = Span(e1m2_idx, "BSP_CPU_WORLD_PREFETCH", 0, 0, bytes(2048))
    wp_off = layout.allocator.allocate_cpu(2048, wp_span.key, alignment=16)
    layout.spans[wp_span.key], layout.placements[wp_span.key] = wp_span, Placement(wp_off, 2048, "cpu")
    shot_compiled_binding += place_e1m2_walk_and_shot_compiled(layout, e1m2_idx, data[e1m2_idx])
    ap_span = Span(e1m2_idx, "BSP_CPU_ALIAS_PREFETCH", 0, 0, bytes(1424))
    ap_off = layout.allocator.allocate_cpu(1424, ap_span.key, alignment=16)
    layout.spans[ap_span.key], layout.placements[ap_span.key] = ap_span, Placement(ap_off, 1424, "cpu")
    if fx3_mover_tail:
        place_fx3_mover_tail(layout, e1m1, reserved_mover_tail)
    for wide_module in (e1m1, e1m2_idx):
        wide_span = Span(wide_module, POINT_WIDE_CACHE_SEGMENT, 0, 0, bytes(POINT_WIDE_CACHE_BYTES))
        wide_offset = layout.allocator.allocate_cpu(POINT_WIDE_CACHE_BYTES, wide_span.key, alignment=16)
        layout.spans[wide_span.key] = wide_span
        layout.placements[wide_span.key] = Placement(wide_offset, POINT_WIDE_CACHE_BYTES, "cpu")
    shot_compiled_binding += place_e1m1_shot_compiled(layout, e1m1, e1m1_data)
    cpu_capacity = layout.allocator.capacity_diagnostic(
        low=GSU_ROM_BYTES, high=ROM_BYTES, alignment=16, bank_bytes=0x10000)
    if layout_only is not None:
        report = dict(passed=True, schema="quake-playable-rom-layout-v1",
            placements=layout.summary(), cpuCapacity=cpu_capacity,
            reservations=[dict(offset=start, end=end, bytes=end - start, owner=owner)
                          for start, end, owner in layout.allocator.intervals],
            elapsedSeconds=round(time.monotonic() - started, 3))
        _json(layout_only, report)
        return report
    stream_cursor = max((p.offset + p.size for p in layout.placements.values()
                         if p.storage == "msu"), default=ROM_BYTES)
    if obj:
        # Keep intermission-only code out of the compiled collision banks.
        for module, name in enumerate(MAP_NAMES):
            if name in ("e1m1", "e1m2", "e1m4"):
                span = Span(module, "BSP_CPU_PANEL", 0, 0, bytes(1024))
                layout.spans[span.key] = span
                layout.placements[span.key] = Placement(stream_cursor, len(span.payload), "msu")
                stream_cursor += len(span.payload)
    layout.sprite_tails = {}
    for module, tail in sprite_tails.items():
        layout.sprite_tails[module] = (stream_cursor, tail)
        stream_cursor += len(tail)
    layout.castle_poses = {e1m2_idx: (castle_poses, stream_cursor)}
    stream_cursor += len(castle_poses.pixels)
    layout.visibility_streams = {}
    for module, plan in visibility_plans.items():
        # Contour selection above consumes the dense guarded face bits.
        if module in visible:
            plan = visible[module].as_sparse(data[module])
        layout.visibility_streams[module] = (plan, stream_cursor)
        stream_cursor += len(plan.payload)
    if obj:
        from snes_tooling.quake.quake_native_panel import native_panel
        intermission, panel_chr = native_panel(PakArchive(pak), obj[0],
            [p for natural, textureless, _ in display_palettes for p in (natural, textureless)])
        layout.panel_chr = (panel_chr, stream_cursor)
        stream_cursor += len(panel_chr) // 2
    else:
        from snes_tooling.quake.quake_intermission import planar_stream
        intermission = planar_stream(PakArchive(pak), bytes(range(256)))
    layout.intermission = {
        module: (intermission, stream_cursor)
        for module, name in enumerate(MAP_NAMES) if name in ("e1m1", "e1m2", "e1m4")
    }
    stream_cursor += len(intermission)
    if hasattr(layout, "status_hud"):
        hud_graphics = layout.status_hud[0].graphics
        if len(hud_graphics) % 2:
            raise ValueError("Status HUD graphics must occupy whole MSU archive pairs")
        layout.status_hud_chr = (hud_graphics, stream_cursor)
        stream_cursor += len(hud_graphics) // 2
    if hasattr(layout, "pickup_font_data"):
        pf_graphics = layout.pickup_font_data
        if len(pf_graphics) % 2:
            raise ValueError("Pickup font graphics must occupy whole MSU archive pairs")
        layout.pickup_font_chr = (pf_graphics, stream_cursor)
        stream_cursor += len(pf_graphics) // 2
    if hasattr(layout, "runtime_menu_font"):
        mf_graphics = layout.runtime_menu_font[0] + layout.runtime_menu_font[1]
        if len(mf_graphics) % 2:
            raise ValueError("Runtime menu font graphics must occupy whole MSU archive pairs")
        layout.menu_font_chr = (mf_graphics, stream_cursor)
        stream_cursor += len(mf_graphics) // 2
    if obj:
        # Reserve a physical byte span in the otherwise paired archive. CHR
        # DMA reads it sequentially from the fixed MSU-1 data register.
        graphics = obj[2]
        if len(graphics) % 2:
            raise ValueError("OBJ graphics must occupy whole MSU archive pairs")
        layout.weapon_obj_chr = (graphics, stream_cursor)
        stream_cursor += len(graphics)//2
    raw_colormap = (data[0] / "QuakeBSPLightmapColormap.bin").read_bytes()
    if len(raw_colormap) != 16384 or any((d / "QuakeBSPLightmapColormap.bin").read_bytes() != raw_colormap for d in data[1:]):
        raise ValueError("playable maps disagree on the shared 16 KiB lightmap colormap")
    colormap_stream = permute_colormap(raw_colormap, obj[0]) if obj else raw_colormap
    layout.lightmap_colormap_stream = (colormap_stream, stream_cursor)
    stream_cursor += len(colormap_stream)
    layout.map_sound_streams = {}
    map_sound_seen = {}
    map_sound_binding = b""
    for module, payload in sorted(map_sound_payloads.items()):
        if payload not in map_sound_seen:
            map_sound_seen[payload] = stream_cursor
            stream_cursor += len(payload)
        sound_offset = map_sound_seen[payload]
        layout.map_sound_streams[module] = (payload, sound_offset)
        map_sound_binding += sound_offset.to_bytes(4, "little") + payload
    layout.weapon_sound_streams = {}
    weapon_sound_seen = {}
    weapon_sound_binding = b""
    for module, payload in sorted(weapon_sound_payloads.items()):
        if payload not in weapon_sound_seen:
            weapon_sound_seen[payload] = stream_cursor
            stream_cursor += len(payload)
        ws_offset = weapon_sound_seen[payload]
        layout.weapon_sound_streams[module] = (payload, ws_offset)
        weapon_sound_binding += ws_offset.to_bytes(4, "little") + payload
    layout.fine_support_offsets = {e1m1: stream_cursor}
    stream_cursor += len(layout.fine_support[0])
    layout.face_colors[e1m1], colors = lights.color_tables(layout.face_colors[e1m1])
    layout.switchable_lights = {e1m1: (lights, colors, stream_cursor)}
    stream_cursor += len(colors) + len(lights.payload) + lights.repair_bytes
    layout.castle_lights = {e1m2_idx: (castle_lights, stream_cursor)}
    stream_cursor += castle_lights.repair_bytes
    layout.sparse_initial_streams = {}
    layout.roster_initial_streams = {}
    initial_binding = b""
    for sparse_mod, packed in sorted(layout.sparse_initial_payloads.items()):
        layout.sparse_initial_streams[sparse_mod] = (stream_cursor, packed)
        initial_binding += sparse_mod.to_bytes(2, "little") + stream_cursor.to_bytes(4, "little") + packed
        stream_cursor += len(packed)
    for roster_mod, roster_blob in sorted(layout.roster_initial_payloads.items()):
        layout.roster_initial_streams[roster_mod] = (stream_cursor, roster_blob)
        initial_binding += b"R" + roster_mod.to_bytes(2, "little") + stream_cursor.to_bytes(4, "little") + roster_blob
        stream_cursor += len(roster_blob)
    layout.e1m4_initial_stream = layout.sparse_initial_streams[MAP_NAMES.index("e1m4")]
    start = MAP_NAMES.index("start")
    start_audio = b"".join((data[start] / f"QuakeBSPStart{sound}.brr").read_bytes() for sound in ("Water", "Wind"))
    layout.start_leaf_audio = (stream_cursor, start_audio)
    stream_cursor += len(start_audio)
    # Keep packed source carriers intact for reference recovery. Append the
    # checked transfer images after the last resource addressed by the ROM.
    layout.expanded_lightmaps = {}
    lightmap_binding = bytearray()
    for module, plan in sorted(lightmap_plans.items()):
        for index, chunk in enumerate(plan.expanded()):
            if chunk:
                layout.expanded_lightmaps[module, index] = (stream_cursor, chunk)
                lightmap_binding.extend(stream_cursor.to_bytes(4, "little"))
                lightmap_binding.extend(chunk)
                stream_cursor += len(chunk)
    _json(output/"layout.json", layout.summary())
    asset_deduplication = layout.deduplication_summary()
    asset_deduplication["gsuCapacity"] = layout.allocator.capacity_diagnostic(
        low=layout.cpu_module_count*HALFBANK, high=GSU_ROM_BYTES, alignment=16)
    asset_deduplication["cpuCapacity"] = cpu_capacity
    _json(output/"asset-deduplication.json", asset_deduplication)
    from snes_tooling.quake.quake_e1m1_ambient import build_ambient_bank
    layout.industrial_audio = build_ambient_bank(PakArchive(pak))
    e1m1_wf_binding = layout.e1m1_walk_floor[1] if getattr(layout, "e1m1_walk_floor", None) else b""
    fine_binding = layout.fine_support_offsets[e1m1].to_bytes(4, "little") + layout.fine_support[0] + band + e1m1_wf_binding
    colormap_binding = layout.lightmap_colormap_stream[1].to_bytes(4, "little") + layout.lightmap_colormap_stream[0]
    audio_binding = layout.start_leaf_audio[0].to_bytes(4, "little") + start_audio
    menu_font_binding = (
        layout.menu_font_chr[1].to_bytes(4, "little") + layout.menu_font_chr[0]
        if hasattr(layout, "menu_font_chr")
        else b""
    )
    binding = package_binding(workspace, baselines,
        hud.payload + layout.industrial_audio.payload + fine_binding + colormap_binding + map_sound_binding + weapon_sound_binding + shot_compiled_binding + initial_binding + audio_binding + menu_font_binding + clear_geometry + castle_lights.cartridge + castle_poses.binding() + lightmap_binding,
        b"OBJ\0"+weapon_payload+b"".join(layout.weapon_obj_payloads)+layout.pickup_blend+obj[2]
        if obj else weapon_payload, tape_boot=tape_boot)
    with ThreadPoolExecutor(max_workers=len(MAPS)) as executor:
        tasks = [executor.submit(build_module, workspace, output, module, baselines[module],
                                 layout, binding, libsfx, weapon, tape_boot=tape_boot) for module in range(len(MAPS))]
        modules = _map_results(tasks, "module")
    segment_files = {key: value for row in modules for key, value in row["segment_files"].items()}
    rom, sidecar, result = compose(layout, [row["rom"] for row in modules],
        [row["symbols"] for row in modules], segment_files, binding, tape_boot=tape_boot)
    rom_path = output/"quake-playable.sfc"
    rom_path.write_bytes(rom)
    rom_path.with_suffix(".msu").write_bytes(sidecar)
    from snes_tooling.quake.quakec_powerups import write_artifact_tracks
    result["audioTracks"] = write_artifact_tracks(PakArchive(pak), rom_path)
    for i, row in enumerate(modules):
        for suffix in (".cpu.sym", ".dnfo", ".dmap"):
            source = row["rom"].with_suffix(suffix)
            if source.is_file():
                shutil.copyfile(source, output/f"quake-playable.{MAPS[i][0]}{suffix}")
                if MAPS[i][0] == result["defaultMap"]:
                    shutil.copyfile(source, rom_path.with_suffix(suffix))
    result.update(passed=True, rendererTelemetry=renderer_telemetry, rom=str(rom_path), sidecar=str(rom_path.with_suffix(".msu")),
        assetDeduplication=asset_deduplication,
        maps=[dict(map=MAPS[i][0], data=str(row["example"]/"Data"),
                   sourceData=str(baselines[i]["example"]/"Data"),
                   sourceAssets=source_asset_records(baselines[i]["example"]/"Data"),
                   symbols=str(row["symbols"]),
                   debug=str(row["rom"].with_suffix(".dnfo"))) for i, row in enumerate(modules)],
        elapsedSeconds=round(time.monotonic()-started, 3))
    _json(output/"quake-playable-build.json", result)
    return result


def build_scheduled(**options):
    from snes_tooling.quake.quake_playable_launch import run_scheduled

    root = _resolve_workspace(options.get("worktree")).root
    local = root.resolve() == Path(__file__).resolve().parents[3]
    return run_scheduled(build, options, local=local)


def main(argv=None):
    started = time.monotonic()
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--json", action="store_true", help="print the playable package report")
    parser.add_argument("--worktree", type=Path, default=None,
                        help="target checkout root (defaults to SNES_WORKSPACE or the checkout owning this script)")
    parser.add_argument("--libsfx", type=Path)
    parser.add_argument("--reuse-assets", action="store_true")
    parser.add_argument("--require-current-source", action="store_true",
                        help="for stock rounds, rebuild reused variants from other commits or dirty sources")
    parser.add_argument("--renderer-telemetry", action="store_true",
                        help="include diagnostic renderer snapshots and counters in out/snes_quake/playable-dev")
    parser.add_argument("--tape-boot", type=Path, metavar="TAPE",
                        help="cold boot a recorded video tape's map, difficulty and Always Run settings")
    parser.add_argument("--weapon-obj", action=argparse.BooleanOptionalAction, default=True,
                        help="use native hardware sprites for all playable weapons (default: enabled)")
    parser.add_argument("--allow-dirty", action="store_true")
    parser.add_argument(
        "--allow-cross-worktree-script",
        action="store_true",
        help="allow invoking this script against a --worktree at a different Git HEAD",
    )
    parser.add_argument("--fx3-mover-tail", action=argparse.BooleanOptionalAction, default=True,
                        help="offload the E1M1 mover tail to FX3 when the stopped lease is available")
    stage = parser.add_mutually_exclusive_group()
    stage.add_argument("--sources-only", action="store_true", help="qualify the registered source modules before packaging")
    stage.add_argument("--layout-only", type=Path, metavar="REPORT",
                       help="write ROM placements and reservations without linking playable modules")
    stage.add_argument("--cpu-assembly-only", type=Path, metavar="REPORT",
                       help="assemble the five playable CPU sources before linking")
    args = parser.parse_args(argv)
    try:
        from contextlib import redirect_stdout
        options = vars(args).copy()
        as_json = options.pop("json")
        with redirect_stdout(sys.stderr if as_json else sys.stdout):
            result = build_scheduled(**options)
    except (OSError, ValueError, RuntimeError, subprocess.SubprocessError) as error:
        print(f"Playable build failed: {error}; elapsed={time.monotonic()-started:.3f}s", file=sys.stderr)
        return 1
    report = args.cpu_assembly_only or args.layout_only or playable_output(
        _resolve_workspace(args.worktree), args.renderer_telemetry)
    print(json.dumps(result, indent=2) if as_json else f"Playable build passed; report={report}; elapsed={result['elapsedSeconds']:.3f}s")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
