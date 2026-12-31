"""Report ld65 memory-area headroom across playable Quake modules."""
from __future__ import annotations

import argparse
import json
import re
import sys
import time
from collections import defaultdict
from pathlib import Path

_MEM_RE = re.compile(
    r"^\s*([A-Za-z0-9_]+)\s*:\s*.*?\bsize\s*=\s*(\$[0-9A-Fa-f]+|0x[0-9A-Fa-f]+|\d+)",
)
_SEG_CFG_RE = re.compile(
    r"^\s*([A-Za-z0-9_]+)\s*:\s*(.*)$",
)
_KV_RE = re.compile(r"\b(load|run)\s*=\s*([A-Za-z0-9_]+)")
_DMAP_SEG_RE = re.compile(
    r"^([A-Za-z0-9_]+)\s+([0-9A-Fa-f]{6})\s+([0-9A-Fa-f]{6})\s+([0-9A-Fa-f]{6})\s+([0-9A-Fa-f]+)$"
)


def _parse_int(token: str) -> int:
    if token.startswith("$"):
        return int(token[1:], 16)
    return int(token, 0)


def parse_map_cfg(cfg_text: str) -> tuple[dict[str, int], dict[str, tuple[str | None, str | None]]]:
    areas: dict[str, int] = {}
    seg_areas: dict[str, tuple[str | None, str | None]] = {}
    section: str | None = None
    for raw in cfg_text.splitlines():
        line = raw.split("#", 1)[0].strip()
        if not line:
            continue
        if line.startswith("MEMORY"):
            section = "MEMORY"
            continue
        if line.startswith("SEGMENTS"):
            section = "SEGMENTS"
            continue
        if line.startswith("}"):
            section = None
            continue
        if section == "MEMORY":
            m = _MEM_RE.match(line)
            if m:
                areas[m.group(1)] = _parse_int(m.group(2))
        elif section == "SEGMENTS":
            m = _SEG_CFG_RE.match(line)
            if m:
                kvs = dict(_KV_RE.findall(m.group(2)))
                seg_areas[m.group(1)] = (kvs.get("load"), kvs.get("run"))
    return areas, seg_areas


def parse_dmap_segments(dmap_text: str) -> dict[str, int]:
    sizes: dict[str, int] = {}
    in_seg = False
    for raw in dmap_text.splitlines():
        line = raw.strip()
        if line == "Segment list:":
            in_seg = True
            continue
        if not in_seg:
            continue
        if not line:
            if sizes:
                break
            continue
        m = _DMAP_SEG_RE.match(line)
        if m:
            sizes[m.group(1)] = int(m.group(4), 16)
    return sizes


def analyze_module(module_dir: Path) -> list[dict]:
    cfg_path = module_dir / "src" / "snes_quake" / "Map.cfg"
    dmap_path = module_dir / "quake-playable.dmap"
    if not cfg_path.is_file() or not dmap_path.is_file():
        raise FileNotFoundError(f"Missing Map.cfg or quake-playable.dmap in {module_dir}")
    areas, seg_areas = parse_map_cfg(cfg_path.read_text(encoding="utf-8", errors="ignore"))
    seg_sizes = parse_dmap_segments(dmap_path.read_text(encoding="utf-8", errors="ignore"))

    used_by_area: dict[str, int] = defaultdict(int)
    segs_by_area: dict[str, list[str]] = defaultdict(list)
    for seg_name, size in seg_sizes.items():
        load_area, run_area = seg_areas.get(seg_name, (None, None))
        for area in {a for a in (load_area, run_area) if a}:
            used_by_area[area] += size
            if size > 0:
                segs_by_area[area].append(f"{seg_name}({size})")

    rows: list[dict] = []
    for area, cap in areas.items():
        used = used_by_area.get(area, 0)
        if used == 0:
            continue
        free = cap - used
        pct = (used / cap * 100.0) if cap else 100.0
        rows.append(
            {
                "area": area,
                "capacity": cap,
                "used": used,
                "free": free,
                "percent": round(pct, 2),
                "segments": sorted(segs_by_area.get(area, [])),
            }
        )
    rows.sort(key=lambda r: (r["free"], -r["percent"], r["area"]))
    return rows


def inspect_package(
    package_dir: Path,
    *,
    maps: list[str] | None = None,
    areas: list[str] | None = None,
    max_free: int | None = None,
) -> dict:
    modules_root = package_dir / "modules"
    if not modules_root.is_dir():
        raise FileNotFoundError(f"Modules directory not found: {modules_root}")
    map_names = maps or sorted(p.name for p in modules_root.iterdir() if p.is_dir())
    area_filters = [a.upper() for a in areas] if areas else None

    result: dict[str, list[dict]] = {}
    for name in map_names:
        rows = analyze_module(modules_root / name)
        if area_filters:
            rows = [r for r in rows if any(f in r["area"].upper() for f in area_filters)]
        if max_free is not None:
            rows = [r for r in rows if r["free"] <= max_free]
        result[name] = rows
    return {"schema": "quake-segment-headroom-v1", "package": str(package_dir), "maps": result}


def main(argv: list[str] | None = None) -> int:
    started = time.monotonic()
    ap = argparse.ArgumentParser(description="Inspect ld65 memory-area headroom for playable Quake modules.")
    ap.add_argument("--package", required=True, type=Path, help="Playable package directory (containing modules/)")
    ap.add_argument("--maps", nargs="*", default=None, help="Map names to inspect (default: all)")
    ap.add_argument("--areas", nargs="*", default=None, help="Substring filters on memory area names")
    ap.add_argument("--max-free", type=int, default=256, help="Show areas with <= N free bytes (default: 256; -1 for all)")
    ap.add_argument("--json", type=Path, default=None, help="Optional JSON output path")
    args = ap.parse_args(argv)

    max_free = None if args.max_free < 0 else args.max_free
    report = inspect_package(args.package, maps=args.maps, areas=args.areas, max_free=max_free)
    elapsed = time.monotonic() - started
    report["elapsedSeconds"] = round(elapsed, 3)

    if args.json:
        args.json.parent.mkdir(parents=True, exist_ok=True)
        args.json.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")

    for name, rows in report["maps"].items():
        print(f"=== {name} ({len(rows)} matching areas) ===")
        for r in rows:
            segs = ", ".join(r["segments"][:5])
            if len(r["segments"]) > 5:
                segs += f", +{len(r['segments']) - 5} more"
            print(
                f"  {r['area']:26s} free={r['free']:6d} B  "
                f"used={r['used']:6d}/{r['capacity']:6d} ({r['percent']:5.1f}%)  [{segs}]"
            )
    print(f"Segment headroom check done (elapsed={elapsed:.3f}s)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
