# SNES Quake reference renderer

The desktop reference engine renders Quake and runs the port's gameplay rules.

## Build

Install Git, Python 3.13, CMake 3.25 or later, Ninja, and a C++23 compiler.
On Windows, install the Visual Studio C++ desktop workload. On Linux, install
your distribution's development libraries for X11, Wayland, EGL, XKB and IBus
for SDL3. The build fetches the pinned vcpkg dependencies.

Use the [cartridge build environment](../../README.md#build-from-source).
In these examples, `python` is the interpreter in that virtual environment.
From the repository root, run the build and then the renderer's self-test.

```sh
python tools/commands/snes_quake/build_quake_bsp_reference.py
out/reference_renderer/release/quake_bsp_reference_renderer --self-test
```

On Windows, append `.exe` to `quake_bsp_reference_renderer`.

## Run gameplay

The standalone cartridge build extracts `out/shareware/PAK0.PAK` from the
included ZIP. Use that PAK and the generated build report to prepare the
reference engine's gameplay inputs.

```sh
python build.py
python tools/commands/snes_quake/recover_quake_gameplay_aliases.py --snes-package out/snes_quake/playable/snes_quake-build.json --output out/reference_renderer/production-render-assets
python tools/commands/snes_quake/export_quake_gameplay_assets.py --pak out/shareware/PAK0.PAK --production-aliases out/reference_renderer/production-render-assets/production-aliases.json --output out/reference_renderer/gameplay-assets
out/reference_renderer/release/quake_bsp_reference_renderer --gameplay --pak out/shareware/PAK0.PAK --gameplay-assets out/reference_renderer/gameplay-assets/gameplay-maps.json --gameplay-map start
```

If you build the cartridge with `--pak`, use that same PAK path for the
reference asset export and renderer.

Check **God mode** beside **Difficulty** to inspect a live scene without
taking damage. Combat, animation and texture streaming continue. Enabling
it after death restores 100 health at the same spot. It starts off, stays
selected across map changes and is suspended during tape recording and
playback.

Pause with **P** and toggle **Mipmaps** beside **Rendering mode** to compare
the same view. The checkbox starts off. Both textured modes can use the
four images stored in each BSP world texture, from full size down to one
eighth of each dimension. Sky, water, lava, slime and teleporter faces
use the same selection rule as walls. Lightmaps, moving brushes and
actors keep their original detail selection. The setting affects the desktop
preview only and is independent of tape playback.

Check **Frame textures** to see a live BSP texture list beside the view.
Pause to freeze it, or move around to see new entries highlighted in green.
Each row shows one texture ID and mip level at its native size, one
screen pixel per texel. Scroll to see larger images. Hover over the image
or name for the same 1:1 view and the number of BSP pixels it covers.
The total counts each indexed image once at one byte per texel. A texture
used at two levels contributes both images. It includes sky, liquids and
brushes that own pixels after opaque drawing, before sprites, the weapon
and HUD. It excludes lightmaps, palette data, padding and cache transfers.
Untextured and baked face colors show zero bytes.

The panel simulates a fully associative **LRU cache** starting at 32 KiB.
Drag the slider, Ctrl+click to type a capacity from 0 to 256 KiB, or
use **−** and **+** for 1 KiB steps. **Reset** and capacity changes start
empty and process the displayed frame once. Pause before resizing to
compare the same view. A paused UI redraw leaves all measurements frozen.

- **Frame** lists this view's requests. Each distinct catalog, texture ID
  and sampled mip counts once. **Hit** means the image was resident when
  the frame began. **Requested** sums the indexed bytes of misses only.
  The graph tracks the last 120 rendered frames, newest on the right.
  Hover for counts, mip reductions, evictions and oversized images.
- **Cached** shows residency after the requests finish. **Resident**
  also shows **Idle** mips retained from earlier frames. A hit can be
  evicted later in the same frame.
- Both modes free space by reducing cached images before dropping them.
  Reduce M0 to M1, then M1 to M2, then M2 to M3, oldest first within
  each pass. Skip missing levels. A smaller mip already in RAM is reused.
  Discard an image at its last available level only after the other
  eligible images have reached theirs. This models local reduction using
  Quake's original smaller images as the result, with no transfer cost.
  It does not estimate the CPU time to generate one on the console.
- In the default instant mode, each frame refreshes all hits, then admits
  misses. Catalog, texture ID and mip order break ties in each group.
  An identical repeated frame keeps its balanced working set. Missing
  ideal images still count toward that frame's demand.
  An image larger than the capacity counts as a miss each
  time without evicting anything. Zero capacity bypasses every request.

Closing the panel, changing or restarting a map, starting a fresh gameplay
script, seeking or looping a demo resets residency. The selected settings
persist. Instant mode leaves the scene unchanged.

### Simulating MSU-1 texture loads

Check **MSU-1** in **Frame textures** to start with empty RAM. Enable
**Mipmaps** so the same material can appear at different levels. Drag
the speed and startup delay sliders or Ctrl+click to enter 0–2048 KiB/s
and 0–100 ms per image. Zero bandwidth stalls transfers while gameplay
continues. Adjusting either slider preserves progress. Pause and **Reset**
to repeat a cold start, then use **One tick** in gameplay to step through it.

- Each frame requests the original visible mips. Missing images use the
  nearest coarser resident mip of the same texture, otherwise a flat
  palette color, before lighting. The color models one material byte
  derived from the most frequent index in mip 3, or mip 0 if unavailable.
  **Frame** shows the requested images at 1:1. **Draw** shows the
  level currently sampled. **Resident** labels a preview in use as **Prev**.
  Sky layers scroll and turbulent surfaces warp as soon as the first
  preview arrives, even when **Mipmaps** is off and the target is M0.
- Cold loads start at the smallest available Quake mip. For a request
  for M0, the normal order is M3 → M2 → M1 → M0. A resident M2 starts
  refinement at M1. Absent levels are skipped. Multiple surfaces share
  each transfer. Every intermediate costs its full payload and startup
  delay. Brush previews use the original map or model miptex only when
  its name, dimensions and full-resolution pixels match. A fast link
  can complete several levels between rendered frames.
- One serial link spends the startup delay and then moves indexed bytes.
  It reserves the whole destination in the cache. Only complete images
  can be sampled at the next render. Gameplay uses elapsed video ticks
  and demos use unpaused elapsed time. Idle time buys no future transfers.
- **Gap** is the number of levels between the displayed mip and the
  requested one. Flat counts as M4. The largest gap gets the next
  transfer. A wall at M2 needing M0 gets its M1 before a surface at M3
  needing M2. A shared preview takes the largest gap it can improve.
  Each queued step accounts for preceding upgrades, even when several
  finish in one frame. Ties favor coarser images, then more pixels per
  byte, then catalog and texture ID.
- The cache separately plans what fits, admitting coarser mips first.
  At the same level an image with no fallback takes priority over an
  upgrade. A transfer still needed by that plan finishes first. Leaving
  the view cancels partial work. Within a reduction pass, idle images
  go before displayed previews. A tight cache can lose the preview
  during an upgrade or settle on a coarser level.
- Quake's animated textures can cycle faster than one transfer. While a
  numbered frame such as `+0shoot` is visible, the plan keeps room for
  its smallest preview. Once visible textures have room for a first
  image, the plan budgets each upgrade for every numbered frame observed
  while that animation remains visible. This lets several recurring frames
  settle at M1 or M2 instead of repeatedly loading and losing M0. Only
  the visible frames can fetch data. A latched alternate such as `+ashoot`
  releases the numbered animation's allowance.
- **Requested** counts all missing bytes again each frame. **Loaded**
  counts payload bytes moved this frame, including partial transfers.
  **Queue** includes the current transfer. **Coarse** and **Flat** count
  affected BSP pixels. Hover over the progress bar for reserved bytes
  or the history graph to compare demand and delivery on earlier frames.

#### Sharing the link with gameplay

With **MSU-1** enabled, gameplay defaults to **ROM traffic**. Turn it
off to give the entire link to BSP mips. The panel models 5 ROM draws/s
as an adjustable assumption. Set the slider to zero to sample every
rendered frame. Scene reads use the latest pose at most once per desktop
frame. Effects follow gameplay events even between draws and when muted.
Neither setting changes how fast gameplay advances.

**Ask B** counts newly simulated gameplay requests. The BSP row counts
visible missing mip bytes again on each frame. **Sent B** counts bytes
moved in the elapsed interval, including earlier requests and preview
loads. The speed is effective payload after integrity checks. Hover over
the stacked history for a frame's breakdown. **Avg 1s** and **BSP avg**
use elapsed simulation time.

**BSP min** reserves a percentage of the link while BSP mips are queued.
The default 25% gives mips at least 0.50 KiB/s of link time at 2 KiB/s.
Seek delays use that time, so payload delivery can be lower. The simulator
carries fractional bytes between frames. Changing the slider keeps
partial transfers. Zero gives gameplay full priority. At 100%, mips have
first use of the link. With a stalled link neither side makes progress.

Gameplay uses the unreserved share in visibility, UV contour, lightmap,
sprite and effect order. BSP mips can also use spare gameplay capacity.
Once the BSP queue drains, gameplay can use any time left in that frame.
**BSP budget** reflects this allocation after unused time is returned.

Each sampled ROM draw keeps outstanding reads that still match the
requested leaf, UV contour, light grid or sprite raster. Repeated reads
share one pending transfer and keep their place and partial progress.
New draws discard obsolete remainders. Intermediate desktop frames leave
the scene queue intact. **Dropped** sums discarded gameplay bytes over the
last second. Hover over a category for this frame's count. Sent bytes stay
charged and only complete reads populate the simulated scene caches.

- **Cart est.** uses the verified playable package's stream lengths and
  residency flags, exported through production aliases into the gameplay
  manifest. **Legacy est.** uses a dense visibility estimate and assumes
  all contours and most non-E1M1 grids need streaming. Regenerate the
  production aliases and gameplay assets for the cartridge layout.
- A leaf or liquid contact bank change requests one visibility row.
  Screen spans inside the packed face visibility set request coordinates
  and light grids once per face per draw. Local affine coordinates,
  resident grids and grids disabled by the rendering mode cost zero.
  The model uses map-specific contour tags and FIFO grid storage.
- Sprite rasters are charged after screen clipping, before depth rejection.
  The model skips ROM ranges and approximates the map's WRAM caches.
  E1M1 foreground and auxiliary effects use a four-slot estimate. A cue
  keeps its pending read until it completes or a new cue replaces its slot.
- This is a desktop estimate of steady gameplay. It excludes boot and
  level loads, music playback, per-read setup for existing game streams,
  BSP cache bookkeeping, CPU/GSU stalls and bus arbitration. The cartridge
  still uses its existing BSP texture storage.

Use **Record tape** (F7) and **Play tape** (F6) in the gameplay window.
Pass `--gameplay-record-dir out/reference_renderer/gameplay-tapes` to save and
replay recordings from that directory. These controls work in the desktop
renderer. Automated comparisons with the ROM use additional development
tools and benchmark tapes that are outside this source release.

