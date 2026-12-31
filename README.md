# SNES Quake

The final boss of Quake ports is here! It only took 30 years, a new version of
the FX chip, and the singularity to make it possible.

In **v0.2.0**, play **E1M2** on all four difficulties, find all three
secrets and take the silver key to the exit.
This preview includes START and E1M1–E1M4. Gameplay in the last two levels
is still incomplete.

The game uses FX3 and MSU-1 and runs in MesenCE. Compatibility with
FXPak Pro / Mk. III hardware is unverified. If you can test it, I'd love
to hear how it goes.

The goal is to port the entire game, starting with the demo.

[Play](#play) · [Videos](#videos) · [Screenshots](#screenshots) ·
[Controls](#controls) · [Tech](#tech) · [Build from source](#build-from-source) ·
[Release notes](docs/RELEASE_NOTES.md#v020-e1m2) · [Thanks](#thanks) · [License](#license) · [Support](#support)

## Videos

Watch the same **v0.2.0** run through **E1M2** on Easy, from the opening
drop to the results screen. Both clips use **X2** at **133% GSU** on
Windows. The [E1M2 performance comparison](docs/RELEASE_NOTES.md#e1m2-performance-in-v020)
uses **100% GSU**.

<table align="center">
<tr>
<th width="50%">Full X2 · Textures + Lightmaps</th>
<th width="50%">Flat X2</th>
</tr>
<tr>
<td width="50%" valign="top">

https://github.com/user-attachments/assets/e06875fe-268e-4fab-94e4-c8f7b8ee16ce

</td>
<td width="50%" valign="top">

https://github.com/user-attachments/assets/b1117c3d-fca3-4bc8-992f-6bdedb7fa774

</td>
</tr>
<tr>
<td><a href="https://github.com/user-attachments/assets/e06875fe-268e-4fab-94e4-c8f7b8ee16ce">snes_quake_e1m2_x2_full_133gsu.mp4</a> (2:41)</td>
<td><a href="https://github.com/user-attachments/assets/b1117c3d-fca3-4bc8-992f-6bdedb7fa774">snes_quake_e1m2_x2_flat_133gsu.mp4</a> (2:40)</td>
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
2. Keep `snes_quake.sfc`, its matching `snes_quake.msu` and **every**
   `snes_quake-*.pcm` file from the same build together in `out/snes_quake/playable/`.
   Gaps in the track numbers are normal. If you move the game, copy the whole folder.
3. Open `snes_quake.sfc` in a [MesenCE development build](https://github.com/nesdev-org/MesenCE#development-builds).
   Stable release 2.2.1 predates FX3 support. Other emulators need both FX3
   and MSU-1 support.

We tested audio on Windows with MesenCE development build `2.2.1+d870944`
at 100% playback and 100% GSU speed. If sound breaks up under load, try
raising **Audio → Latency** from 30 ms to 100 ms. This adds delay, and
you may still hear brief clicks when one sound interrupts another in combat.

You begin in **START** with **Easy** selected. Walk through a difficulty
entrance, then take the Episode 1 portal to **E1M1**. The other episode
portals display the shareware message.

To start directly in **E1M2**, hold **Start** to open the menu. Choose
**Skill** (Easy, Normal, Hard or Nightmare), set **Level** to **E1M2** and
press **A**.

Want to use the nails you find in E1M2? Pick up the Nailgun in E1M1 and
finish the map. Starting E1M2 from the menu leaves you without it.

On the results screen, wait two seconds, then press **L** (jump) or
**R** (attack) to start the next map. With a SNES mouse, click either
button. The preview ends at the **E1M4** results screen.

See [known limitations](docs/RELEASE_NOTES.md#known-limitations-in-v020).

## Controls

[![Port 1 controller map. D-pad up and down move forward and back. D-pad left and right strafe. X looks up, B looks down, Y looks left, and A looks right. L jumps and R attacks. Select or tap Start to cycle weapons. Hold Start to open the menu. Port 2 SNES Mouse. Move the mouse to look. Left click attacks and right click jumps.](docs/media/controller-map.png)](docs/media/controller-map.png)

In the menu, use **Up/Down** to select a setting and **Left/Right** to change
it. Close the menu with **B** or **Start** to apply display and movement
settings. **Skill** takes effect when a level starts.

- To switch maps, choose a different **Level** and press **A**.
- To apply a new **Skill** on the current map, press **A** on **Restart**.
  Pressing **A** on the current **Level** just closes the menu.

### SNES mouse in MesenCE

1. Open **Settings → SNES → Input**. Keep **Port 1** set to **SNES Controller**
   and set **Port 2** to **SNES Mouse**.
2. Click the emulator picture to capture the mouse. Move the mouse to look,
   left-click to attack, or right-click to jump. Use the port 1 controls for
   movement and menu navigation.

## Tech

- **Super FX3 rendering.** The chip draws Quake's 3D levels with
  perspective-correct textures, baked lightmaps, moving doors, scrolling skies,
  and rippling liquids. Choose **Full** (textures and lightmaps), **Flat**
  (solid colors), **Textures** (textures only) or **Lightmaps** (lighting only).
- **Display scale.** The **Scale** menu offers X2 (128×100) and X3 (85×67).
  The SNES enlarges the world for its 256×224 display and draws the HUD
  separately at full resolution.
- **QuakeC gameplay.** The SNES CPU runs supported routines from Quake's
  original bytecode for monsters, pickups, and machinery while the FX3 renders.
- **Animated sprites.** The build turns Quake's models into directional,
  animated sprites. The SNES draws all four first-person weapons with hardware
  sprites at both scales.
- **MSU-1 streaming and audio.** The 4 MiB cartridge holds five map modules.
  MSU-1 loads code and sprite data on demand and plays selected effects
  alongside the SNES sound chip. Each PCM track sends the same sound to
  both channels.
- **[Reference engine](src/reference_renderer/README.md).** An independent
  desktop C++ implementation models the port's gameplay and rendering.
  During development we replay the same inputs in the reference engine and
  the ROM to compare gameplay state and rendered frames. The source release
  includes the desktop tape recorder and player. Automated ROM comparisons
  require separate tools and benchmark tapes from the development workspace.

## Build from source


### Build on Windows

1. Download the **source ZIP** linked on the release page and extract it to a folder.
2. Open PowerShell in that folder and run `.\build.cmd`. The first build can take several minutes. Dots show it’s still working.
3. If setup offers to install missing tools, choose **Yes** and approve the Windows prompts.
4. Find `snes_quake.sfc` and its audio files in `out\snes_quake\playable\`.
5. Open `snes_quake.sfc` in a [MesenCE development build](https://github.com/nesdev-org/MesenCE#development-builds). A development build is required for FX3 support.

### Build on Linux or WSL

1. Download the **source tarball (.tar.gz)** linked on the release page and extract it.
2. Install Git, GNU Make, a C compiler, Python 3.13 with `venv`, and `bsdtar` (`libarchive-tools` on Debian or Ubuntu).
3. Open a terminal in the extracted folder and run:

   ```sh
   python3.13 -m venv .venv
   .venv/bin/python -m pip install --require-hashes -r requirements.txt
   .venv/bin/python build.py
   ```

   The first build can take several minutes.

4. Find `snes_quake.sfc` and its audio files in `out/snes_quake/playable/`.
5. Open `snes_quake.sfc` in a [MesenCE development build](https://github.com/nesdev-org/MesenCE#development-builds). A development build is required for FX3 support.

## Source and game data

The source release includes the untouched Quake 1.06 shareware archive at
`third_party/quake106/quake106.zip`. The local build generates the ROM, MSU-1
sidecar, and PCM tracks.


## Thanks

- [id Software](https://www.idsoftware.com/) for creating Quake, its worlds,
  art and technology, and releasing the
  [Quake engine source](https://github.com/id-Software/Quake).
- [Nintendo](https://www.nintendo.com/) for creating the Super Nintendo
  Entertainment System and working with Argonaut Software to develop the
  [original Super FX chip](https://www.nintendo.com/en-gb/News/2017/September/Nintendo-Classic-Mini-SNES-developer-interview-Volume-1-Star-Fox-Star-Fox-2-1273086.html).
- [Mesen](https://www.mesen.ca/) creator Sour and the
  [Mesen Community Edition contributors](https://github.com/nesdev-org/MesenCE)
  for the emulator, debugger and Super FX support that make development and
  validation possible.
- [David Lindecrantz (Optiroc)](https://github.com/Optiroc) for
  [libSFX](https://github.com/Optiroc/libSFX), the SNES development framework
  used by this project.
- [Limited Run Games](https://limitedrungames.com/) and
  [Randy Linden](https://x.com/RandalLinden) for the
  [FX3 chip and its documentation](https://github.com/LimitedRunGames-Tech/snes-fx3).
- [Near (byuu)](https://bsnes.org/about/byuu/) for creating MSU-1, which
  SNES Quake uses to stream game data and audio.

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
