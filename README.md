# SNES Quake

The final boss of Quake ports is here! It only took 30 years, a new version of
the FX chip, and the singularity to make it possible.

The port is still under heavy development, with plenty of room for
optimization. The five available levels are `start`, `e1m1`, `e1m2`, `e1m3`,
and `e1m4`. Each map has a tested gameplay route through to the next level
or the results screen. Some gameplay is still incomplete.

The game uses FX3 and MSU-1 and runs in MesenCE. Compatibility with
FXPak Pro / Mk. III hardware is unverified. If you can test it, I'd love
to hear how it goes.

The goal is to port the entire game, starting with the demo.

[Play](#play) · [Videos](#videos) · [Screenshots](#screenshots) ·
[Controls](#controls) · [Tech](#tech) · [Build from source](#build-from-source) ·
[Release notes](docs/RELEASE_NOTES.md) · [Thanks](#thanks) · [License](#license) · [Support](#support)

## Videos

Both clips replay the same Easy E1M1 run on Windows at **X2** and **200% GSU**.
The [performance comparison](docs/RELEASE_NOTES.md#e1m1-performance) uses the
Normal route at **100% GSU** for both v0.1.0 and v0.1.1.

<table align="center">
<tr>
<th width="50%">Full X2 · Textures + Lightmaps</th>
<th width="50%">Flat X2</th>
</tr>
<tr>
<td width="50%" valign="top">

https://github.com/user-attachments/assets/88b8869e-1897-4889-9376-e69ac80b009a

</td>
<td width="50%" valign="top">

https://github.com/user-attachments/assets/b29fdf78-7958-445d-ad0f-78611f304d4f

</td>
</tr>
<tr>
<td><a href="https://github.com/user-attachments/assets/88b8869e-1897-4889-9376-e69ac80b009a">snes_quake_e1m1_x2_full_200gsu.mp4</a> (3:16)</td>
<td><a href="https://github.com/user-attachments/assets/b29fdf78-7958-445d-ad0f-78611f304d4f">snes_quake_e1m1_x2_flat_200gsu.mp4</a> (3:17)</td>
</tr>
</table>

## Screenshots

| Textures + Lightmaps | Flat | Lightmaps |
| :---: | :---: | :---: |
| ![Quake lettering over the START entrance, textures + lightmaps](docs/media/start-textures-lightmaps.png) | ![Quake lettering over the START entrance, flat](docs/media/start-flat.png) | ![Quake lettering over the START entrance, lightmaps](docs/media/start-lightmaps.png) |
| ![Grunt and dog from the corner of the water room, with sky overhead, textured and lit](docs/media/e1m1-textures-lightmaps.png) | ![Grunt and dog from the corner of the water room, with sky overhead, flat colors](docs/media/e1m1-flat.png) | ![Grunt and dog from the corner of the water room, with sky overhead, lightmaps only](docs/media/e1m1-lightmaps.png) |
| ![Looking up at the E1M3 exit arch from the courtyard floor, textures + lightmaps](docs/media/e1m3-textures-lightmaps.png) | ![Looking up at the E1M3 exit arch from the courtyard floor, flat](docs/media/e1m3-flat.png) | ![Looking up at the E1M3 exit arch from the courtyard floor, lightmaps](docs/media/e1m3-lightmaps.png) |

## Play

1. [Build the ROM locally](#build-from-source).
2. Keep `snes_quake.sfc`, `snes_quake.msu`, and all 25 numbered
   `snes_quake-*.pcm` tracks together in `out/snes_quake/playable/`.
3. Open `snes_quake.sfc` in a [MesenCE development build](https://github.com/nesdev-org/MesenCE#development-builds).
   Stable release 2.2.1 predates FX3 support. Other emulators need both FX3
   and MSU-1 support.

The cartridge boots into START. Choose a difficulty through the hub's
entrances, then use the Episode 1 portal to enter E1M1. This release includes
**E1M1 The Slipgate Complex**, **E1M2 Castle of the Damned**, **E1M3 The
Necropolis**, and **E1M4 The Grisly Grotto**. The build ends at E1M4's results
screen. The other episode portals display the shareware message.
See [Known limitations](docs/RELEASE_NOTES.md#known-limitations-in-v011)
for differences from the original game.

## Controls

[![Port 1 controller map. D-pad up and down move forward and back. D-pad left and right strafe. X looks up, B looks down, Y looks left, and A looks right. L jumps and R attacks. Select or tap Start to cycle weapons. Hold Start to open the menu. Port 2 SNES Mouse. Move the mouse to look. Left click attacks and right click jumps.](docs/media/controller-map.png)](docs/media/controller-map.png)

In the menu, use **Up/Down** to select a setting and **Left/Right** to change its
value. Close the menu with **B** or **Start** to apply settings. Press **A** on
**Level** or **Restart** to load or restart a map. The selected **Skill** applies
when the map starts.

### SNES mouse in MesenCE

1. Open **Settings → Input**. Keep **Controller 1** as a SNES controller and
   set **Controller 2** to **SNES Mouse**.
2. Click the emulator picture to capture the mouse. Move the mouse to look,
   left-click to attack, or right-click to jump. Use the port 1 controls for
   movement and menu navigation.

## Tech

- **Super FX3 rendering.** The chip draws Quake's 3D levels with
  perspective-correct textures, baked lightmaps, moving doors, scrolling skies,
  and rippling liquids. Choose **Textures + Lightmaps**, **Flat**, or
  **Lightmaps Only**.
- **Display scale.** The **Scale** menu offers X2 (128×100) and X3 (85×67).
  The SNES enlarges the world for its 256×224 display and draws the HUD
  separately at full resolution.
- **QuakeC gameplay.** The SNES CPU runs supported routines from Quake's
  original bytecode for monsters, pickups, and machinery while the FX3 renders.
- **Animated sprites.** The build turns Quake's models into directional,
  animated sprites. The SNES draws all four first-person weapons with hardware
  sprites at both scales.
- **MSU-1 streaming and audio.** The 4 MiB cartridge holds five map modules.
  MSU-1 loads code and E1M1 sprite data on demand and plays selected sounds
  in stereo alongside the SNES's own sound effects.
- **[Reference engine](src/reference_renderer/README.md).** An independent
  desktop C++ implementation models the port's gameplay and rendering.
  During development we replay the same inputs in the reference engine and
  the ROM to compare gameplay state and rendered frames. The source release
  includes the desktop tape recorder and player. Automated ROM comparisons
  require separate tools and benchmark tapes from the development workspace.

## Build from source


Use **x86-64 Windows or Linux** (including WSL), **CPython 3.13**, and Git.
The first build downloads the pinned libSFX toolchain. The build extracts and
verifies `PAK0.PAK` from the included Quake 1.06 shareware ZIP using libarchive.

- **Windows** — Install Visual Studio's **Desktop development with C++**
  workload and MSBuild. Make sure Windows `tar.exe` is on your PATH.
- **Linux** — Install GNU Make, a C compiler and `bsdtar` (the
  `libarchive-tools` package on Debian and Ubuntu). Check that your
  Python 3.13 installation includes `venv`.

Open a terminal in the standalone source directory and run the commands
for your platform. The first command creates a virtual environment.

**Windows PowerShell**

```powershell
py -3.13 -m venv .venv
.\.venv\Scripts\python.exe -m pip install --require-hashes -r requirements.txt
.\.venv\Scripts\python.exe build.py
```

**Linux or WSL**

```sh
python3.13 -m venv .venv
.venv/bin/python -m pip install --require-hashes -r requirements.txt
.venv/bin/python build.py
```

In the examples below, `python` means the same virtual environment's interpreter.

To use a matching original Quake shareware `PAK0.PAK` that you already have,
run `python build.py --pak /path/to/PAK0.PAK`. Use `--shareware /path/to/quake106.zip`
to select a different copy of the original ZIP.

The build writes the cartridge, MSU-1 files, and the build report to
`out/snes_quake/playable/`. The report `snes_quake-build.json` records
input provenance and the map, ROM, and sidecar identities.

## Source and game data

The source release includes the untouched Quake 1.06 shareware archive at
`third_party/quake106/quake106.zip`. The local build generates the ROM, MSU-1
sidecar, and PCM tracks.


## Thanks

- [id Software](https://www.idsoftware.com/) for creating Quake, its worlds,
  art and technology, and releasing the
  [Quake engine source](https://github.com/id-Software/Quake).
- [Limited Run Games](https://limitedrungames.com/) and
  [Randy Linden](https://x.com/RandalLinden) for the
  [FX3 chip and its documentation](https://github.com/LimitedRunGames-Tech/snes-fx3).
- [David Lindecrantz (Optiroc)](https://github.com/Optiroc) for
  [libSFX](https://github.com/Optiroc/libSFX), the SNES development framework
  used by this project.
- [Mesen](https://www.mesen.ca/) creator Sour and the
  [Mesen Community Edition contributors](https://github.com/nesdev-org/MesenCE)
  for the emulator, debugger and Super FX support that make development and
  validation possible.

## License

Independently authored source code, tooling, and documentation use the
[MIT License](LICENSE). Quake assets, images, video, and third-party
dependencies retain their own terms. See the
[third-party notices](docs/THIRD_PARTY.md) for the scope and dependency details.
This is an unofficial Quake project.

## Support

SNES Quake is free and open source. Donations support its continued
development.

Feel free to open an issue with feature requests or suggestions.

Bitcoin (mainnet): [`bc1qza59dja7yjyqtd98y4qwthzpz904mrmrljwdua`](bitcoin:bc1qza59dja7yjyqtd98y4qwthzpz904mrmrljwdua)
