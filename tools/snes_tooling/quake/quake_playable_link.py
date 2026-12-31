"""Staging bridge from LevelLayout placements to independent ld65 modules.

All preparation functions are pure with respect to the staged example: they
return derived files for the owning build command to publish. Each non-CPU
segment gets one explicit MEMORY region and one binary output; native 128 ROM
fill regions remain in place, retaining the ordinary four-MiB linker output.
The first 32 KiB of each linked output retain the CPU halfbank file offsets.
The packager copies only the windows reserved for CPU code and metadata.
"""
from __future__ import annotations

from dataclasses import dataclass
import json
from pathlib import Path
import re
from struct import Struct
import time

from snes_tooling.quake.quake_bsp_brush_assets import VISUAL_TEXTURE_RECORD, decode_runtime_sections
from snes_tooling.quake.quake_linked_ai_blocks import (
    SEGMENT as AI_BLOCK_SEGMENT, linked_ai_blocks, linked_range_bodies, prove_squared_range, prove_visible_tail,
    castle_range_entry, prove_castle_range, render_ai_blocks, render_castle_range, statement_code as ai_statement_code,
)
from snes_tooling.quake.quake_linked_ai_cfg import MIN_RESERVATION as AI_CFG_RESERVATION, prove_regions, render_regions
from snes_tooling.quake.quake_linked_local_frames import elide_nonrecursive_quakec_locals
from snes_tooling.quake.quake_linked_vector_blocks import (
    prove_vector_block_dead_temps,
    prove_vector_blocks,
    render_vector_blocks,
)
from snes_tooling.quake.quake_native_panel import PANEL_Y_OFFSET
from snes_tooling.quake.quake_playable_layout import (
    HALFBANK, STOCK_QUAKEC_PROGRAM, WORLD_LIGHTMAP_SAMPLES,
    LevelLayout, cpu_address, gsu_address, link_address,
)
from snes_tooling.quake.quake_playable_maps import MAP_NAMES, native_constants
from snes_tooling.quake.quake_playable_world_lightmap import compact_stream_directory
from snes_tooling.quake.quake_playable_sprite_stream import pixel_mapper, stream_files
from snes_tooling.quake.quake_playable_materials import declare_material_segments, derived_material_files, MATERIAL
from snes_tooling.quake.quake_playable_alias_budget import compact_empty_alias_files, compact_start_ambient_files
from snes_tooling.quake.quake_playable_structural_budget import compact_brush_structure_files
from snes_tooling.quake.quake_playable_relocation import (
    AXIAL_BOUND_MAPS, WORLD_FACE_PLANES_FILE, WORLD_NODES_FILE, WORLD_PLANES_FILE,
    compact_face_planes, inline_axial_face_flags, inline_axial_node_planes,
    integer_definitions, patch_include_values, relocate_data,
)

CPU_BANK_SEGMENTS = frozenset(('CODE', 'RODATA', 'LIBSFX', 'LIBSFX_PKG',
    'GSU_ALIAS_MASK_ROM_CODE', 'F3_GSU_ALIAS_MASK_ROM_CODE',
    'HEADER', 'VECTORS', 'NULL'))
RUN_AREAS = {'BSP_QUAKEC': 'QCCPU', 'BSP_WALK_HULL': 'WALKCPU', 'BSP_SHOT_HULL': 'SHOTCPU'}
SEGMENT_LINE = re.compile(r'^(?P<indent>[ \t]*)(?P<name>\w+):(?P<attrs>[^;\r\n]+);(?P<tail>[^\r\n]*)$', re.M)
INTEGER = r'(\$[A-Fa-f0-9]+|[0-9]+)'


def _number(literal):
    return int(literal[1:], 16) if literal.startswith('$') else int(literal)


def _attribute(attrs, name):
    match = re.search(r'\b'+re.escape(name)+r'\s*=\s*([^,;]+)', attrs)
    return match[1].strip() if match else None


def _replace_attribute(attrs, name, value):
    pattern = re.compile(r'(\b'+re.escape(name)+r'\s*=\s*)([^,;]+)')
    if len(pattern.findall(attrs)) != 1:
        raise ValueError(f'expected one {name} attribute')
    return pattern.sub(lambda match: match[1]+value, attrs)


def _section(text, label):
    match = re.search(r'(?m)^'+re.escape(label)+r'\s*\{', text)
    if not match:
        raise ValueError(f'missing linker {label} block')
    close = text.find('}', match.end())
    if close < 0 or '{' in text[match.end():close]:
        raise ValueError(f'unsupported nested/incomplete linker {label} block')
    return match.end(), close


def _entries(text, label):
    begin, end = _section(text, label)
    rows = list(SEGMENT_LINE.finditer(text, begin, end))
    result = {m['name']: m for m in rows}
    if len(result) != len(rows):
        raise ValueError(f'duplicate linker {label} entry')
    return result


def require_segment_declarations(template, names):
    segments = _entries(template, 'SEGMENTS')
    missing = sorted(name for name in names if name not in segments)
    if missing:
        raise ValueError(f"no linker segment declaration for {', '.join(missing)}")


def _placement(layout, module, name):
    try:
        return layout.placements[module, name]
    except KeyError as error:
        raise ValueError(f'map {module} is missing placement {name}') from error


def _gsu(layout, module, name):
    placement = _placement(layout, module, name)
    if placement.storage != 'gsu':
        raise ValueError(f'{name} is sampled by GSU but was allocated to {placement.storage}')
    return gsu_address(placement.offset)


def rewrite_linker_configuration(template: str, layout: LevelLayout, module: int,
                                 bins_directory: Path) -> tuple[str, dict[str, Path]]:
    """Bind segments to exact linker addresses; retain load/run distinctions."""
    if module not in range(len(MAP_NAMES)):
        raise ValueError('playable module ID is not registered')
    newline = '\r\n' if '\r\n' in template else '\n'
    memory = _entries(template, 'MEMORY')
    segments = _entries(template, 'SEGMENTS')
    placements = {name: p for (m, name), p in layout.placements.items() if m == module}
    additions, paths, replacements = [], {}, []
    for name, placement in sorted(placements.items()):
        if name in CPU_BANK_SEGMENTS:
            if name in segments and _attribute(segments[name]['attrs'], 'load') != 'ROM0':
                raise ValueError(f'{name} must remain in the module CPU bank')
            continue
        if name not in segments:
            raise ValueError(f'no linker segment declaration for {name}')
        entry = segments[name]
        attrs = entry['attrs']
        for field in ('align_load', 'align'):
            literal = _attribute(attrs, field)
            if literal is not None:
                if not re.fullmatch(INTEGER, literal):
                    raise ValueError(f'{name} uses an unsupported {field} expression')
                alignment = _number(literal)
                if alignment < 1 or placement.link % alignment:
                    raise ValueError(f'{name} placement {placement.link:06X} violates {field}={literal}')
        area = 'P_'+name
        path = (Path(bins_directory)/f'{name}.bin').resolve()
        if any(character in str(path) for character in ('"', '\n', '\r')):
            raise ValueError('linker binary path contains unsupported characters')
        additions.append(f'    {area}: start = ${placement.link:06X}, size = ${placement.size:X}, '
                         f'file = "{path.as_posix()}", fill = yes, fillval = $FF, define = yes;')
        attrs = _replace_attribute(attrs, 'load', area)
        # Explicit native starts (e.g. composed directory $82D000) retain an
        # exact start contract at their assigned new location.
        if _attribute(attrs, 'start') is not None:
            attrs = _replace_attribute(attrs, 'start', f'${placement.link:06X}')
        replacements.append((entry.start(), entry.end(),
            entry['indent']+name+':'+attrs+';'+entry['tail']))
        paths[name] = path
        if name in RUN_AREAS:
            run_name = RUN_AREAS[name]
            if _attribute(entry['attrs'], 'run') != run_name or run_name not in memory:
                raise ValueError(f'{name} lost its expected {run_name} run area')
            run = memory[run_name]
            attrs = _replace_attribute(run['attrs'], 'start', f'${placement.cpu:06X}')
            attrs = _replace_attribute(attrs, 'size', f'${placement.size:X}')
            replacements.append((run.start(), run.end(),
                run['indent']+run_name+':'+attrs+';'+run['tail']))
    if 'ROM0' not in memory:
        raise ValueError('native linker configuration has no ROM0')
    rom0 = memory['ROM0']
    base = 0x808000+module*0x10000
    attrs = _replace_attribute(rom0['attrs'], 'start', f'${base:06X}')
    reserved = layout.cpu_module_ranges(module)
    remainder = ''
    if len(reserved) == 2:
        code_end, metadata_start = reserved[0][1], reserved[1][0]
        attrs = _replace_attribute(attrs, 'size', f'${code_end:X}')
        # Output fill preserves the original file offsets, but no CPU segment
        # can be linked into the window now allocated to cartridge data.
        remainder = (f'{newline}    ROM0_GAP: start = ${base+code_end:06X}, '
                     f'size = ${metadata_start-code_end:X}, fill = yes, fillval = $FF;'
                     f'{newline}    ROM0_META: start = ${base+metadata_start:06X}, '
                     f'size = ${HALFBANK-metadata_start:X}, fill = yes, fillval = $FF;')
    replacements.append((rom0.start(), rom0.end(), rom0['indent']+'ROM0:'+attrs+';'+rom0['tail']+remainder))
    for name in ('HEADER', 'VECTORS'):
        entry = segments[name]
        old = _attribute(entry['attrs'], 'start')
        if old is None or not re.fullmatch(INTEGER, old):
            raise ValueError(f'{name} must have an explicit native start')
        value = _number(old)
        if value >> 16 != 0x80:
            raise ValueError(f'{name} is not based in native bank 80')
        attrs = _replace_attribute(entry['attrs'], 'start', f'${value+module*0x10000:06X}')
        if len(reserved) == 2:
            attrs = _replace_attribute(attrs, 'load', 'ROM0_META')
        replacements.append((entry.start(), entry.end(), entry['indent']+name+':'+attrs+';'+entry['tail']))
    for begin, end, replacement in sorted(replacements, reverse=True):
        template = template[:begin]+replacement+template[end:]
    _, memory_end = _section(template, 'MEMORY')
    template = template[:memory_end]+newline+newline.join(additions)+newline+template[memory_end:]
    return template, paths


def cpu_pointer_mapper(layout: LevelLayout, module: int):
    """Map old CPU/linker ROM mirrors to the new canonical CPU mirror."""
    def pointer(address):
        bank, word = address >> 16, address & 65535
        if 0x80 <= bank < 0xC0 and word >= 0x8000:
            offset = (bank-0x80)*HALFBANK+word-0x8000
        elif 0x60 <= bank < 0x70:
            offset = 0x200000+address-0x600000
        elif 0xC0 <= bank < 0xD0:
            offset = 0x300000+address-0xC00000
        elif 0xF0 <= bank <= 0xFF:
            offset = address-0xC00000
        else:
            raise ValueError(f'unsupported original CPU ROM mirror {address:06X}')
        spans = [s for s in layout.spans.values() if s.module == module
                 and s.original_offset <= offset < s.original_offset+len(s.payload)]
        if len(spans) != 1:
            raise ValueError(f'unresolved original CPU pointer {address:06X}')
        span = spans[0]
        placement = _placement(layout, module, span.name)
        return placement.cpu+offset-span.original_offset
    return pointer


