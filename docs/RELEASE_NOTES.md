# SNES Quake release notes

[v0.2.0 E1M2](#v020-e1m2) · [v0.1.2 Windows build update](#v012-windows-build-update) · [v0.1.1 performance update](#v011-performance-update) · [v0.1.0 playable preview](#v010-playable-preview) · [v0.0.3 renderer demo](#v003-renderer-demo)

## v0.2.0 E1M2

Play E1M2 from the opening drop to the slipgate into E1M3 on
Easy, Normal, Hard or Nightmare. The game starts on Easy. Pick a difficulty
in START or use **Skill** in the [level menu](../README.md#controls).

- **Monsters.** Grunts, Ogres, Fiends and Scrags join the Knights. Enemies
  patrol E1M2, respond to triggers and teleport into ambushes. Watch
  for bouncing Ogre grenades and collect backpacks from fallen enemies.
- **Machinery and secrets.** Shoot switches, raise the bridge and use the
  silver key to reach the exit. Doors, trains and the lift move as you play.
  The spike trap and a passage change on Hard and Nightmare. Each of the
  three secrets counts once, even if you return.
- **Pickups.** Find health, armor, shells, nails, the Super Shotgun and Quad
  Damage. To use the nails, bring a Nailgun from E1M1. A direct start in
  E1M2 gives you a fresh loadout.
- **Scenery and sound.** Torches flicker, switches and health boxes animate,
  and teleporters produce fog and an arrival sound. Doors, lifts and monsters
  have positional sounds.
- **Campaign.** After E1M1 and E1M2, the results screen shows your time,
  kills and secrets. Wait two seconds, then press **L** (jump) or **R**
  (attack) to start the next map. Either SNES mouse button also works.
  You keep your weapons, armor and ammunition. If you have fewer than
  25 shells, you start with 25. Health below 50 rises to 50 and health
  above 100 drops to 100. Keys, active Quad Damage and secret counts reset.

[Build the game](../README.md#build-from-source) and keep the ROM, matching
MSU file and all generated PCM tracks together. The track numbers have gaps.

### E1M1 performance in v0.2.0

On the Normal E1M1 route, Full X2 improved from 3.44 to 5.47 FPS.
Flat X2 improved from 5.05 to 9.14 FPS.

We replayed the same 3,411 ticks of controller input on
[**v0.1.2**](https://github.com/pisiiki/snes_quake/releases/tag/v0.1.2)
and **v0.2.0**. Both builds entered E1M2 in all four configurations shown
below. We used the same instrumented MesenCE build with native defaults
and the GSU fixed at **100%**.
Render FPS counts new frames displayed per emulated second. Simulation Hz
counts completed gameplay steps per emulated second. Percentage changes use
the unrounded rates.

| Mode | v0.1.2 render FPS | v0.2.0 render FPS | Render change | v0.1.2 simulation Hz | v0.2.0 simulation Hz | Simulation change |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Full X2 | 3.438 | 5.468 | +59.07% | 10.564 | 15.201 | +43.90% |
| Flat X2 | 5.047 | 9.143 | +81.16% | 10.491 | 14.642 | +39.57% |
| Full X3 | 4.027 | 6.859 | +70.35% | 10.573 | 15.202 | +43.78% |
| Flat X3 | 5.502 | 9.260 | +68.32% | 10.639 | 15.063 | +41.59% |

### E1M2 performance in v0.2.0

The longer E1M2 run establishes a new baseline. On Normal
with Always Run enabled, it covers 14,157 input ticks and 4,719 gameplay
steps at **100% GSU**. The longest frame measures elapsed emulated time
from the start of rendering to the completed composite image.

| Mode | Render FPS | Simulation Hz | Longest frame |
| --- | ---: | ---: | ---: |
| Full X2 | 6.242 | 19.003 | 373.9 ms |
| Flat X2 | 12.160 | 19.166 | 287.3 ms |
| Full X3 | 8.808 | 19.279 | 282.0 ms |
| Flat X3 | 17.802 | 19.189 | 209.4 ms |

### Known limitations in v0.2.0

- E1M3 has no active monsters. Knights are the only active enemies in E1M4.
  Neither map has health packs. Inventory resets when you enter E1M4.
- E1M4 can slow down substantially at the default GSU speed.
- The preview ends at the E1M4 results screen. E1M5 and the other episodes
  are unavailable.
- FXPak Pro / Mk. III compatibility is unverified. For emulation, use a
  [MesenCE development build](https://github.com/nesdev-org/MesenCE#development-builds)
  with FX3 and MSU-1 support.

## v0.1.2 Windows build update

Run `build.cmd` from the Windows source folder. The launcher checks the build
tools, offers to install the missing prerequisites, and uses a short asset cache
path. It prints each map's progress on a separate line and shows a dot every ten
seconds during asset generation. See the [build instructions](../README.md#build-from-source).

## v0.1.1 performance update

On the Normal E1M1 route at 100% GSU, all four modes now average over 10 gameplay steps per second. Flat X3 more than triples its frame rate, from 1.73 to 5.50 FPS.

- **Performance.** START and E1M1 run more gameplay and collision checks while the Super FX draws the world. The Full renderer can process overdue input between rendering jobs. At X3, the SNES can now transfer a frame in two vertical blanks across all five maps.
- **Rendering fixes.** E1M2 no longer shows bright specks or missing wall details in Full X2. The Flat X2 renderer now draws pickups with the correct colors. The HUD stays intact during muzzle flashes.
- **START.** The hub adds crucified zombies, torch flames, lava, fireballs, animated portals, and the original water and wind ambience. Lava damages the player and tints the screen. The death view lowers and tilts, and the Easy portal no longer freezes the game.
- **E1M1.** Dogs use all 86 original animation frames and recover from leaps into walls and ceilings. Grunt voices fade with distance. This update also fixes sound corruption and a freeze when collecting shells with the nailgun equipped.
- **E1M4.** Both lifts and the silver key work on the tested route to the results screen. The five-map build ends there, before E1M5.
- **Weapons and text.** All four first-person weapons use hardware sprites at both scales and bob as you move. The axe keeps its original viewpoint and alternate swings. The pause menu, centered messages, and E1M1 pickup notices use Quake’s shaded lettering.

Build the ROM and MSU-1 files locally from the included original Quake 1.06 shareware ZIP. See the [build instructions](../README.md#build-from-source) and the [reference engine guide](../src/reference_renderer/README.md).

### E1M1 performance

Both builds completed the same Normal E1M1 input recording and entered E1M2. We measured the [tagged v0.1.0 release](https://github.com/pisiiki/snes_quake/releases/tag/v0.1.0) and v0.1.1 in the same MesenCE build with native defaults and the GSU fixed at 100%. Render FPS counts fresh frames displayed per emulated second. Simulation Hz counts completed gameplay steps per emulated second. Percentage changes use unrounded rates.

| Mode | v0.1.0 render FPS | v0.1.1 render FPS | Render change | v0.1.0 simulation Hz | v0.1.1 simulation Hz | Simulation change |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Full X2 | 2.000 | 3.426 | +71.30% | 5.876 | 10.557 | +79.66% |
| Flat X2 | 3.041 | 5.047 | +65.97% | 5.437 | 10.491 | +92.97% |
| Full X3 | 1.352 | 4.027 | +197.89% | 5.630 | 10.575 | +87.82% |
| Flat X3 | 1.728 | 5.502 | +218.40% | 5.711 | 10.639 | +86.27% |

### Known limitations in v0.1.1

- The preview ends at E1M4. E1M2 and E1M4 have knights as their only active enemies. E1M3 has no active monsters.
- Health packs are available only in E1M1. Health, armor, weapons and ammunition carry over only from E1M1 to E1M2.
- FXPak Pro / Mk. III compatibility is unverified. For emulation, use a [MesenCE development build](https://github.com/nesdev-org/MesenCE#development-builds) with FX3 and MSU-1 support.

## v0.1.0 playable preview

SNES Quake moves from the E1M3 renderer demo to an early playable port. Choose a
skill in START and enter E1M1 through the Episode 1 portal. The five included
maps are START and E1M1–E1M4. Proper gameplay is currently available in START
and E1M1.

- **Gameplay.** Supported QuakeC routines drive monsters, pickups, doors, and
  lifts. Play with the SNES controller and optional SNES Mouse. The ROM now
  runs live gameplay in place of the prerecorded `.dem` scheduler.
- **Rendering.** Choose Textures + Lightmaps, Flat, or Lightmaps at X2
  (128×100) or X3 (85×67). The HUD stays at full resolution, and hardware
  sprites draw the first-person weapon. The playable renderer retires X3 WARP.
- **Streaming and audio.** MSU-1 streams code and assets and plays selected
  sounds in stereo alongside the SNES sound engine.
- **Reference engine.** The optional C++ desktop application can run gameplay,
  record and replay tapes, and help compare state and rendered frames with the
  ROM. Its local asset tools use the same PAK and generated cartridge package.
  [Reference renderer build guide](../src/reference_renderer/README.md)

Follow the [build instructions](../README.md#build-from-source) to install the
pinned dependencies and run `python build.py`. The build verifies and extracts
the original bundled Quake 1.06 shareware ZIP. Keep the generated
`snes_quake.sfc`, `snes_quake.msu`, and all 24 PCM tracks together. See the
[third-party notices](THIRD_PARTY.md) for game data and dependency terms.

Fresh Windows and Ubuntu builds both produced cartridges that booted to START
in stock MesenCE. The gameplay and renderer-feature videos use a 300% emulator
GSU clock. FXPak Pro / Mk. III compatibility is still unverified.

## v0.0.3 renderer demo

These historical notes cover the E1M3 renderer demo. The original notes are
available from the [v0.0.3 tag](https://github.com/pisiiki/snes_quake/blob/v0.0.3/docs/RELEASE_NOTES.md).

### Changes since v0.0.2

- **SNES Mouse support:** look around in Fly mode and use the left/right buttons to move forward/back. Optional WASD movement works alongside mouse look; see [mouse setup and controls](https://github.com/pisiiki/snes_quake/blob/v0.0.3/README.md#mouse-look-and-movement).
- **X3 and X3 WARP:** render at 85×74 and reproject frames using Mode 7 and HDMA, with warp transforms updated at 30 Hz. X3 Warp parameters have been retrained for the updated renderer and display timing.
- **Smoother replay data:** camera and moving entities are sampled at 30 Hz, with entity interpolation and explicit handling of cuts and animation poses.
- **Rendering performance improvements:** see the current qualified measurements below. Changes in replay cadence prevent a direct FPS percentage comparison with v0.0.2.
- **Broader CPU compatibility:** Windows and Linux source builds now use SSE2 lighting tools; AVX2 is no longer required.
- **Updated demonstrations:** separate realtime X2 and X3 WARP videos, refreshed screenshots and clearer mouse/build instructions.

### v0.0.2 baseline

- E1M3 rendering at X2 (128×112), with textures, lightmaps, sky, liquids and moving level geometry.
- Monsters, items and sprite effects, with realtime sound and ordered or realtime demo playback.
- Fly-camera exploration and the in-ROM rendering/settings menu.
- Desktop reference-renderer controls, image comparisons and qualified performance measurements.

### Qualified performance

**Default realtime demo playback: 2.832 fresh FPS.**
Across the full E1M3 demo, the current ROM produces 210 new
images over 4,456 emulated NTSC display frames, with
textures, lighting, moving level objects, monsters, items and sound enabled.
Playback stays on time: it skips scene updates when rendering cannot keep up,
with 0 ticks of measured playhead drift.

The separate ordered benchmark completes 223 fresh
presentations in 5,069 emulated NTSC display frames across the full
step-by-step playback test: **2.644 cold-run fresh FPS** with
the same rendering features enabled. After the first presentation, the remaining
222 transitions complete in 5,002
frames, or **2.667 sustained fresh FPS**.

Fresh FPS counts newly completed framebuffers per emulated SNES second;
repeated display frames do not count. Emulator fast-forward changes wall-clock
test time, not these emulated results. Demo camera and entity data are sampled
at 30 Hz, and warp transforms update at 30 Hz; NTSC display refresh is about
60 Hz. These rates do not measure newly completed framebuffers.
The 3 Hz selection schedule chooses
camera poses and is not the renderer frame rate.

### Known limitations

- This is a renderer demonstration, not a complete Quake game port.
- The included content path is the shareware demo1.dem on maps/e1m3.bsp; gameplay, AI, save games, networking, and the Quake console are not implemented.
- Rendering offers X2 (128x112) and X3 (85x74) indexed color at a 256x224 display. X3 warp smooths camera movement but does not increase completed-frame detail or animate entities between rendered frames. Detail and frame rate vary with scene complexity.
- Interactive fly mode is a development camera and does not provide Quake movement or collision semantics.

### Compatibility

- Run quake.sfc with the current [MesenCE development build](https://github.com/nesdev-org/MesenCE#development-builds).
- Source builds have been verified on Windows and Ubuntu Linux; see [building instructions](https://github.com/pisiiki/snes_quake/blob/v0.0.3/docs/BUILDING.md).