def pickup_cells(scene, gameplay):
    """Conservative XY masks for the three static pickup scans in ShellPickups.s."""
    def cells(prefix, axis):
        origin = scene[f"BSP_WORLD_ORIGIN_{axis}"] * 16
        lo = gameplay[f"{prefix}_{axis}_MIN"] - origin
        hi = gameplay[f"{prefix}_{axis}_MAX"] - origin
        if not 0 <= hi - lo < 65535:
            raise ValueError(f"{prefix} has invalid pickup bounds")
        return [i & 15 for i in range(lo // 4096, hi // 4096 + 1)]

    table = bytearray(257)  # Final byte pads a 16-bit read at index 255.
    # E1M1 includes the weapon as row zero. E1M2 prefixes a dummy slot in assembly.
    nails = (range(gameplay["QC_E1M2_NAIL_COUNT"]) if "QC_E1M2_NAIL_COUNT" in gameplay
             else range(gameplay["QC_NAIL_COUNT"] + 1))
    groups = (("QC_SHELL", range(gameplay["QC_SHELL_COUNT"])),
              ("QC_HEALTH", range(gameplay["QC_HEALTH_COUNT"])), ("QC_NAIL_PICKUP", nails))
    for bit, (kind, indices) in enumerate(groups):
        for i in indices:
            prefix = f"{kind}_{i}"
            for x in cells(prefix, "X"):
                for y in cells(prefix, "Y"):
                    table[x * 16 + y] |= 1 << bit
    return bytes(table)


def world_address_bindings(layout: LevelLayout, module: int) -> dict[str, int]:
    values = {'BSP_PROJECTION_RECIPROCAL_ROM_BANK': _gsu(layout, module, 'BSPDATA')[0]}
    for stem, name in (
        ('WORLD_VERTICES', 'BSP_WORLD_VERTICES'), ('WORLD_FACES', 'BSP_WORLD_FACES'),
        ('WORLD_FACE_PLANES', 'BSP_WORLD_FACE_PLANES'), ('WORLD_NODES', 'BSP_WORLD_NODES'),
        ('WORLD_PLANES', 'BSP_WORLD_PLANES'), ('WORLD_NODE_PARENTS', 'BSP_WORLD_NODE_PARENTS'),
        ('WORLD_SHADING', 'BSP_WORLD_SHADING'),
    ):
        if name == 'BSP_WORLD_SHADING' and (module, name) not in layout.placements:
            continue
        bank, address = _gsu(layout, module, name)
        values[stem+'_ROM_BANK'], values[stem+'_ROM_ADDRESS'] = bank, address
    b0, a0 = _gsu(layout, module, 'BSP_WORLD_INDICES_0')
    b1, a1 = _gsu(layout, module, 'BSP_WORLD_INDICES_1')
    if a0 != a1:
        raise ValueError('world index chunks require one common address base')
    values.update(WORLD_INDICES0_ROM_BANK=b0, WORLD_INDICES1_ROM_BANK=b1, WORLD_INDICES_ROM_ADDRESS=a0)
    bank, address = _gsu(layout, module, 'BSP_WORLD_FACE_OWNERS')
    values.update(WORLD_FACE_OWNERS_ROM_BANK=bank, BSP_WORLD_FACE_OWNERS_ROM_ADDRESS=address)
    for prefix, first_key, base_key in (
        ('BSP_WORLD_TEXCOORD_', 'WORLD_TEXCOORD_FIRST_ROM_BANK', 'WORLD_TEXCOORD_ROM_ADDRESS'),
        ('BSP_WORLD_TEXTURE_', 'BSP_WORLD_TEXTURE_FIRST_GSU_ROM_BANK', None),
        ('BSP_DIVIDE_Q12_RECIPROCAL_', 'GSU_DIVIDE_Q12_RECIPROCAL_FIRST_ROM_BANK', None),
    ):
        chunks = sorted((int(match[1]), name) for (m, name) in layout.placements
            if m == module and (match := re.fullmatch(re.escape(prefix)+r'(\d+)', name)))
        if prefix == "BSP_WORLD_TEXCOORD_" and module in getattr(layout, "world_coordinate_modules", ()):
            continue
        if not chunks and prefix == "BSP_WORLD_TEXTURE_" and any(
                m == module and name.startswith(MATERIAL) for m, name in layout.placements):
            continue
        first = _gsu(layout, module, chunks[0][1])
        for index, name in chunks:
            if _gsu(layout, module, name) != (first[0]+index, first[1]) or first[0]+index >= 64 or first[1] != 0x8000:
                raise ValueError(f'{prefix} readers require consecutive classic banks at $8000')
        values[first_key] = first[0]
        if base_key:
            values[base_key] = first[1]
    head = _placement(layout, module, 'BSP_WORLD_LIGHTMAP_DIRECTORY')
    head_bank, head_address = _gsu(layout, module, 'BSP_WORLD_LIGHTMAP_DIRECTORY')
    tail = layout.placements.get((module, 'BSP_WORLD_LIGHTMAP_DIRECTORY_TAIL'))
    if tail is not None:
        tail_bank, tail_address = _gsu(layout, module, 'BSP_WORLD_LIGHTMAP_DIRECTORY_TAIL')
        if (tail_bank != head_bank or tail_address != head_address+head.size
                or tail_address+tail.size > 65536):
            raise ValueError('split lightmap directory must remain contiguous inside one GSU 64KiB bank')
    return values


def linker_load_bindings(template: str, layout: LevelLayout, module: int) -> dict[str, int]:
    memory = _entries(template, 'MEMORY')
    values = {}
    for name, entry in _entries(template, 'SEGMENTS').items():
        load = _attribute(entry['attrs'], 'load')
        if not load or not re.fullmatch(r'ROM\d+', load):
            continue
        placement = layout.placements.get((module, name))
        if placement is not None:
            address = placement.link
        else:
            # Zero-size/optional source segments retain their native area.
            literal = _attribute(entry['attrs'], 'start') or _attribute(memory[load]['attrs'], 'start')
            if literal is None or not re.fullmatch(INTEGER, literal):
                raise ValueError(f'cannot establish empty segment contract for {name}')
            address = _number(literal)
        values['BSP_ROM_LOAD_'+name] = address
        values['BSP_ROM_LOAD_BANK_'+name] = address >> 16
    return values


def brush_stream_bindings(layout: LevelLayout, module: int, fields: dict[str, int]):
    values = {}
    first = fields['BSP_BRUSH_FRAGMENT_FIRST_BANK']
    for kind in ('DESCRIPTORS', 'VERTICES'):
        index = fields['BSP_BRUSH_FRAGMENT_'+kind+'_FIRST_BANK']-first
        if index < 0:
            raise ValueError('brush stream precedes its fragment family')
        _, address = _gsu(layout, module, f'BSP_BRUSH_FRAGMENTS_{index}')
        values['BSP_BRUSH_FRAGMENT_'+kind+'_ROM_ADDRESS'] = address
    return values


def _replace_scalar(text, name, value):
    # Explicitly named generated expressions may be folded to the derived value.
    pattern = re.compile(r'^([ \t]*'+re.escape(name)+r'[ \t]*=[ \t]*)[^;\r\n]+([ \t]*(?:;[^\r\n]*)?\r?)$', re.M)
    if len(pattern.findall(text)) != 1:
        raise ValueError(f'expected one generated assignment for {name}')
    return pattern.sub(lambda match: match[1]+f'${value:X}'+match[2], text)


def _extra_include(text, mapper, cpu_mapper):
    fields = integer_definitions(text)
    for stem in ('BSP_SKY_PHASE', 'BSP_TURBULENCE_PHASE'):
        bank_name, address_name = stem+'_GSU_ROM_BANK', stem+'_GSU_ROM_ADDRESS'
        if bank_name not in fields:
            continue
        bank, address = mapper(fields[bank_name], fields[address_name])
        updates = {bank_name: bank, address_name: address}
        end_name = stem+'_GSU_ROM_END_ADDRESS'
        if end_name in fields:
            end = address+fields[end_name]-fields[address_name]
            if not 0 <= end <= 65536:
                raise ValueError(f'{stem} table crosses its mapped GSU bank')
            updates[end_name] = end
        cpu_name = stem+'_CPU_ROM_ADDRESS'
        if cpu_name in fields:
            updates[cpu_name] = cpu_mapper(fields[cpu_name])
        text = patch_include_values(text, updates)
    return text


def relocate_phase_assertions(text, *, start, sky_bytes, turbulence_bytes, table_bytes):
    """Keep generated phase label assertions bound to the linked segment."""
    labels = {'QuakeBSPSkyPhases': start, 'QuakeBSPSkyPhasesEnd': start+sky_bytes,
              'QuakeBSPTurbulencePhases': start+sky_bytes,
              'QuakeBSPTurbulenceTableEnd': start+sky_bytes+turbulence_bytes+table_bytes}
    def replace(match):
        return match[1]+f'${labels[match[2]]:06X}'
    pattern = re.compile(r'(\.assert (QuakeBSPSkyPhases(?:End)?|QuakeBSPTurbulencePhases|QuakeBSPTurbulenceTableEnd) = )\$[0-9A-Fa-f]+')
    result, count = pattern.subn(replace, text)
    if count != 2:
        raise ValueError('expected two generated phase address assertions')
    return result


@dataclass(frozen=True)
class ModulePreparation:
    files: dict[str, bytes]
    segment_files: dict[str, Path]
    report: dict


def remaining_address_contracts(example: Path) -> list[dict]:
    """List owned-source location assertions still requiring an explicit contract.

    These are diagnostics, never filtered from the assembler input. Capacity,
    overlap, width and size assertions remain authoritative during assembly.
    """
    requirements = []
    for relative in ('quake.s', 'quake/SkyRenderer.s', 'quake/TurbulenceRenderer.s'):
        path = Path(example)/relative
        if not path.is_file():
            continue
        for number, line in enumerate(path.read_text(encoding='utf-8').splitlines(), 1):
            stripped = line.strip()
            if not stripped.startswith('.assert '):
                continue
            fixed_load = re.search(r'__\w+_LOAD__\s*=\s*\$[A-Fa-f0-9]+', stripped)
            fixed_phase_bank = re.search(r'BSP_(?:SKY|TURBULENCE)_PHASE_GSU_ROM_BANK\s*=\s*\$', stripped)
            old_adjacency = any(phrase in stripped for phrase in (
                'Face-PVS directory must follow aligned PVS2',
                'configured demo track no longer follows face-PVS chunk 3',
                'Lightmap colormaps no longer follow demo timing'))
            if fixed_load or fixed_phase_bank or old_adjacency:
                requirements.append(dict(path=relative, line=number, assertion=stripped))
    return requirements


def compact_texture_files(example, layout, module, files):
    """Apply admitted prefix sizes after pointer relocation, without changing sources."""
    changes = []
    brush_sizes = {}
    for (owner,name), placement in sorted(layout.placements.items()):
        match = re.fullmatch(r'BSP_(WORLD|BRUSH)_TEXTURE_(\d+)',name)
        if owner != module or match is None or placement.size == HALFBANK:
            continue
        if not 0 < placement.size < HALFBANK:
            raise ValueError('compact texture allocation has an invalid extent')
        family,index = match.groups()
        filename = f"QuakeBSP{'World' if family == 'WORLD' else 'Brush'}TexturePixels{index}.bin"
        for prefix in ('Data/',):
            relative = prefix+filename
            path = example/relative
            if not path.is_file():
                continue
            blob = files.get(relative,path.read_bytes())
            if len(blob) != HALFBANK or blob[placement.size:] != b'\xff'*(HALFBANK-placement.size):
                raise ValueError('relocated texture tail no longer matches the admitted FF prefix: '+relative)
            files[relative] = blob[:placement.size]
            changes.append(dict(path=relative,originalBytes=len(blob),retainedBytes=placement.size))
        if family == 'BRUSH':
            brush_sizes[int(index)] = placement.size
    if brush_sizes:
        relative = 'quake/DynamicBrushAssets.s'
        text = (example/relative).read_text(encoding='utf-8')
        for index,size in sorted(brush_sizes.items()):
            old = f'__BSP_BRUSH_TEXTURE_{index}_SIZE__ = BSP_WORLD_ROM_BANK_BYTES'
            if text.count(old) != 1:
                raise ValueError('expected one complete brush texture size assertion')
            text = text.replace(old,f'__BSP_BRUSH_TEXTURE_{index}_SIZE__ = ${size:X}')
        if 3 in brush_sizes:
            old = 'BSP_WORLD_ROM_BANK_BYTES - BSP_BRUSH_LINKED_PVS_OFFSET - BSP_BRUSH_LINKED_PVS_BYTES'
            if text.count(old) != 1:
                raise ValueError('expected one brush-PVS trailing slice')
            text = text.replace(old,f'${brush_sizes[3]:X} - BSP_BRUSH_LINKED_PVS_OFFSET - BSP_BRUSH_LINKED_PVS_BYTES')
            text = text.replace('BSP_BRUSH_LINKED_PVS_OFFSET + BSP_BRUSH_LINKED_PVS_BYTES <= BSP_WORLD_ROM_BANK_BYTES',
                                f'BSP_BRUSH_LINKED_PVS_OFFSET + BSP_BRUSH_LINKED_PVS_BYTES <= ${brush_sizes[3]:X}')
        files[relative] = text.encode('utf-8')
    return changes


def playable_brush_override_masks(data: Path, brush: dict[str, int]) -> tuple[int | None, bytes | None]:
    """Return a 1-word slot mask when all overrides fit <16, else a per-slot face-mask table."""
    banks = ((data/f"QuakeBSPBrushRuntime{index}.bin").read_bytes()
             for index in range(brush["BSP_BRUSH_RUNTIME_BANK_COUNT"]))
    overrides = decode_runtime_sections(banks)["VTEX"]
    if len(overrides) != brush["BSP_BRUSH_VTEX_COUNT"] * VISUAL_TEXTURE_RECORD.size:
        raise ValueError("canonical brush override count disagrees with its include")
    if not overrides:
        return None, None
    by_slot: dict[int, int] = {}
    for slot, local_face, _ in VISUAL_TEXTURE_RECORD.iter_unpack(overrides):
        prev = by_slot.get(slot, 0)
        by_slot[slot] = 0xFF if local_face >= 8 else (prev | (1 << local_face))
    max_slot = max(by_slot)
    if max_slot < 16:
        return sum(1 << slot for slot in by_slot), None
    return None, bytes(by_slot.get(slot, 0) for slot in range(max_slot + 1))


def playable_brush_override_slot_mask(data: Path, brush: dict[str, int]) -> int | None:
    """Return exact slot membership when every override fits one word."""
    return playable_brush_override_masks(data, brush)[0]


def _writable_quakec_globals(records, descriptors, host_globals):
    # The three return words and eight argument vectors, plus host-published
    # globals, can change outside bytecode result and STORE instructions.
    writable = set(range(0, 64, 2))
    writable.update(host_globals)
    for entry, first, size, argc, _, *widths in descriptors:
        if entry < 0x8000:
            writable.update(range(first, first + max(size, sum(widths[:argc])), 2))
    result_ops = set(range(1, 31)) | {44, 46, 47, 48} | set(range(62, 69))
    result_ops.remove(16)              # Explicit trap.
    vectors = {3, 4, 7, 9, 25}
    for token, _, b, c in records:
        opcode = token // 2
        if opcode in result_ops:
            writable.update(range(c, c + (6 if opcode in vectors else 2), 2))
        if 31 <= opcode <= 36:
            writable.update(range(b, b + (6 if opcode == 32 else 2), 2))
    # A malformed or unaligned word destination can also touch its neighbor.
    return writable | {aligned for word in writable if word % 2 for aligned in (word - 1, word + 1)}


def _readonly_quakec_fields(records, globals_data, writable):
    fields = {}
    for index, (token, _, b, _) in enumerate(records):
        if not (48 <= token <= 60 and token % 2 == 0):
            continue
        if b in writable or b % 2 or b + 2 > len(globals_data):
            return {}                 # Keep the live-field handler on every record.
        (field,) = Struct('<H').unpack_from(globals_data, b)
        fields[index] = field
    return fields


def _linked_function_offsets(dense, indexed):
    if not indexed:
        return ()
    table_bytes = len(dense) // 8
    if len(indexed) < table_bytes:
        raise ValueError('indexed QuakeC function table is truncated')
    offsets = tuple(offset for offset, in Struct('<H').iter_unpack(indexed[:table_bytes]))
    if any(
            offset < table_bytes or (offset - table_bytes) % 16
            or indexed[offset:offset + 16] != dense[index * 16:index * 16 + 16]
            for index, offset in enumerate(offsets)):
        raise ValueError('indexed QuakeC offset does not bind its function descriptor')
    return offsets


_IFNOT_COMPARISONS = {
    **dict.fromkeys((10, 12, 13, 14), 'Equal'),
    **dict.fromkeys((15, 17, 18, 19), 'NotEqual'),
    20: 'LessEqual', 21: 'GreaterEqual', 22: 'Less', 23: 'Greater',
    **dict.fromkeys((44, 46, 47, 48), 'Not'),
    62: 'And', 63: 'Or',
}


def linked_builtin_descriptors(indexed: bytes, count: int) -> bytes:
    """Link the unused first-local word of builtin descriptors, preserving all offsets."""
    table_bytes = 2 * count
    if not 0 < table_bytes <= len(indexed) or (len(indexed) - table_bytes) % 16:
        raise ValueError('invalid indexed QuakeC function extent')
    selectors = {
        1: 'ShotgunMakeVectors', 7: 'ShotgunRandom', 9: 'GruntNormalize',
        12: 'QCVectorLengthBuiltin', 13: 'GruntVectorYaw', 16: 'ShotgunTrace',
        17: 'QCCheckClientBuiltin', 32: 'GruntWalkMove', 44: 'ShotgunAim',
        48: 'QCParticleBuiltin', 49: 'GruntChangeYaw', 52: 'ShotgunWriteByte',
        56: 'ShotgunWriteCoord', 67: 'GruntMoveToGoal',
    }
    word = Struct('<H')
    offsets = {value for value, in word.iter_unpack(indexed[:table_bytes])}
    if offsets != set(range(table_bytes, len(indexed), 16)):
        raise ValueError('indexed QuakeC functions do not name their complete descriptor pool')
    result = []
    cursor = 0
    for offset in sorted(offsets):
        entry, = word.unpack_from(indexed, offset)
        if entry <= 0x8000:          # Script PC or invalid descriptor sentinel
            continue
        handler = selectors.get(0x10000 - entry, 'QCGenericBuiltin')
        result.append(f'        .incbin "Data/PlayableQuakeCFunctions.bin", {cursor}, {offset + 2 - cursor}\n')
        result.append(f'        .assert ^{handler} = ^QuakeCInvoke, lderror, "QuakeC builtin escaped its caller bank"\n')
        result.append(f'        .word .loword({handler} - 1)\n')
        cursor = offset + 4
    result.append(f'        .incbin "Data/PlayableQuakeCFunctions.bin", {cursor}, {len(indexed) - cursor}\n')
    return ''.join(result).encode('ascii')


def _stores_first_return_word(record):
    token, a, _, _ = record
    return token in (62, 66, 68, 70, 72) and a == 2


def _find_target_sight_gate(records, entries, fields, globals_size, self_global):
    """Identify the stock sight-sharing test, including its live temporary cells."""
    if self_global is None or self_global % 2 or self_global + 2 > globals_size:
        return None
    matches = []
    for i in sorted({entry // 8 for entry in entries}):
        if i + 14 >= len(records):
            continue
        r0, r1, r2, r3, r4, r5, r6 = records[i : i + 7]
        if (r0[0] != 2 * 8 or r1[0] != 2 * 21 or r2[0] != 2 * 24 or r3[0] != 2 * 64
                or r4[0] != 2 * 44 or r5[0] != 2 * 62 or r6[0] != 2 * 50):
            continue
        time_g, const_g, t0 = r0[1:]
        sight_time_g, r1_b, t1 = r1[1:]
        r2_a, _, t2 = r2[1:]
        r3_a, mask_g, t3 = r3[1:]
        r4_a, r4_b, t4 = r4[1:]
        r5_a, r5_b, t5 = r5[1:]
        spawnflags = fields.get(i + 2)
        if (r1_b != t0 or r2_a != self_global or spawnflags is None
                or r3_a != t2 or r4_a != t3 or r4_b != 0
                or r5_a != t1 or r5_b != t4 or r6 != (2 * 50, t5, (i + 14) * 8, 0)):
            continue
        used = (time_g, const_g, t0, sight_time_g, t1, t2, mask_g, t3, t4, t5)
        if any(off % 2 or off + 2 > globals_size for off in used):
            continue
        matches.append((i, {
            "time": time_g, "const": const_g, "t0": t0, "sight_time": sight_time_g,
            "t1": t1, "self": self_global, "spawnflags": spawnflags, "t2": t2,
            "mask": mask_g, "t3": t3, "t4": t4, "t5": t5,
        }))
    return matches[0] if len(matches) == 1 else None


def linked_quakec_code(code: bytes, functions: bytes, globals_data=b'', host_globals=(),
                       *, self_global=None, compile_vector_blocks=False,
                       indexed_functions=b'', fuse_vector_descriptor_calls=False,
                       compile_find_target_prefix=False, ai_source=None, compile_ai_cfg=False,
                       patched_functions=b'', castle_source=None, compile_castle_ai=False) -> tuple[bytes, dict]:
    """Verify the immutable packed VM graph and emit relocated near targets."""
    statement = Struct('<4H')
    function = Struct('<HHHBB8B')
    if not code or len(code) >= 0x8000 or len(code) % statement.size:
        raise ValueError('linked QuakeC bytecode has an invalid extent')
    if not functions or len(functions) % function.size:
        raise ValueError('linked QuakeC function descriptors have an invalid extent')

    def require_target(value: int) -> None:
        if value % statement.size or not 0 <= value < len(code):
            raise ValueError(f'linked QuakeC target {value:#06x} does not name a record')

    descriptors = tuple(function.iter_unpack(functions))
    records = tuple(statement.iter_unpack(code))
    scripts = [row for row in descriptors if row[0] < 0x8000]
    bounded_locals = all(
        not size or (first % 2 == 0 and size % 2 == 0 and first + size <= len(globals_data))
        for _, first, size, *_ in scripts
    )
    # The native word load sees both the byte count and its padding byte.
    single_scalar = (all(row[4] == 0 for row in scripts)
                     and {row[5] for row in scripts if row[3] == 1} == {2})
    writable = _writable_quakec_globals(records, descriptors, host_globals) if globals_data else set()
    fields = _readonly_quakec_fields(records, globals_data, writable) if globals_data else {}
    function_offsets = _linked_function_offsets(functions, indexed_functions)
    literal_calls = {}
    if function_offsets:
        for index, (token, a, _, _) in enumerate(records):
            if token % 2 or not 102 <= token <= 118 or a in writable or a % 2 or a + 2 > len(globals_data):
                continue
            function_id, = Struct('<H').unpack_from(globals_data, a)
            # A sentinel may have a native handler before descriptor lookup.
            # Keep its function ID so QuakeCInvoke can perform that dispatch.
            if function_id < len(function_offsets) and descriptors[function_id][0] != 0x8000:
                literal_calls[index] = function_offsets[function_id]
    vector_calls = {
        index for index in literal_calls
        if fuse_vector_descriptor_calls and index and records[index][0] == 2 * 52
        and records[index - 1][0] == 2 * 32 and records[index - 1][2] == 8
    }
    entries = [row[0] for row in scripts]
    for target in entries:
        require_target(target)
    entry_indices = {pc // statement.size for pc in entries}
    vector_blocks = (prove_vector_blocks(records, fields, len(globals_data), self_global,
                                         entry_indices)
                     if compile_vector_blocks else {})
    vector_block_dead_temps = (prove_vector_block_dead_temps(records, vector_blocks, entry_indices)
                               if vector_blocks else frozenset())
    sight_gate_match = (_find_target_sight_gate(records, entries, fields, len(globals_data), self_global)
                        if compile_find_target_prefix else None)
    sight_gate = sight_gate_match[0] if sight_gate_match is not None else None
    sight_gate_params = sight_gate_match[1] if sight_gate_match is not None else None
    reserved = {i for start, block in vector_blocks.items() for i in range(start, start + len(block))}
    reserved.update(i for call in vector_calls for i in (call - 1, call))
    if sight_gate is not None:
        reserved.update(range(sight_gate, sight_gate + 7))
    ai_blocks = special_bodies = cfg_regions = {}
    squared_range = visible_tail = None
    if ai_source:
        special_bodies, range_tail = linked_range_bodies(records, ai_source, len(globals_data), vector_calls)
        if not reserved.isdisjoint(special_bodies) or not reserved.isdisjoint(range_tail):
            raise ValueError('stock range overlaps a linked fast path')
        reserved.update(special_bodies)
        reserved.update(range_tail)
        ai_blocks = linked_ai_blocks(records, ai_source, fields, len(globals_data), reserved)
        squared_range = prove_squared_range(
            records, ai_source, descriptors, globals_data, writable, literal_calls, indexed_functions)
        visible_tail = prove_visible_tail(records, ai_source, literal_calls, indexed_functions)
        if compile_ai_cfg:
            cfg_regions = prove_regions(records, ai_source, literal_calls, entries)
            cfg_covered = {i for r in cfg_regions.values() for i in range(r.start, r.end)}
            ai_blocks = {start: code for start, code in ai_blocks.items() if start not in cfg_covered}
    elif castle_source:
        squared_range = prove_castle_range(records, castle_source, descriptors, globals_data, writable,
                                           literal_calls, indexed_functions, vector_calls)
        if compile_castle_ai:
            ai_blocks = linked_ai_blocks(
                records, castle_source, fields, len(globals_data), reserved, allow_missing=True
            )
            visible_tail = prove_visible_tail(
                records, castle_source, literal_calls, indexed_functions, allow_relocated=True
            )
            if compile_ai_cfg:
                cfg_regions = prove_regions(
                    records, castle_source, literal_calls, entries, allow_missing=True
                )
                cfg_covered = {i for r in cfg_regions.values() for i in range(r.start, r.end)}
                ai_blocks = {start: code for start, code in ai_blocks.items() if start not in cfg_covered}
            if squared_range is not None:
                special_bodies = castle_range_entry(records, squared_range, len(globals_data))
    direct_builtins: dict[int, str] = {}
    if indexed_functions and function_offsets:
        pure_builtins = {
            1: 'ShotgunMakeVectors', 7: 'ShotgunRandom', 9: 'GruntNormalize',
            13: 'GruntVectorYaw', 16: 'ShotgunTrace', 17: 'QCCheckClientBuiltin',
            32: 'GruntWalkMove', 44: 'ShotgunAim', 48: 'QCParticleBuiltin',
            49: 'GruntChangeYaw', 52: 'ShotgunWriteByte', 56: 'ShotgunWriteCoord',
            67: 'GruntMoveToGoal',
        }
        for fid, row in enumerate(descriptors):
            if row[0] > 0x8000:
                name = pure_builtins.get(0x10000 - row[0])
                if name is not None and fid < len(function_offsets):
                    direct_builtins[function_offsets[fid]] = name
    empty0_scripts: dict[int, int] = {}
    empty1_scripts: dict[int, tuple[int, int]] = {}
    empty_multi_scripts: dict[int, tuple[int, int, tuple[int, ...]]] = {}
    if fuse_vector_descriptor_calls and bounded_locals and single_scalar and function_offsets:
        live_table = patched_functions or indexed_functions
        local_word = Struct('<H')
        for fid, row in enumerate(descriptors):
            if fid >= len(function_offsets) or row[0] >= 0x8000:
                continue
            desc = function_offsets[fid]
            live_locals = local_word.unpack_from(live_table, desc + 4)[0] if desc + 6 <= len(live_table) else row[2]
            if live_locals != 0:
                continue
            if row[3] == 0:
                empty0_scripts[desc] = row[0]
            elif row[3] == 1 and row[4] == 0 and row[5] == 2:
                empty1_scripts[desc] = (row[0], row[1])
            elif row[4] == 0 and 1 <= row[3] <= 4 and all(w in (2, 6) for w in row[5:5 + row[3]]):
                empty_multi_scripts[desc] = (row[0], row[1], tuple(row[5:5 + row[3]]))
    scalar_storep_tokens = {2 * 37, 2 * 39, 2 * 40, 2 * 41, 2 * 42}
    ai_fallbacks = {}
    cfg_entries = {}
    branches = fallthroughs = placeholders = explicit_traps = 0
    terminal = {0, 16, 43, 45, 61, 69, 70, 71}
    lines = []
    for index, (token, a, b, c) in enumerate(records):
        operand_a = f'${a:04X}'
        operand_c = f'${c:04X}'
        if token == 0xffff:
            placeholders += 1
            handler = 'QCOpUnrecorded'
        else:
            if token & 1 or token > 2 * 71:
                raise ValueError(f'unknown packed QuakeC token {token:#06x}')
            opcode = token // 2
            if opcode in (49, 50, 61):
                require_target(a if opcode == 61 else b)
                branches += 1
            if opcode not in terminal:
                require_target((index + 1) * statement.size)
                fallthroughs += 1
            if opcode in (16, 45):
                explicit_traps += 1
            handler = f'QCLinkedOp{opcode}'
            if index in vector_blocks:
                handler = f'QCVectorBlock{index}'
            elif index == sight_gate:
                handler = 'QCFindTargetSightGate'
            elif index in fields and a == self_global:
                if (fuse_vector_descriptor_calls and opcode == 30
                        and index + 1 < len(records)
                        and records[index + 1][0] in scalar_storep_tokens
                        and records[index + 1][2] == c):
                    handler = 'QCStoreSelfField'
                    operand_a = f'${records[index + 1][1]:04X}'
                else:
                    handler = {25: 'QCLoadSelfVector', 30: 'QCAddressSelf'}.get(opcode, 'QCLoadSelf')
            elif opcode == 32 and b in (8, 14, 20, 26, 32):
                handler = f'QCStoreVectorParm{(b - 8) // 6}'
                if index + 1 in vector_calls:
                    callee = literal_calls[index + 1]
                    if callee in empty1_scripts:
                        store_ret = _stores_first_return_word(records[index + 2])
                        handler = 'QCStoreParm0CallEmpty1Store' if store_ret else 'QCStoreParm0CallEmpty1'
                    else:
                        handler = 'QCStoreVectorParm0CallDescriptor'
            elif _stores_first_return_word(records[index]):
                handler = 'QCStoreReturnWord'
            elif opcode in (0, 43) and a == 0:
                handler = 'QCOpReturnGlobalZero'
            elif (fuse_vector_descriptor_calls and opcode == 60
                  and index + 1 < len(records)
                  and records[index + 1] == (0, 0, 0, 0)):
                handler = 'QCStateDone'
            elif (fuse_vector_descriptor_calls and opcode == 60
                  and index + 2 < len(records)
                  and index + 1 in literal_calls
                  and records[index + 1][0] == 2 * 51
                  and records[index + 2] == (0, 0, 0, 0)):
                callee = literal_calls[index + 1]
                if callee in empty0_scripts:
                    handler = 'QCStateTailCall0Empty'
                    operand_c = f'${empty0_scripts[callee]:04X}'
                else:
                    handler = 'QCStateTailCall0'
                    operand_c = f'${callee:04X}'
            elif (fuse_vector_descriptor_calls and opcode == 60
                  and index + 3 < len(records)
                  and records[index + 1][0] == 2 * 32 and records[index + 1][2] == 8
                  and index + 2 in literal_calls
                  and records[index + 2][0] == 2 * 52
                  and records[index + 3] == (0, 0, 0, 0)):
                callee = literal_calls[index + 2]
                handler = 'QCStateTailCall1Empty' if callee in empty1_scripts else 'QCStateTailCall1'
                operand_c = f'${records[index + 1][1]:04X}'
            elif index in literal_calls:
                callee = literal_calls[index]
                store_ret = fuse_vector_descriptor_calls and _stores_first_return_word(records[index + 1])
                if squared_range is not None and index == squared_range[0]:
                    operand_a = f'${callee:04X}'
                    handler = 'QCOpRangeLength'
                elif fuse_vector_descriptor_calls and callee in direct_builtins:
                    operand_a = f'.loword({direct_builtins[callee]})'
                    handler = 'QCOpCallBuiltinStore' if store_ret else 'QCOpCallBuiltin'
                elif callee in empty0_scripts:
                    operand_a = f'${empty0_scripts[callee]:04X}'
                    handler = 'QCOpCallEmpty0Store' if store_ret else 'QCOpCallEmpty0'
                elif callee in empty1_scripts:
                    entry_pc, b = empty1_scripts[callee]
                    operand_a = f'${entry_pc:04X}'
                    handler = 'QCOpCallEmpty1Store' if store_ret else 'QCOpCallEmpty1'
                else:
                    operand_a = f'${callee:04X}'
                    handler = 'QCOpCallDescriptorStore' if store_ret else 'QCOpCallDescriptor'
                if index in vector_calls:
                    # The preceding linked STORE_V has already supplied the next PC.
                    operand_c = f'.loword({handler}WithReturnPc)'
            elif (opcode in _IFNOT_COMPARISONS and c % 2 == 0 and c + 2 <= len(globals_data)
                  and records[index + 1][:2] == (50 * 2, c)):
                # The ordinary IFNOT remains a valid direct jump or function entry.
                # Only the preceding producer can forward the value it just stored.
                handler = 'QCIfNot' + _IFNOT_COMPARISONS[opcode]
        b = fields.get(index, b)
        if index in ai_blocks or index in special_bodies:
            ai_fallbacks[index] = handler
            handler = f'QCAIBlock{index}'
        if index in cfg_regions:
            cfg_entries[index] = handler
            handler = f'QCCfgEntry{index}'
        lines.append(f'        .word .loword({handler}), {operand_a}, ${b:04X}, {operand_c}\n')
    castle_eyes = (vector_blocks.get(363) if castle_source and compile_castle_ai
                   and self_global == 0x38 and 363 in vector_block_dead_temps
                   and 371 in special_bodies and squared_range and squared_range[0] == 373 else None)
    cfg = render_regions(cfg_regions, cfg_entries, records, fields, len(globals_data), literal_calls,
                         ai_statement_code, direct_builtins, empty0_scripts, empty1_scripts,
                         empty_multi_scripts=empty_multi_scripts, globals_data=globals_data, writable=writable,
                         castle_eyes=castle_eyes)
    return ''.join(lines).encode('ascii'), dict(records=len(lines), nativeEntries=len(entries),
        branches=branches, fallthroughs=fallthroughs, placeholders=placeholders,
        explicitTraps=explicit_traps, literalFields=len(fields), boundedLocals=bounded_locals,
        # A field address may be used for a three-word vector store.
        fieldEnd=max(fields.values())+6 if fields else None,
        singleScalarArgument=single_scalar, vectorBlocks=vector_blocks,
        vectorBlockDeadTemps=sorted(vector_block_dead_temps), sightGate=sight_gate,
        sightGateParams=sight_gate_params,
        squaredRange=squared_range is not None,
        castleRange=None if (castle_source and compile_castle_ai) else (
            render_castle_range(squared_range) if castle_source and squared_range else None
        ),
        aiBlocks=render_ai_blocks(
            ai_blocks, ai_fallbacks, special_bodies,
            squared_range if (not castle_source or compile_castle_ai) else None, visible_tail, cfg
        )
        if (ai_fallbacks or cfg_entries) else None)


def touch_slabs(boxes, *, fold_x=False) -> bytes:
    """Conservative XY broad phase over signed Q4 coordinates, including both endpoints."""
    slabs: list[tuple[int, int] | None] = [None] * 16
    for x0, x1, y0, y1 in boxes:
        if not (-32768 <= x0 <= x1 <= 32767 and -32768 <= y0 <= y1 <= 32767):
            raise ValueError('invalid signed Q4 touch bounds')
        # START folds X into narrower bins. Union every overlapping interval
        # so even a wrapped slot only over-admits.
        first, last, lo, hi = (x0, x1, y0, y1) if fold_x else (y0, y1, x0, x1)
        shift = 11 if fold_x else 12
        for slab in range(first >> shift, (last >> shift) + 1):
            slot = slab & 15
            previous = slabs[slot]
            slabs[slot] = (lo, hi) if previous is None else (min(previous[0], lo), max(previous[1], hi))
    # Empty slabs admit only zero. The inclusive span can cover the entire word.
    record = Struct('<hH')
    return b''.join(record.pack(low, high - low) for low, high in (entry or (0, 0) for entry in slabs))


def machinery_slabs(machinery) -> bytes | None:
    """A completed one-shot group never moves again. Reusable groups need the regular tick."""
    groups = machinery['groups']
    if any(group['waitQ6'] != -1 for group in groups):
        return None
    triggers = [item['trigger'] for item in (*groups, machinery['silverKey'])]
    if "automaticDoor" in machinery:
        triggers.extend((machinery["automaticDoor"]["trigger"], machinery["shortcutTouch"]))
    if "lift" in machinery:
        triggers.append(machinery["movers"][machinery["lift"]]["centerTouch"])
    return touch_slabs((t['eyeMinQ4'][0], t['eyeMaxQ4'][0], t['eyeMinQ4'][1], t['eyeMaxQ4'][1])
                       for t in triggers)


def pack_hub_triggers(hub_data: bytes, fields: dict[str, int]) -> tuple[bytes, bytes]:
    """Pack inclusive comparison spans and a conservative touch index for START or episode maps."""
    if len(hub_data) != fields['QC_HUB_BYTES']:
        raise ValueError('hub payload length differs from its descriptor')
    sections = [
        (fields[f'QC_HUB_{group}_OFFSET'], fields[f'QC_HUB_{group}_COUNT'],
         fields[f'QC_HUB_{group}_RECORD_BYTES'])
        for group in ('SKILL', 'TELEPORT', 'EXIT', 'WARNING')
    ]
    start = bool(fields['QC_HUB_ENABLED'])
    if not start:
        dismiss = fields['QC_HINT_DISMISS_OFFSET']
        secret = fields['QC_SECRET_OFFSET']
        # Dismiss and secret records have six bound words and one metadata word.
        dismiss_count, trailing = divmod(secret - dismiss, 14)
        if dismiss_count < 0 or trailing:
            raise ValueError('episode dismiss records do not end at the secret table')
        sections.extend(((dismiss, dismiss_count, 14), (secret, fields['QC_SECRET_COUNT'], 14)))

    packed = bytearray(hub_data)
    endpoints = Struct('<6h')
    word = Struct('<H')
    boxes = []
    cursor = 0
    limit = fields['QC_HUB_WARNING_OAM_TABLE_OFFSET']
    if not 0 <= limit <= len(hub_data):
        raise ValueError('trigger prefix is outside its hub payload')
    for base, count, stride in sections:
        end = base + count * stride
        if base != cursor or count < 0 or stride < 12 or end > limit:
            raise ValueError('trigger records do not occupy a contiguous hub prefix')
        for record in range(base, end, stride):
            bounds = endpoints.unpack_from(hub_data, record)
            for axis, (low, high) in enumerate(zip(bounds[::2], bounds[1::2], strict=True)):
                if high < low:
                    raise ValueError('trigger interval has inverted bounds')
                word.pack_into(packed, record + axis * 4 + 2, high - low)
            boxes.append(bounds[:4])
        cursor = end
    if cursor != limit:
        raise ValueError('trigger records do not reach the warning table exactly')
    return bytes(packed), touch_slabs(boxes, fold_x=start)


def prepare_module_files(example: Path, layout: LevelLayout, module: int,
                         bins_directory: Path, *, tape_boot=None) -> ModulePreparation:
    started = time.monotonic()
    example = Path(example)
    if (example/'Data/PlayableLayout.i').exists():
        raise ValueError('module Data is already relocated; restage original receipt-bound inputs before preparing again')
    template = (example/'Map.cfg').read_text(encoding='utf-8')
    material_plan = getattr(layout, 'material_plans', {}).get(module)
    if material_plan is not None:
        template = declare_material_segments(template, material_plan)
    linker, paths = rewrite_linker_configuration(template, layout, module, bins_directory)
    mapper = lambda bank, address: layout.relocate(module, bank, address)
    cpu_mapper = cpu_pointer_mapper(layout, module)
    sprite_mapper = pixel_mapper(layout, module)
    visibility_stream = getattr(layout, 'visibility_streams', {}).get(module)
    options = dict(alias_pixel_mapper=sprite_mapper, stream_world_visibility=visibility_stream is not None,
                   stream_world_coordinates=module in getattr(layout, "world_coordinate_modules", ()),
                   omit_world_shading=(module, 'BSP_WORLD_SHADING') not in layout.placements)
    lightmap_plan = getattr(layout, 'world_lightmap_plans', {}).get(module)
    if lightmap_plan is not None:
        unpack_bank = _gsu(layout, module, 'GSU_LIGHTMAP_UNPACK_ROM_CODE')[0]
        if _gsu(layout, module, 'F3_GSU_LIGHTMAP_UNPACK_ROM_CODE')[0] != unpack_bank:
            raise ValueError("X2 and X3 lightmap helpers must share their executable bank")
        options['world_lightmap_unpack_bank'] = unpack_bank
    packed_banks = getattr(layout, 'packed_resident_lightmaps', {}).get(module)
    if packed_banks is not None:
        options['skip_world_lightmap_relocation'] = True
    derived = relocate_data(example/'Data', mapper, cpu_mapper, **options)
    files = {'Map.cfg': linker.encode('utf-8'),
             **{'Data/'+name: value for name, value in derived.files.items()}}
    if packed_banks is not None:
        locations = []
        for idx, chunk in enumerate(packed_banks.chunks):
            placement = _placement(layout, module, f'BSP_WORLD_LIGHTMAP_{idx}')
            locations.append(gsu_address(placement.offset))
            files[f'Data/QuakeBSPWorldLightmapSamples{idx}.bin'] = chunk
        directory = 'Data/QuakeBSPWorldLightmapDirectory.bin'
        files[directory] = packed_banks.relocate(
            (example / directory).read_bytes(), tuple(locations))
    if module in getattr(layout, 'dense_nodes', {}):
        files['Data/' + WORLD_NODES_FILE], files['Data/' + WORLD_PLANES_FILE] = layout.dense_nodes[module]
    else:
        files['Data/' + WORLD_NODES_FILE] = inline_axial_node_planes(
            (example/'Data'/WORLD_NODES_FILE).read_bytes(),
            (example/'Data'/WORLD_PLANES_FILE).read_bytes(),
        )
    files.update(stream_files(layout, module))
    texture_compaction = compact_texture_files(example,layout,module,files)
    structural_compaction = compact_brush_structure_files(example,layout,module,files)
    empty_alias = compact_empty_alias_files(example,layout,module,files)
    if MAP_NAMES[module] == "start":
        compact_start_ambient_files(example, layout, module, files)
    if material_plan is not None:
        material_files, _ = derived_material_files(example, layout, material_plan, files)
        files.update(material_files)
    # Regenerate exact linker assertions from declared alias segment IDs;
    # CPU runtime mirrors and linker LOAD addresses are different namespaces.
    for relative in ('Data/QuakeBSPAliasAssets.s',):
        if not (example/relative).is_file():
            continue
        text = files.get(relative, (example/relative).read_bytes()).decode('utf-8')
        def alias_assertion(match):
            address = _placement(layout, module, 'BSP_ALIAS_'+match[2]).link
            return match[1]+f'${address:06X}'
        text = re.sub(r'(\.assert __BSP_ALIAS_(\d+)_LOAD__ = )\$[0-9A-Fa-f]+', alias_assertion, text)
        files[relative] = text.encode('utf-8')
    for relative in ('Data/QuakeBSPSkyAssets.i', 'Data/QuakeBSPTurbulenceAssets.i'):
        if (example/relative).is_file():
            text = files.get(relative, (example/relative).read_bytes()).decode('utf-8')
            files[relative] = _extra_include(text, mapper, cpu_mapper).encode('utf-8')
    sky = integer_definitions(files['Data/QuakeBSPSkyAssets.i'].decode('utf-8'))
    turbulence = integer_definitions(files['Data/QuakeBSPTurbulenceAssets.i'].decode('utf-8'))
    for relative in ('Data/QuakeBSPSkyAssets.s', 'Data/QuakeBSPTurbulenceAssets.s'):
        text = (example/relative).read_text(encoding='utf-8')
        files[relative] = relocate_phase_assertions(text,
            start=_placement(layout, module, 'BSP_DEMO_TIMING').link,
            sky_bytes=sky['BSP_SKY_PHASE_BYTES'], turbulence_bytes=turbulence['BSP_TURBULENCE_PHASE_BYTES'],
            table_bytes=turbulence['BSP_TURBULENCE_TABLE_BYTES']).encode('utf-8')
    empty_composed = getattr(layout, 'empty_composed', False)
    relative = 'Data/QuakeBSPComposedCache.i'
    if not empty_composed and (example/relative).is_file():
        text = (example/relative).read_text(encoding='utf-8')
        fields = integer_definitions(text)
        bank, address = _gsu(layout, module, 'BSP_COMPOSED_DIRECTORY')
        for name, value in {
            'BSP_COMPOSED_DIRECTORY_PHYSICAL_BANK': _placement(layout, module, 'BSP_COMPOSED_DIRECTORY').offset//HALFBANK,
            'BSP_COMPOSED_DIRECTORY_GSU_ROM_BANK': bank,
            'BSP_COMPOSED_DIRECTORY_GSU_ROM_ADDRESS': address,
            'BSP_COMPOSED_DESCRIPTOR_GSU_ROM_ADDRESS': address+fields['BSP_COMPOSED_CACHE_FACE_DIRECTORY_BYTES'],
        }.items():
            text = _replace_scalar(text, name, value)
        files[relative] = text.encode('utf-8')
    for relative in ('Data/QuakeBSPComposedCacheAssets.s',):
        if not empty_composed and (example/relative).is_file():
            text = (example/relative).read_text(encoding='utf-8')
            text = re.sub(r'(\.assert __BSP_COMPOSED_DIRECTORY_LOAD__ = )\$[0-9A-Fa-f]+',
                r'\g<1>BSP_ROM_LOAD_BSP_COMPOSED_DIRECTORY', text)
            old = '.assert __BSP_COMPOSED_DIRECTORY_LOAD__ >= __GSU_SKY_ROM_CODE_LOAD__ + __GSU_SKY_ROM_CODE_SIZE__'
            if text.count(old) != 1:
                raise ValueError('expected one generated composed/sky overlap assertion')
            text = text.replace(old, old+' .or (__BSP_COMPOSED_DIRECTORY_LOAD__ + __BSP_COMPOSED_DIRECTORY_SIZE__ <= __GSU_SKY_ROM_CODE_LOAD__)')
            files[relative] = text.encode('utf-8')
    values = linker_load_bindings(template, layout, module)
    if module in getattr(layout, "world_plane_tails", {}) or module in getattr(layout, "dense_nodes", {}):
        values["PLAYABLE_WORLD_PLANE_BYTES"] = _placement(layout, module, "BSP_WORLD_PLANES").size
    if (MAP_NAMES[module] == 'e1m3' and (empty_alias or {}).get('viewsValidated') == 8
            and empty_alias.get('schema') == 'quake-e1m3-ambient-alias-prefix-v1'):
        # Asset compaction has proved an immutable fixed-facing gold key.
        values['PLAYABLE_RESIDENT_FIXED_ALIAS'] = 1
    if module in getattr(layout, 'indexed_quakec', ()):
        values['PLAYABLE_INDEXED_QUAKEC_FUNCTIONS'] = 1
        files['Data/PlayableQuakeCFunctions.bin'] = layout.indexed_quakec[module]
    if MAP_NAMES[module] == "e1m2" and (module, "BSP_CPU_POINT_WIDE_CACHE") in layout.placements:
        values["PLAYABLE_E1M1_WIDE_Q3"] = 1
    if (module, STOCK_QUAKEC_PROGRAM) in layout.placements:
        values['PLAYABLE_SHARED_STOCK_QUAKEC'] = 1
    if module in getattr(layout, 'entrance_edicts', {}):
        values['PLAYABLE_PACKED_ENTRANCE_EDICTS'] = 1
        files['Data/PlayableEntranceEdicts.bin'] = layout.entrance_edicts[module]
    sparse_streams = getattr(layout, 'sparse_initial_streams', None)
    if sparse_streams and module in sparse_streams:
        offset, payload = sparse_streams[module]
        values.update(PLAYABLE_PACKED_E1M4_INITIAL=1,
                      PLAYABLE_E1M4_INITIAL_SEEK=64 + 2 * offset,
                      PLAYABLE_E1M4_INITIAL_BYTES=len(payload))
    elif MAP_NAMES[module] == 'e1m4' and hasattr(layout, 'e1m4_sparse_initial'):
        offset, payload = layout.e1m4_initial_stream
        values.update(PLAYABLE_PACKED_E1M4_INITIAL=1,
                      PLAYABLE_E1M4_INITIAL_SEEK=64 + 2 * offset,
                      PLAYABLE_E1M4_INITIAL_BYTES=len(payload))
    roster_streams = getattr(layout, 'roster_initial_streams', None)
    if roster_streams and module in roster_streams:
        offset, _ = roster_streams[module]
        values['PLAYABLE_ROSTER_INITIAL_SEEK'] = 64 + 2 * offset
    if MAP_NAMES[module] == 'start' and hasattr(layout, 'start_leaf_audio'):
        values['PLAYABLE_START_LEAF_AUDIO_SEEK'] = 64 + 2 * layout.start_leaf_audio[0]
    if module in getattr(layout, 'face_owner_formats', {}):
        bias, header = layout.face_owner_formats[module]
        values['PLAYABLE_FACE_OWNER_BIAS'] = bias & 0xffff
        values['PLAYABLE_FACE_OWNER_HEADER'] = header
        files['Data/QuakeBSPWorldFaceOwners.bin'] = layout.spans[module, 'BSP_WORLD_FACE_OWNERS'].payload
    if getattr(layout, 'compact_q12_reciprocals', False):
        values['PLAYABLE_COMPACT_Q12_RECIPROCALS'] = 1
        for index in (1, 2):
            table = layout.spans[module, f'BSP_DIVIDE_Q12_RECIPROCAL_{index}']
            files[f'Data/QuakeBSPDivideQ12Compact{index}.bin'] = table.payload
    if empty_composed:
        values['PLAYABLE_EMPTY_COMPOSED'] = 1
        if MAP_NAMES[module] in ('start', 'e1m1', 'e1m2', 'e1m3'):
            values['PLAYABLE_SHORT_LIGHTMAP_CARRY'] = 1
    if MAP_NAMES[module] in ('e1m1', 'start', 'e1m2'):
        values['PLAYABLE_BRUSH_VERTEX_TWO_PASS_X2'] = 1
        values['PLAYABLE_BRUSH_VERTEX_TWO_PASS_X3'] = 1
    if hasattr(layout, "weapon_obj"):
        values["PLAYABLE_WEAPON_OBJ"] = 1
        values["PLAYABLE_ALL_WEAPONS_OBJ"] = 1
    if hasattr(layout, "textureless_palettes"):
        palette, rows = layout.textureless_palettes[module]
        files["Data/QuakeBSPPlayableTextureless.bin"] = palette + rows
        values["PLAYABLE_TEXTURELESS_WHITE"] = rows[0]
    walk_resume = layout.spans.get((module, "BSP_CPU_WALK_RESUME"))
    if walk_resume is not None:
        files["Data/PlayableWalkResume.bin"] = walk_resume.payload
        files["Data/PlayableWalkCompiled.i"] = layout.walk_compiled
        values["PLAYABLE_E1M1_WALK_RESUME_BYTES"] = len(walk_resume.payload)
    footing = getattr(layout, "e1m2_footing", None)
    if footing and footing[0] == module and footing[1]:
        files["Data/PlayableE1M2Footing.bin"] = footing[1]
        values["PLAYABLE_E1M2_FOOTING_BYTES"] = len(footing[1])
        if len(footing) >= 3 and footing[2]:
            finfo = footing[2]
            values["PLAYABLE_E1M2_FOOTING_Z_MIN"] = finfo["zMin"] & 0xFFFF
            values["PLAYABLE_E1M2_FOOTING_Z_SPAN"] = finfo["zSpan"]
            values["PLAYABLE_E1M2_FOOTING_ROWS_OFFSET"] = finfo["rowsOffset"]
    e1m1_walk_floor = getattr(layout, "e1m1_walk_floor", None)
    if e1m1_walk_floor and e1m1_walk_floor[0] == module and e1m1_walk_floor[1]:
        files["Data/PlayableE1M1WalkFloor.bin"] = e1m1_walk_floor[1]
        values["PLAYABLE_E1M1_WALK_FLOOR_BYTES"] = len(e1m1_walk_floor[1])
        values["PLAYABLE_E1M1_WALK_FLOOR_Z_BYTES"] = e1m1_walk_floor[2]["zBytes"]
    walk_floor = getattr(layout, "e1m2_walk_floor", None)
    if walk_floor and walk_floor[0] == module and walk_floor[1]:
        files["Data/PlayableE1M2WalkFloor.bin"] = walk_floor[1]
        values["PLAYABLE_E1M2_WALK_FLOOR_BYTES"] = len(walk_floor[1])
        values["PLAYABLE_E1M2_WALK_FLOOR_Z_BYTES"] = walk_floor[2]["zBytes"]
    e1m2_walk = getattr(layout, "e1m2_walk_compiled", None)
    if e1m2_walk is not None and e1m2_walk[0] == module:
        files["Data/PlayableWalkCompiled.i"] = e1m2_walk[1]
        values["PLAYABLE_E1M2_WALK_COMPILED"] = 1
    e1m2_shot = getattr(layout, "e1m2_shot_compiled", None)
    if e1m2_shot is not None and e1m2_shot[0] == module:
        files["Data/PlayableShotCompiled.i"] = e1m2_shot[1]
        if len(e1m2_shot) >= 3 and e1m2_shot[2] is not None:
            files["Data/PlayableShotResume.bin"] = e1m2_shot[2]
            values["PLAYABLE_E1M2_SHOT_RESUME"] = 1
        values["PLAYABLE_E1M2_SHOT_COMPILED"] = 1
    elif (module, "BSP_CPU_SHOT_COMPILED") in layout.spans:
        files["Data/PlayableShotResume.bin"] = layout.shot_resume_grid
        files["Data/PlayableShotCompiled.i"] = layout.shot_compiled
        values["PLAYABLE_E1M1_SHOT_COMPILED"] = 1
    menu_font_chr = getattr(layout, "menu_font_chr", None)
    if menu_font_chr is not None:
        values["RUNTIME_MENU_FONT_MSU_SEEK"] = 64 + 2 * menu_font_chr[1]
    from snes_tooling.quake import quake_footing_band as footing_band

    band = layout.spans.get((module, footing_band.SEGMENT))
    if band is not None:
        files[f"Data/{footing_band.PAYLOAD}"] = band.payload
        files[f"Data/{footing_band.INCLUDE}"] = layout.footing_band_include
        values["PLAYABLE_E1M1_FOOTING_BAND"] = 1
    from snes_tooling.quake import quake_walk_empty_atlas as walk_empty

    if (module, walk_empty.SLOTS[0][0]) in layout.spans:
        for segment, filename, _, _ in walk_empty.SLOTS:
            files[f"Data/{filename}"] = layout.spans[module, segment].payload
        files[f"Data/{walk_empty.INCLUDE}"] = layout.walk_empty_include
        values["PLAYABLE_E1M1_WALK_EMPTY_ATLAS"] = 1
    from snes_tooling.quake import quake_walk_impact_halfspace as walk_halfspace

    if (module, walk_halfspace.SLOTS[0][0]) in layout.spans:
        for segment, filename, _, _ in walk_halfspace.SLOTS:
            files[f"Data/{filename}"] = layout.spans[module, segment].payload
        files[f"Data/{walk_halfspace.INCLUDE}"] = layout.walk_halfspace_include
        values["PLAYABLE_E1M1_WALK_HALFSPACE"] = 1
    mover_tail = getattr(layout, "fx3_mover_tail", {}).get(module)
    if mover_tail is not None:
        from snes_tooling.quake.quake_mover_tail_rom import CPU_SEGMENT, GSU_SEGMENT

        payload, guard, kernel_rel = mover_tail
        gsu_placement = layout.placements[module, GSU_SEGMENT]
        mover_bank, mover_asset = gsu_address(gsu_placement.offset)
        files["Data/PlayableFx3MoverTail.bin"] = payload
        values.update(PLAYABLE_FX3_MOVER_TAIL=1, PLAYABLE_FX3_MOVER_GUARD=guard,
                      PLAYABLE_FX3_MOVER_BANK=mover_bank,
                      PLAYABLE_FX3_MOVER_ASSET=mover_asset,
                      PLAYABLE_FX3_MOVER_KERNEL=mover_asset + kernel_rel,
                      PLAYABLE_FX3_MOVER_GSU_BYTES=gsu_placement.size,
                      PLAYABLE_FX3_MOVER_CPU_BYTES=layout.placements[module, CPU_SEGMENT].size)
    values.update(world_address_bindings(layout, module))
    for stem, name in (('SKY', 'QuakeBSPSkyAssets.i'), ('TURBULENCE', 'QuakeBSPTurbulenceAssets.i')):
        phase = integer_definitions(files['Data/'+name].decode('utf-8'))
        values['BSP_'+stem+'_PHASE_EXPECTED_ROM_BANK'] = phase['BSP_'+stem+'_PHASE_GSU_ROM_BANK']
    source_brush = integer_definitions((example/'Data/QuakeBSPBrushAssets.i').read_text(encoding='utf-8'))
    values.update(brush_stream_bindings(layout, module, source_brush))
    override_mask, override_table = playable_brush_override_masks(example/"Data", source_brush)
    if override_mask:
        values["PLAYABLE_BRUSH_OVERRIDE_SLOT_MASK"] = override_mask
    elif override_table:
        values["PLAYABLE_BRUSH_OVERRIDE_MAX_SLOT"] = len(override_table) - 1
        files["Data/PlayableBrushOverrideMasks.bin"] = override_table
    values['BSP_BRUSH_LINKED_PVS_SOURCE_OFFSET'] = source_brush['BSP_BRUSH_PVS_DIRECTORY_ADDRESS'] - 0x8000
    values['BSP_GSU_ROM2_BANK'] = _gsu(layout, module, 'GSU_SKY_ROM_CODE')[0]
    for image in ('F3_GSU_SKY_ROM_CODE', 'GSU_MATERIAL_SAMPLER_ROM_CODE', 'F3_GSU_MATERIAL_SAMPLER_ROM_CODE'):
        if _gsu(layout, module, image)[0] != values['BSP_GSU_ROM2_BANK']:
            raise ValueError(f'{image} escaped its shared executable GSU ROM bank')
    if (module, "GSU_BRUSH_MIXED_ROM_CODE") in layout.placements:
        values["PLAYABLE_BRUSH_MIXED_ROM_BANK"] = _gsu(layout, module, "GSU_BRUSH_MIXED_ROM_CODE")[0]
    if (module, "GSU_BRUSH_SETUP_ROM_CODE") in layout.placements:
        values["PLAYABLE_BRUSH_SETUP_ROM_BANK"] = _gsu(layout, module, "GSU_BRUSH_SETUP_ROM_CODE")[0]
    if (module, "GSU_BRUSH_STAGE_ROM_CODE") in layout.placements:
        values["PLAYABLE_BRUSH_STAGE_ROM_BANK"] = _gsu(layout, module, "GSU_BRUSH_STAGE_ROM_CODE")[0]
    if (module, "F3_GSU_BRUSH_STAGE_ROM_CODE") in layout.placements:
        values["F3_PLAYABLE_BRUSH_STAGE_ROM_BANK"] = _gsu(layout, module, "F3_GSU_BRUSH_STAGE_ROM_CODE")[0]
    values['BSP_GSU_ROM3_BANK'] = _gsu(layout, module, 'GSU_TEXTURE_GENERAL_ROM_CODE')[0]
    if MAP_NAMES[module] in ("start", "e1m2"):
        if _gsu(layout, module, 'F3_GSU_TEXTURE_GENERAL_ROM_CODE')[0] != values['BSP_GSU_ROM3_BANK']:
            raise ValueError(f"{MAP_NAMES[module].upper()} X3 general raster escaped its shared executable GSU ROM3 bank")
    values.update(PLAYABLE_MAP_ID=module, PLAYABLE_AXIAL_NODE_RECORDS=1, PLAYABLE_AUX_FROM_ARCHIVE=1)
    if module in getattr(layout, 'dense_nodes', {}):
        values['PLAYABLE_COMPACT_NODES'] = 1
    if MAP_NAMES[module] == 'e1m4':
        # The stock results camera exceeds the basic packet even after the
        # frustum retry. The smaller playable viewport leaves room for both
        # alias masks and their backup in the remaining projection scratch.
        values['PLAYABLE_BASIC_PACKET_VERTICES'] = 780
    elif MAP_NAMES[module] == 'e1m2':
        # Tall views over the water exhaust the basic packet even after the
        # frustum retry. The retired remap holds 12 bytes per packet vertex
        # below the persistent brush leaf heads.
        values['PLAYABLE_BASIC_PACKET_VERTICES'] = 815
        if "QC_CASTLE_FLAME_BASE" in source_brush:
            # The compact GSU selector and CastleMaterials use the packed
            # IDs spanning the world and QBSA banks, not BSP miptex IDs.
            materials = json.loads((example/"Data/QuakeBSPBrushAssets.json").read_bytes())["textures"]
            frames = {row["name"]: (row["regularPackedIds"], row["alternatePackedIds"])
                      for row in materials["animations"] if row["intervalTenths"] == 2}
            if frames != {"button": ([26, 38, 45, 46], [47]), "floorsw": ([48, 40, 49, 50], [51]),
                          "shoot": ([44, 52, 53, 54], [55]), "_med25s": ([58, 60], []),
                          "_med25": ([59, 61, 62, 63], [])}:
                raise ValueError("E1M2 packed animation families differ from the castle selector")
            values["PLAYABLE_CASTLE_ANIM"] = 1
    if MAP_NAMES[module] in ('start', 'e1m1', 'e1m2'):
        hub_source = example / 'Data/QuakeBSPHubGameplay.bin'
        hub_fields = integer_definitions(hub_source.with_suffix('.i').read_text(encoding='utf-8'))
        hub_triggers, hub_slabs = pack_hub_triggers(hub_source.read_bytes(), hub_fields)
        files['Data/PlayableHubGameplay.bin'] = hub_triggers
        files['Data/PlayableHubSlabs.bin'] = hub_slabs
        values['PLAYABLE_HUB_SPANS'] = 1
    if MAP_NAMES[module] == 'start':
        from snes_tooling.quake.quake_start_clear_boxes import start_clear_boxes, start_footing
        footing, constants = start_footing(example / 'Data')
        files['Data/PlayableStartFooting.bin'] = footing
        values.update(constants)
        if clear_boxes := start_clear_boxes(example / 'Data'):
            files['Data/PlayableStartClear.bin'] = clear_boxes
            values['PLAYABLE_START_CLEAR_BYTES'] = len(clear_boxes)
    if MAP_NAMES[module] == 'e1m2':
        from snes_tooling.quake.quake_castle_clear_boxes import castle_clear_boxes, castle_walk_clear_boxes
        from snes_tooling.quake.quake_e1m2_machinery import e1m2_machinery_outputs
        from snes_tooling.quake.quake_playable_liquids import compile_castle_liquids
        from snes_tooling.quake.quake_playable_walk_hull import e1m2_mover_prefixes
        data = example / 'Data'
        if liquids := compile_castle_liquids((data / 'QuakeBSPLiquids.bin').read_bytes()):
            files['Data/PlayableE1M2Liquids.i'] = liquids
            values['PLAYABLE_E1M2_LIQUID_BSP'] = 1
        machinery = json.loads((data / 'QuakeBSPQuakeCGameplay.json').read_bytes())['stockExitMachinery']
        if boxes := castle_clear_boxes(data, source_brush, machinery['movers']):
            files['Data/PlayableCastleClear.i'] = boxes
            values['PLAYABLE_CASTLE_CLEAR_BOXES'] = 1
            if walk_boxes := castle_walk_clear_boxes(data, source_brush, machinery['movers']):
                files['Data/PlayableCastleWalkClear.i'] = walk_boxes
                values['PLAYABLE_CASTLE_WALK_BOXES'] = 1
            prefixes, group_values = e1m2_mover_prefixes(data, movers=machinery['movers'])
            files.update(prefixes)
            values.update(group_values)
            values['PLAYABLE_E1M2_INDEXED_MOVERS'] = 1
        for name, payload in e1m2_machinery_outputs(machinery).items():
            if (data / name).read_bytes() != payload:
                raise ValueError('E1M2 trigger bounds differ from the native machinery tables')
        if slabs := machinery_slabs(machinery):
            files['Data/PlayableMoverSlabs.bin'] = slabs
            values['PLAYABLE_MOVER_SLABS'] = 1
    if MAP_NAMES[module] == 'e1m1':
        values['PLAYABLE_LARGE_VERTEX_PACKET'] = 1
        values['PLAYABLE_E1M1_MOVING_PLANE_ADD'] = 1
        values['PLAYABLE_E1M1_FOOTING'] = 1
        from snes_tooling.quake.quake_e1m1_sight import e1m1_sight
        values.update(e1m1_sight(example / 'Data'))
        values['PLAYABLE_E1M1_CORNER_SUPPORT'] = 1
        values['PLAYABLE_E1M1_LAZY_QC_OPERANDS'] = 1
    if MAP_NAMES[module] in ('e1m1', 'e1m2'):
        values['PLAYABLE_E1M1_LINKED_QC_CODE'] = 1
        indexed_functions = getattr(layout, 'indexed_quakec', {}).get(module, b'')
        # Native builtins share the interpreter's bank regardless of bytecode placement.
        if indexed_functions:
            values['PLAYABLE_E1M1_LINKED_BUILTINS'] = 1
            files['Data/PlayableQuakeCBuiltins.i'] = linked_builtin_descriptors(
                indexed_functions, source_brush['QC_FUNCTION_COUNT'])
        code = _placement(layout, module, 'BSP_QUAKEC')
        bytecode = _placement(layout, module, 'BSP_QUAKEC_BYTECODE')
        same_dispatch_bank = code.link >> 16 == bytecode.link >> 16
        if same_dispatch_bank:
            values['PLAYABLE_E1M1_VM_PBR_DISPATCH'] = 1
        qc_data = example / 'Data'
        ai_source = castle_source = None
        ai_placement = layout.placements.get((module, AI_BLOCK_SEGMENT))
        if MAP_NAMES[module] == 'e1m2' and same_dispatch_bank:
            gameplay = json.loads((qc_data / 'QuakeBSPQuakeCGameplay.json').read_bytes())
            castle_source = gameplay['sourceStatementByOffset']
        elif ai_placement:
            if not same_dispatch_bank:
                raise ValueError('AI block entries require the linked VM dispatch bank')
            gameplay = json.loads((qc_data / 'QuakeBSPQuakeCGameplay.json').read_bytes())
            ai_source = gameplay['sourceStatementByOffset']
        host_vectors = {
            'QC_GLOBAL_FORWARD', 'QC_GLOBAL_UP', 'QC_GLOBAL_RIGHT',
            'QC_GLOBAL_TRACE_ENDPOS', 'QC_GLOBAL_TRACE_NORMAL',
        }
        host_globals = [offset + width
                        for name, offset in source_brush.items() if name.startswith('QC_GLOBAL_')
                        for width in range(0, 6 if name in host_vectors else 2, 2)]
        qc_code_bytes = (qc_data / 'QuakeBSPQuakeCCode.bin').read_bytes()
        qc_func_bytes = (qc_data / 'QuakeBSPQuakeCFunctions.bin').read_bytes()
        qc_glob_bytes = (qc_data / 'QuakeBSPQuakeCGlobals.bin').read_bytes()
        patched_functions = b''
        if indexed_functions:
            writable_globals = _writable_quakec_globals(
                tuple(Struct('<4H').iter_unpack(qc_code_bytes)),
                tuple(Struct('<HHHBB8B').iter_unpack(qc_func_bytes)),
                host_globals,
            )
            patched_functions, _ = elide_nonrecursive_quakec_locals(
                qc_code_bytes, qc_func_bytes, qc_glob_bytes,
                host_globals, writable_globals, indexed_functions,
                edicts_data=(qc_data / 'QuakeBSPQuakeCEdicts.bin').read_bytes(),
                grunt_fields_data=(qc_data / 'QuakeBSPQuakeCGruntFields.bin').read_bytes(),
                edict_constants=source_brush,
            )
            files['Data/PlayableQuakeCFunctions.bin'] = patched_functions
        files['Data/PlayableQuakeCCode.i'], vm = linked_quakec_code(
            qc_code_bytes,
            qc_func_bytes,
            qc_glob_bytes,
            host_globals, self_global=source_brush['QC_GLOBAL_SELF'],
            compile_vector_blocks=same_dispatch_bank,
            indexed_functions=indexed_functions, fuse_vector_descriptor_calls=same_dispatch_bank,
            compile_find_target_prefix=same_dispatch_bank, ai_source=ai_source,
            compile_ai_cfg=bool(
                ai_placement and ai_placement.size >= (3800 if castle_source else AI_CFG_RESERVATION)
            ),
            patched_functions=patched_functions, castle_source=castle_source,
            compile_castle_ai=bool(castle_source and ai_placement))
        if vm['sightGate'] is not None:
            values['PLAYABLE_E1M1_LINKED_FIND_TARGET'] = 1
            for k, v in (vm.get('sightGateParams') or {}).items():
                values[f'QC_FIND_TARGET_{k.upper()}'] = v
        if vm['vectorBlocks']:
            values['PLAYABLE_E1M1_LINKED_QC_VECTOR_BLOCKS'] = 1
            files['Data/PlayableQuakeCVectorBlocks.i'] = render_vector_blocks(
                vm['vectorBlocks'], source_brush['QC_GLOBAL_SELF'],
                vm.get('vectorBlockDeadTemps', ()))
        if vm['aiBlocks']:
            values['PLAYABLE_E1M1_LINKED_AI_BLOCKS'] = 1
            files['Data/PlayableQuakeCAINear.i'], files['Data/PlayableQuakeCAIBodies.i'] = vm['aiBlocks']
        if vm['squaredRange']:
            values['PLAYABLE_E1M1_LINKED_RANGE_SQUARED'] = 1
        if vm['castleRange']:
            values['PLAYABLE_E1M2_CASTLE_RANGE'] = 1
            files['Data/PlayableQuakeCCastleRange.i'] = vm['castleRange']
        if vm['literalFields']:
            values['PLAYABLE_E1M1_LINKED_QC_FIELDS'] = 1
            # The roster uses private words after all native and VM fields.
            # The packed initializer writes one word per field offset.
            init = (qc_data / 'QuakeBSPQuakeCGruntFields.bin').read_bytes()
            offsets = Struct(f"<{source_brush['QC_GRUNT_INIT_WORDS']}H").unpack_from(init)
            native = [n for key, n in source_brush.items() if key.startswith('QC_FIELD_')]
            values['PLAYABLE_ACTOR_FIELD_END'] = max(
                vm['fieldEnd'], max(native)+6, max(offsets)+2, source_brush.get('QC_EDICT_FIELD_BYTES', 0))
        if vm['boundedLocals']:
            values['PLAYABLE_E1M1_BOUNDED_QC_LOCALS'] = 1
        if vm['singleScalarArgument']:
            values['PLAYABLE_E1M1_SINGLE_SCALAR_ARG'] = 1
    if MAP_NAMES[module] in ('e1m2', 'e1m3', 'e1m4'):
        values['PLAYABLE_PACKET_VIEW_REUSE'] = 1
    if MAP_NAMES[module] in ('e1m2', 'e1m4'):
        values['PLAYABLE_PACKET_SCREEN_REUSE'] = 1
    values.update(integer_definitions(native_constants(layout.cpu_module_count, tape_boot=tape_boot)))
    include = ['; Derived address contract for one independently linked playable map.',
        '.include "Data/QuakeBSPPlayableSpriteStream.i"',
        '; Pointer-bearing Data was relocated before this module was assembled.',
        '.ifndef __QUAKE_PLAYABLE_LAYOUT_I__', '__QUAKE_PLAYABLE_LAYOUT_I__ = 1']
    if visibility_stream is not None:
        plan, offset = visibility_stream
        files['Data/QuakeBSPPlayableVisibility.i'] = plan.include(offset)
        include.append('.include "Data/QuakeBSPPlayableVisibility.i"')
    if options['stream_world_coordinates']:
        from snes_tooling.quake.quake_playable_world_coordinates import WORLD_FACES_FILE, coordinate_include
        coordinates = coordinate_include(layout, module)
        affine = getattr(layout, 'world_affine_uv', {}).get(module)
        if affine is not None:
            coordinates += affine.assembly()
            if affine.descriptor_bytes:
                bank, address = gsu_address(layout.affine_descriptor_offsets[module])
                values.update(WORLD_AFFINE_DESCRIPTOR_ROM_BANK=bank,
                              WORLD_AFFINE_DESCRIPTOR_ROM_ADDRESS=address)
            raw_contours = getattr(layout, 'raw_world_contours', {}).get(module)
            if raw_contours is not None:
                from snes_tooling.quake.quake_playable_raw_contours import RAW_CONTOUR_MARKER
                bank, address = gsu_address(raw_contours.directory_offset)
                values.update(WORLD_RAW_CONTOUR_DIRECTORY_BANK=bank,
                              WORLD_RAW_CONTOUR_DIRECTORY_ADDRESS=address,
                              WORLD_RAW_CONTOUR_MARKER=RAW_CONTOUR_MARKER)
            faces = raw_contours.faces if raw_contours is not None else affine.faces
            planes = (example/'Data'/WORLD_FACE_PLANES_FILE).read_bytes()
            files['Data/' + WORLD_FACES_FILE] = inline_axial_face_flags(
                faces, planes,
                mode_mask=affine.mode_mask, count_mask=affine.count_mask)
            values['PLAYABLE_AXIAL_FACE_FLAGS'] = 1
            if MAP_NAMES[module] in AXIAL_BOUND_MAPS:
                values['PLAYABLE_AXIAL_FACE_BOUNDS'] = 1
            if module in getattr(layout, 'compact_face_planes', {}):
                packed = compact_face_planes(files['Data/' + WORLD_FACES_FILE], planes)
                if packed != layout.compact_face_planes[module] or MAP_NAMES[module] in AXIAL_BOUND_MAPS:
                    raise ValueError("linked compact plane format differs from layout")
                files['Data/PlayableWorldFacePlanes.bin'] = packed
                values['PLAYABLE_COMPACT_FACE_PLANES'] = len(packed)
        files['Data/QuakeBSPPlayableWorldCoordinates.i'] = coordinates
        include.append('.include "Data/QuakeBSPPlayableWorldCoordinates.i"')
    if MAP_NAMES[module] in ('start', 'e1m1', 'e1m2'):
        values['PLAYABLE_RECTANGULAR_POT_SAMPLER'] = 1
        # Resident world and packed brush samples both decode to $C0..$FF.
        values['PLAYABLE_SIGNED_LIGHTMAP_INTERPOLATION'] = 1
        values['PLAYABLE_LIGHTMAP_ZERO_T'] = 1
    if empty_composed:
        values['PLAYABLE_LAZY_WORLD_LIGHTMAP'] = 1
    if lightmap_plan is not None:
        if MAP_NAMES[module] == 'e1m2':
            values['PLAYABLE_SAME_T_LIGHTMAP_BLOCK'] = 1
        # Both the streamed world grids and packed brush grids decode to $C0–$FF.
        if MAP_NAMES[module] in ('e1m2', 'e1m3', 'e1m4'):
            values['PLAYABLE_SIGNED_LIGHTMAP_INTERPOLATION'] = 1
            values['PLAYABLE_LIGHTMAP_ZERO_T'] = 1
        offsets = []
        for name, chunk in zip(WORLD_LIGHTMAP_SAMPLES[:len(lightmap_plan.chunks)], lightmap_plan.chunks, strict=True):
            placement = layout.placements.get((module, name))
            if placement and (placement.storage != 'msu' or layout.spans[module, name].payload != chunk):
                raise ValueError("world lightmap carrier disagrees with its canonical MSU plan")
            index = len(offsets)
            offsets.append(layout.expanded_lightmaps[module, index][0] if placement else None)
        files['Data/QuakeBSPPlayableWorldLightmap.i'] = lightmap_plan.include(tuple(offsets))
        include.append('.include "Data/QuakeBSPPlayableWorldLightmap.i"')
        resident = getattr(layout, 'resident_world_lightmaps', {}).get(module)
        directory = 'Data/QuakeBSPWorldLightmapDirectory.bin'
        if resident is not None:
            plan, offset = resident
            files[directory] = plan.relocate((example / directory).read_bytes(), *gsu_address(offset))
            values['PLAYABLE_RESIDENT_WORLD_LIGHTMAPS'] = 1
        if lightmap_plan.compact_directory:
            if resident is not None:
                values['PLAYABLE_RESIDENT_GRID_BANK'] = gsu_address(offset)[0]
                files[directory] = compact_stream_directory(files[directory])
            else:
                files[directory] = lightmap_plan.compact_directory
            scene = 'Data/QuakeBSPScene.i'
            text = _replace_scalar(files[scene].decode('utf-8'), 'BSP_WORLD_LIGHTMAP_DIRECTORY_BYTES',
                                   len(lightmap_plan.compact_directory))
            stride = len(lightmap_plan.compact_directory) // lightmap_plan.face_count
            files[scene] = _replace_scalar(text, 'BSP_WORLD_LIGHTMAP_DIRECTORY_RECORD_BYTES', stride).encode('utf-8')
    if module in getattr(layout, "intermission", {}):
        values["INTERMISSION_SEEK"] = 64 + 2 * layout.intermission[module][1]
        if hasattr(layout, "panel_chr"):
            payload, offset = layout.panel_chr
            values["PANEL_CHR_SEEK"] = 64 + 2 * offset
            values["PANEL_CHR_BYTES"] = len(payload)
            values["PANEL_Y_OFFSET"] = PANEL_Y_OFFSET
            code = _placement(layout, module, "BSP_CPU_PANEL")
            values["PANEL_CODE_SEEK"] = 64 + 2 * code.offset
            values["PANEL_CODE_BYTES"] = code.size
            values["PANEL_META_BYTES"] = len(layout.intermission[module][0])
    if hasattr(layout, "lightmap_colormap_stream"):
        values["PLAYABLE_LIGHTMAP_COLORMAP_SEEK"] = 64 + 2 * layout.lightmap_colormap_stream[1]
    if module in getattr(layout, "map_sound_streams", {}):
        sound_payload, sound_offset = layout.map_sound_streams[module]
        values["PLAYABLE_MAP_SOUND_SEEK"] = 64 + 2 * sound_offset
        values["PLAYABLE_MAP_SOUND_BYTES"] = len(sound_payload)
    if module in getattr(layout, "weapon_sound_streams", {}):
        ws_payload, ws_offset = layout.weapon_sound_streams[module]
        values["PLAYABLE_WEAPON_SOUND_SEEK"] = 64 + 2 * ws_offset
        values["PLAYABLE_WEAPON_SOUND_BYTES"] = len(ws_payload)
    smp_placement = layout.placements.get((module, "SMPCODE"))
    if smp_placement is not None and smp_placement.storage == "msu":
        values["PLAYABLE_SMPCODE_SEEK"] = 64 + 2 * smp_placement.offset
        values["PLAYABLE_SMPCODE_BYTES"] = smp_placement.size
    if module in getattr(layout, "fine_support_offsets", {}):
        values["PLAYABLE_FINE_FOOTING_SEEK"] = 64 + 2 * layout.fine_support_offsets[module]
        values["PLAYABLE_FINE_FOOTING_BYTES"] = len(layout.fine_support[0])
    if module in getattr(layout, "castle_lights", {}):
        from snes_tooling.quake.quake_castle_lights import CASTLE_COLORS
        castle, _ = layout.castle_lights[module]
        values["CASTLE_GRID_BANK"] = gsu_address(castle.rom_offset)[0]
        values["CASTLE_LIGHT_STRIDE"] = castle.grid_stride
        values["CASTLE_FLAT_COLORS"] = cpu_address(castle.rom_offset)
        values["CASTLE_COLOR_BYTES"] = CASTLE_COLORS
    switched = getattr(layout, "switchable_lights", {}).get(module)
    if switched:
        from snes_tooling.quake.quake_switchable_lights import fluorescent_color_patch

        lights, colors, offset = switched
        patch = fluorescent_color_patch(colors)
        if 0 < len(patch) <= 156:  # Free bytes in the E1M1 QuakeC CPU bank.
            files["Data/QuakeBSPFluorescentFlat.bin"] = patch
            values["SWITCHED_FLAT_PATCH_BYTES"] = len(patch)
        values["PLAYABLE_SWITCHED_LIGHTS"] = 1
        values["SWITCHED_LIGHT_STRIDE"] = lights.stride
        values["SWITCHED_COLOR_SEEK"] = 64 + 2 * offset
        values["SWITCHED_GRID_SEEK"] = 64 + 2 * (offset + len(colors))
        values["SWITCHED_GRID_DIRECTORY"] = cpu_address(layout.switched_grid_directory[module])
    scene_values = integer_definitions(files['Data/QuakeBSPScene.i'].decode('utf-8'))
    if MAP_NAMES[module] in ("e1m1", "e1m2") and (module, "BSP_CPU_PICKUP_PALETTE") in layout.placements:
        from snes_tooling.quake.alias_package import constants
        files["Data/PlayablePickupCells.bin"] = pickup_cells(
            constants(example / "Data/QuakeBSPScene.i"), constants(example / "Data/QuakeBSPBrushAssets.i"))
        values["PLAYABLE_PICKUP_CELLS"] = 1
    for name, value in sorted(values.items()):
        if name in scene_values:
            if scene_values[name] != value:
                raise ValueError(f'{name}: layout {value:#x} disagrees with relocated scene {scene_values[name]:#x}')
            include.append(f'.assert {name} = ${value:X}, lderror, "Playable layout disagrees with relocated scene: {name}"')
        else:
            include.append(f'{name} = ${value:X}')
    include += ['.endif', '']
    files['Data/PlayableLayout.i'] = '\n'.join(include).encode('ascii')
    for suffix in ('s', 'sgs', 's700'):
        if (example/f'quake.{suffix}').is_file():
            files[f'quake-playable.{suffix}'] = (
                '; Derived playable module; conventional live renderer.\n'
                + ('.include "Data/PlayableLayout.i"\n' if suffix != 's700' else '')
                + f'.include "quake.{suffix}"\n'
                + ('.include "quake/Fx3MoverTail.sgs"\n'
                   if mover_tail is not None and suffix == 'sgs' else '')).encode('ascii')
    return ModulePreparation(files, paths, dict(schema='quake-playable-link-preparation-v1',
        module=module, files=len(files), separateSegmentFiles=len(paths), relocation=derived.report,
        materialPool=material_plan.report() if material_plan is not None else None,
        emptyAliasCompaction=empty_alias,
        textureCompaction=texture_compaction,
        structuralCompaction=structural_compaction,
        remainingLocationContracts=remaining_address_contracts(example),
        cpuBankCopyBytes=HALFBANK, nativeHeaderStart=0x80FFB0+module*0x10000,
        nativeVectorsStart=0x80FFE0+module*0x10000,
        elapsedSeconds=round(time.monotonic()-started, 6)))
