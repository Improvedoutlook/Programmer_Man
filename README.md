# Programmer_Man

A simple 2D platformer written in **Zig** using **raylib**.

## Overview

Programmer_Man is a retro-style platformer where you play as a programmer navigating the dangerous world inside a computer motherboard. Jump on bugs to squash them and earn points!

## Screenshots

![Opening Screen](assets/images/PM_OpeningImage.png)

![Gameplay](assets/images/Screenshot.png)

## Features

- **Classic platformer mechanics**: Run, jump, and stomp enemies
- **Hardware-themed visuals**: PCB traces, chips, capacitors, and more
- **Bug enemies**: Patrol-type enemies that can be defeated by jumping on them
- **Green beetles**: A tougher, armored second species — two stomps to kill, and each one behaves differently (patrol, high jumper, or a charger that locks on and dashes at you)
- **Heisenbugs**: Purple one-eyed bugs on Levels 5 and 6 that vanish while you look at them and creep up on you when you turn your back
- **Power stomp**: Landing on a bug at high fall speed triggers a screen shake and double points; stomping two bugs at once doubles the bounce
- **Server Room dual objective**: each level's background lights flicker chaotically until you find the level's door, enter the Server Room, and run the optimizing script — squashing all bugs *and* optimizing the system are both required before the PR terminal activates
- **Upgrade disks**: each level hides one floppy disk; carry it to the Server Room and install it to gain a new ability for the rest of the run — High Jump, an Extra Hit Point, Hack, Double Jump, Force Stomp, and Cooldown
- **Hot spots**: Worn-out places on Level 6's platforms that crackle, then burst. Wait for the quiet part of the beat and go past
- **Heat**: Level 6 is overheating, which slowly drains your battery until you install Cooldown
- **Moving platforms**: Horizontal and vertical platforms that carry the player
- **Scoring system**: +100 points per red bug, +200 per green beetle, +300 per heisenbug (2x on a power stomp), +500 for optimizing the system, +100 for finding a disk, +250 for installing it
- **Lives and hit points**: 3 spare lives, and you still play on at 0; each has 3 hit points (4 with the Extra Hit Point upgrade), shown as a battery meter. Losing one restarts you at the beginning of the level
- **Coffee**: Steaming mugs on high, out-of-the-way ledges refill one hit point each
- **Opening screen**: Animated title screen with music
- **Level select**: Play any level from the start. It opens from the title screen, the pause menu, and after a game over. A later level starts you with the upgrades from the levels before it
- **Origin story**: Leave the title screen alone for 30 seconds and it tells how PM ended up inside the computer, in six illustrated panels with their own music (press any button to skip back to the title screen)
- **High scores**: The ten best scores are kept between sessions, and the pause menu shows them. Make the list, on a game over, by beating the game, or by exiting from the pause menu, and you enter your initials by typing them, with a controller, or by tap
- **End credits**: Scrolling credits roll with its own music after the final level, high scores included (hold jump to speed them up)
- **Flexible input**: Keyboard, gamepad (desktop **and** in the browser), and on-screen touch controls
- **Plays everywhere**: Native desktop build plus a WebAssembly build that runs in any browser — including tablets/phones via touch

## Controls

| Action | Keyboard | Gamepad | Touch (tablet/phone) |
|--------|----------|---------|----------------------|
| Move Left | `A` or `←` (Left Arrow) | D-pad / left stick | Hold and swipe left |
| Move Right | `D` or `→` (Right Arrow) | D-pad / left stick | Hold and swipe right |
| Jump | `Space`, `W`, or `↑` (Up Arrow) | `A` / Cross | Tap anywhere |
| Double Jump (upgrade) | Jump again in mid-air | Jump again in mid-air | Tap again in mid-air |
| Crouch | Hold `S` or `↓` | D-pad or left stick down | Swipe down and hold |
| Look up | Hold `L` | D-pad or left stick up | Swipe up and hold |
| Hack (upgrade) | `Q` or `H` | `Y` / Triangle | Tap the highlighted platform |
| Force Stomp (upgrade) | `S` or `↓` in mid-air | `B` / Circle or D-pad down in mid-air | Swipe down in mid-air |
| Run | Hold `Shift` + a direction | Hold `X` / Square + a direction | Swipe further out from where your thumb landed |
| Confirm (doors, terminals, submit PR) | `Enter` or `E` | `X` / Square | Tap anywhere |
| Pause | `P` or `Escape` | Start | ❚❚ button (top-right) |
| Level select (while paused) | `Enter` or `E`; or scroll down to the button and confirm, or click it | `X` / Square; or scroll down to the button and press `A` / Cross | LEVEL SELECT button |
| Choose a level | `↑` / `↓` and `Enter`, or the mouse; `Escape`, or BACK below the last level, goes back | D-pad / left stick and `A` / Cross; `B` / Circle goes back | Tap a level |
| High scores (while paused) | Scroll down to the buttons, then `→` and `Enter`, or click it | Same, with the D-pad / left stick and `A` / Cross | HIGH SCORES button |
| Restart the level as a new run (while paused) | `R` twice, or the RESTART button twice | RESTART button twice | RESTART button twice |
| Exit to the title screen (while paused) | EXIT button twice | EXIT button twice | EXIT button twice |
| Try again (after game over) | `R` | `X` / Square | Tap anywhere / TRY AGAIN button |
| Speed up the credits | Hold `Space`, `W`, or `↑` | Hold `A` / Cross | Hold anywhere |

Double Jump, Hack, and Force Stomp only work once their [upgrade](#upgrades) is installed. In
the browser, `F` toggles fullscreen.

The controls are also listed **in the game**: press pause (`P` / `Escape` / Start, or the
❚❚ button on touch) and the pause screen shows a scrollable **CONTROLS** list,
built from `controls.reference_entries`. The only other places that name a control
are prompts for what you can do right there: "Press ..." hints at doors, terminals
and menus, and the Server Room's upgrade kiosk, which shows the Hack or Force Stomp
control when you install it. There is no controls legend during play or on the web page around
the canvas, so the controls never cover the game.

**Running.** Holding the run modifier with a direction moves Programmer_Man at
1.65x his walking pace, switches him to a full-stride sprint animation, and — if
you press jump while he is already running — adds a little extra lift, enough to
clear a gap or a ledge a walking jump can't. Every jump you need to finish a
level can be made at a walk; the one thing that asks for a running jump is Level
1's optional disk.

**Crouching.** Hold a direction as well to shuffle along, slowly. Crouched,
Programmer_Man fits through gaps two tiles high, such as the one under the ledge by
Level 1's Server Room. He stays down until there is room to stand, and can't jump until
then either.

**Looking up.** Works while he stands still. The camera rises to show more of what is
above, except on the lowest floor of a level, where he would drop off the screen.

**Momentum.** Programmer_Man takes a moment to get up to speed, slides to a stop,
and skids before reversing. The faster he is going, the further he slides: under
a tile from a walk, about two and a half from a run. Reversing out of a run also
kicks up a puff of dust and a skid sound. The numbers to tune are
`GROUND_MOMENTUM` and `AIR_MOMENTUM` in `src/config.zig`.

Gamepads work natively **and** in the browser (Web Gamepad API). On a touch
device the pause button appears automatically the first time you touch the
screen — on menus, a tap anywhere confirms/continues. On the pause screen a
vertical drag scrolls the controls list, and resuming takes the ❚❚ button or the
RESUME pill, so scrolling can't drop you back into play by accident.

## Play in the Browser

Programmer_Man runs in the browser via WebAssembly — no install required. Open the
hosted page (or serve a local build — see
[Web / Browser Build](#web--browser-build-webassembly) below), let the loading bar
finish, then click the **Click to Start** button on the title overlay.

That first click is intentional and required: browsers block audio until the player
interacts with the page, so the button both unlocks sound and starts the title
screen with music. From the title screen, press **Enter** (or tap, or any gamepad
button) to begin Level 1. All keyboard controls match the desktop version (see the
table above).

**Gamepad in the browser.** Connect a controller and press any button on it (the
browser only exposes a gamepad to the page after the first press) — then it drives
the game exactly like the desktop build.

**Touch / tablets.** On an iPad, phone, or any touchscreen the whole play area is
the controller: tap anywhere to jump, hold and swipe left/right to move, swipe
further out to run, and (with the Hack upgrade) tap a highlighted platform to hack it. Multitouch is supported, so you can hold a direction and tap
jump at the same time. A small ❚❚ button sits top-right; tapping it opens the
pause screen, where the full controls list is a swipe away. On menus, a tap
anywhere confirms/continues.

> The page must be served over HTTP(S). Opening the files directly with a
> `file://` URL will **not** work — the browser has to `fetch()` the `.wasm` and
> `.data` files.

## Controller Support (Windows — Wireless Controllers)

The game supports wireless controllers. For many DualShock/DualSense and clone controllers on Windows, using a small helper app (DS4Windows) to create a virtual XInput controller produces reliable input.

Quick setup (Windows):

1. Download DS4Windows from the official releases: https://github.com/Ryochan7/DS4Windows/releases
2. Run the installer or extract the portable ZIP and run `DS4Windows.exe`. When prompted, install the **ViGEmBus** driver (this is required to create a virtual XInput device).
3. Connect your controller via Bluetooth or USB. DS4Windows will present a virtual X360/XInput controller to Windows.
4. Calibrate the virtual controller (important):
    - Press `Windows+R`, run `joy.cpl` to open "Set up USB game controllers".
    - Select the DS4Windows virtual controller (e.g. "Controller (XBOX 360 For Windows") and click "Properties".
    - Click "Calibrate..." and follow the Windows calibration wizard. After finishing, click "Apply" to save the calibration.
5. Launch the game while DS4Windows is running. The game will detect the virtual controller and buttons/sticks should work as expected.

Notes:
- Steam Input can also be used to remap controllers on Windows if you prefer not to use DS4Windows.
- Keep DS4Windows running while playing so the virtual controller remains available.

## Gameplay Mechanics

### Movement
- **Walk Speed**: 200 pixels/second
- **Run Speed**: 330 pixels/second
- **Gravity**: 1200 pixels/second²
- **Jump Impulse**: 450 pixels/second (12% more from a run, 20% more with High Jump)
- **Air Control**: 60% of ground speed; takeoff speed eases down to it
- **Momentum**: speeds up at 1600, slows at 1400, and brakes for a turn at 2600 pixels/second² on the ground
- **Variable Jump**: Release jump early for shorter jumps

### Combat
- Jump on bugs from above to stomp them
- Stomping gives you a small bounce (60% of a jump's launch speed)
- Stomping while falling fast (power stomp) shakes the screen and awards double points
- Stomping two bugs at the same spot at once gives an extra bounce
- Touching a bug from the side or below, or being hit by a falling spark or a bursting hot spot, costs one hit point
- Losing every hit point costs a life, and so does falling into a pit. Lose one with `LIVES: 0` showing and the game is over
- A cup of coffee refills one hit point. At full health it stays where it is for later
- A hit knocks you back a little, without taking away control
- Brief invincibility after taking a hit or respawning; you can still stomp bugs during it

### Enemy types

| | Red bug | Green beetle | Heisenbug |
|---|---|---|---|
| Stomps to kill | 1 | 2 | 1, but only while you look away |
| Score | 100 | 200 (only on the killing blow) | 300 |
| Speed | Fast patrol | Slow — until its shell cracks, then ~1.7x | Slow; frozen while you face it |
| Count | Common | Rarer; 3–12 per level | Levels 5 and 6 |

The green beetle is the armored one from the title art. The first stomp only
cracks its shell: it flips onto its back for about ¾ of a second — harmless and
un-stompable while it's down — then rights itself, visibly cracked, and comes
back faster. A **power stomp shatters the armor in one blow**, so a well-timed
drop from height is worth learning. Every beetle is authored with one of three
behaviours, so no two play the same:

- **`walker`** — patrols its platform, slower and heavier than a red bug.
- **`jumper`** — hops far higher than a red-bug jumper (≈4 tiles vs ≈1.5), and
  more often, so it clears your head instead of walking under your jump.
- **`charger`** — the aggressive one. It patrols slowly until you step into its
  sight line on the same platform (~11 tiles ahead), turns to face you if you
  sneak up behind it, then **rears up in place with its eyes glowing red** for
  0.45s before dashing at 3x speed. The wind-up is your window to jump it or get
  clear; the dash ends when it hits a wall or a ledge, leaving it winded and
  wide open for a stomp.

The **heisenbug** changes when it is observed. While Programmer_Man faces it, it
freezes and phases out: you pass right through each other, so it can neither hurt you
nor be stomped. Turn your back and it turns solid and creeps toward you. Let it come,
then hop straight up and land on it. Hack and Force Stomp hit it either way.

### High scores
Scores stay on the device they were earned on: `%LOCALAPPDATA%\Programmer_Man\highscores.txt` on Windows,
and the browser's `localStorage` on the web. Delete the file, or clear the site's data, to reset them.

### Heat and hot spots

Level 6, "Thermal Runaway", is a part of the system that is running hot.

- **Heat**: the HEAT gauge beside the battery fills in 25 seconds, then costs one hit point and drops back to a quarter full, so the next one follows about 19 seconds later. It keeps going while you are invincible, and the last hit point costs a life. Pausing or being in the Server Room stops it. Installing `COOLDOWN.EXE` empties the gauge for good.
- **Hot spots**: scorched, cracked places where the bugs have worn through the platform. Each one lies quiet for 1.5 seconds, crackles for 0.7, then bursts for 0.4, always on the same beat. Only the burst hurts. Once every bug is gone, they die down.

The numbers to tune are the `HEAT_` and `POP_` constants in `src/config.zig`. In a level file, `"hot": true` turns on the heat, and `"pops"` lists the hot spots.

### Server Room
- Every level starts "bugged": background LEDs, board lights, and data buses flicker randomly
- Find the door near the middle of the level and enter the Server Room
- Interact with the terminal to run `optimize.sh`; on completion the background lights switch to a clean, ordered chase pattern and you earn a score bonus
- Squashing all bugs and optimizing the system can be done in either order — an on-screen hint always says what's left
- The PR-submission terminal only activates once both tasks are complete
- The smaller kiosk by the room's door installs upgrade disks. If you optimize first and find the disk later, the door opens again

### Upgrades

Each level hides one floppy disk. Touch it to pick it up, carry it to the level's
Server Room, and insert it at the upgrade kiosk.

| Level | Disk | Effect |
|-------|------|--------|
| 1 | `HIGH_JUMP.EXE` | Jumps from the ground go about 44% higher |
| 2 | `EXTRA_HP.DLL` | A 4th hit point, plus a full heal when installed |
| 3 | `HACK.SH` | Hack a marked platform to launch every bug on it off the screen |
| 4 | `DOUBLE_JUMP.BIN` | One extra jump in mid-air, refreshed by landing or stomping |
| 5 | `FORCE_STOMP.SH` | Slam straight down from mid-air: any bug you land on takes a power stomp, and a shock wave stomps every bug within 5 tiles on that floor |
| 6 | `COOLDOWN.EXE` | Heat no longer drains your battery. It always works; there is no button to press |

- Disks are optional: every level can be finished without them.
- An installed upgrade lasts for the whole run. It survives losing a life and changing levels, and is lost on a game over or after the credits.
- A carried disk also survives losing a life, but finishing the level without installing it forfeits that upgrade for the run.
- **Hack** works on the platforms with circuit lines on Levels 3 to 6. Get within about 12 tiles of one with a bug on it and it is highlighted; hack it, and after a short charge the bugs are launched for their normal points (a power stomp still pays double). The platform then needs 6 seconds to recharge.

## Building

**Prerequisite:** [Zig 0.13.0](https://ziglang.org/download/) (do **not** upgrade past 0.13 — see the web toolchain note below).

There are two helper scripts. That's all you need day to day:

| Run on... | Command |
|-----------|---------|
| **Desktop** (local window) | `.\dev.ps1` |
| **Browser** (WebAssembly) | `.\web.ps1` |

Both rebuild whatever changed and launch the game. `.\web.ps1` also needs the
Emscripten SDK installed once — see [Web / Browser Build](#web--browser-build-webassembly).

<details>
<summary>Prefer raw <code>zig build</code>? (what the scripts run under the hood)</summary>

```bash
zig build        # compile the native desktop build
zig build run    # ...and launch it
zig build test   # run the unit tests
```

The browser equivalent is in [Web / Browser Build](#web--browser-build-webassembly).
</details>

### Web / Browser Build (WebAssembly)

Programmer_Man can additionally be compiled to WebAssembly and played in a browser.
This is an **additive** target — the native desktop build above is unchanged. See
[`docs/PM_BrowserGameplay.md`](docs/PM_BrowserGameplay.md) for the full phased plan.

> **Status:** **Phases 1–5 complete.** `build.zig` has a `wasm32-emscripten`
> branch and a `run-web` step; the source compiles end-to-end to
> `zig-out\htmlout\{index.html, .js, .wasm, .data}` (assets preloaded via
> `--preload-file assets@/assets`). Phase 2 fixed the case-sensitive asset paths
> (incl. the player sprite). Phase 3 confirmed a clean `wasm32-emscripten`
> compile and added runtime portability guards: the `WINDOW_RESIZABLE` config
> flag is now native-only (the web canvas is sized by the HTML shell/CSS), and
> post-loop cleanup is documented as not running under `-sASYNCIFY`. Phase 4
> gates audio start behind the first input gesture (browser autoplay policy).
> Phase 5 adds a custom presentation shell (`web/shell.html`) with a loading bar,
> click-to-start gesture, and the deploy layout below (no controls legend — the
> reference lives on the in-game pause screen so page furniture never crowds the
> canvas). The native desktop build is unchanged.
>
> **Browser input:** gamepads work in the browser via the Web Gamepad API (the
> desktop-only raw GLFW joystick fallback is compiled out on the web target, which
> also fixes a `glfwJoystickIsGamepad not implemented` crash), and `touch.zig`
> adds gesture controls for tablets/phones — tap anywhere to jump, hold and swipe
> left/right to move (multitouch, so one thumb can move while the other taps to
> jump), tap a highlighted platform to hack it. Both are web-only and compile to
> no-ops on native.

**Validated web toolchain:**

| Component | Version / location |
|-----------|--------------------|
| Zig | `0.13.0` (do **not** upgrade past 0.13 without bumping raylib-zig — the pinned `emcc.zig` uses 0.13-era build API) |
| raylib-zig | `v5.5` (already pinned in `build.zig.zon`; ships Emscripten support in `emcc.zig`) |
| Emscripten SDK | `3.1.50`, installed at `C:\Users\HP\emsdk` |

**One-time setup (Emscripten SDK):**

```powershell
git clone --depth 1 https://github.com/emscripten-core/emsdk.git C:\Users\HP\emsdk
cd C:\Users\HP\emsdk
.\emsdk.bat install 3.1.50
.\emsdk.bat activate 3.1.50
# verify:
.\upstream\emscripten\emcc.bat --version   # -> emcc ... 3.1.50
```

**Web build command.** Once the Emscripten SDK is installed (above), build and
play in the browser with one script:

```powershell
.\web.ps1              # build + serve in the browser   <- the everyday one
.\web.ps1 -BuildOnly   # just produce zig-out\htmlout\ (no server)
.\web.ps1 -Optimized   # slow build matching the live site (rarely needed)
```

Neither of these deploys. Deploying happens on `git push` to `develop-main` —
see [Deploying](#deploying-static-hosting). `web.ps1` only builds on your PC.

**Why a web build is slower than `.\dev.ps1`.** Compiling the game to
WebAssembly ends with an Emscripten step that optimizes the `.wasm`, and how
hard it optimizes is a dial from `-O0` (don't bother, finish fast) to `-O3`
(grind, produce the best code). That one step is nearly the entire wall time —
about 10.5 of 13 seconds — and the Zig build system can't cache it, so it re-runs
even when nothing changed. Zig's own compilation of your game code *is* cached
and takes milliseconds.

So `web.ps1` turns the dial down to `-O1` (via `-Dweb-fast=true`):

| | Emscripten step | rebuild after an edit | no-change rebuild | `.wasm` (gzipped) |
|---|---|---|---|---|
| default (`-O1`) | 2.5s | ~8.5s | ~2.4s | 746 KB |
| `-Optimized` (`-O3`) | 13.0s | ~19s | ~16s | 296 KB |

The bigger `-O1` file seems worse than it is. The penalty is the *difference*
between the two rows — about 450 KB gzipped — against an `index.data` of 24.9 MB
(96% of it music, and MP3 does not gzip any further). So choosing `-O1` locally
adds roughly **1.8%** to what a visitor downloads, to save 10.5s per build.

**The live site is always `-O3`.** `-Dweb-fast` defaults to `false` in
`build.zig`, and `.github/workflows/deploy-pages.yml` never passes it, so the
deployed build is fully optimized no matter what you run locally. There is
nothing to remember before pushing. `-Optimized` exists only for when you want
to try that exact build on your own machine — checking frame rate, or chasing a
bug that shows up on the live site but not locally.

Output lands in `zig-out\htmlout\` (`index.html`, `.js`, `.wasm`, `.data`). The
script serves it over HTTP via `emrun`; never open it via `file://` (the browser
must `fetch()` the `.wasm`/`.data`).

<details>
<summary>What <code>web.ps1</code> runs under the hood</summary>

Web builds pass Emscripten's path to Zig via `--sysroot`. The script wraps:

```powershell
zig build -Dtarget=wasm32-emscripten -Doptimize=ReleaseFast `
  --sysroot "C:\Users\HP\emsdk\upstream\emscripten" run-web
```

`run-web` is the build-and-serve step; dropping it (the `-BuildOnly` switch) just
emits the artifacts. If your emsdk lives elsewhere, set `$env:EMSDK_EMSCRIPTEN`
to its `upstream\emscripten` path and the script picks it up.
</details>

> The emcc link flags come from raylib-zig's `emcc.zig`:
> `-sUSE_OFFSET_CONVERTER -sFULL-ES3=1 -sUSE_GLFW=3 -sASYNCIFY -O3`. The `-sASYNCIFY`
> flag is what lets the existing blocking main loop run in the browser unchanged.

**Presentation shell.** The build links `web/shell.html` as the emcc
`--shell-file`, so the generated `index.html` is a polished page rather than
emcc's bare default: a centered, aspect-ratio-locked `<canvas>` that CSS scales
from the game's fixed 800×600 framebuffer (crisp nearest-neighbor filtering), a
loading/progress bar driven by Emscripten's `Module.setStatus` /
`monitorRunDependencies`, a **Click to Start** button that gates the start of the
game. Deliberately no controls legend: the page chrome used to squeeze the canvas
(worst on laptop-height windows, where it pushed the game off the bottom of the
page), so the reference moved to the in-game pause screen. The button is the real
start gate: clicking it both supplies the user gesture browsers require to unlock
WebAudio (resuming
miniaudio's suspended `AudioContext`) and signals the game — via the
`window.Module.pmStarted` flag, which the wasm side polls — to begin the opening
track. Any input on the canvas still arms audio too, as a fallback. Edit
`web/shell.html` to restyle the page; no game-code rebuild logic depends on it.

**Local test.** Always serve over HTTP — the browser must `fetch()` the
`.wasm`/`.data`, so `file://` will not work:

```powershell
.\web.ps1                                         # one-shot build + serve
# or serve an already-built folder:
cd zig-out\htmlout; python -m http.server 8080    # then open http://localhost:8080
```

**Deploying (static hosting).** The artifact is the whole `zig-out\htmlout\`
folder: `index.html`, `index.js`, `index.wasm`, `index.data`, plus the web-app
manifest and icons that let it be installed on a phone. Copy all of it to any
static host:

- **GitHub Pages / Netlify / itch.io:** upload the folder as-is. GitHub Pages and
  itch.io already serve `.wasm` as `application/wasm` and `.data` as a binary
  octet-stream, which is all that's required.
- **Other hosts:** ensure `.wasm` is served with `Content-Type: application/wasm`
  (some older servers send `text/html` and the browser refuses to compile it).
  All the files must sit in the same directory — `index.js` fetches
  `index.wasm` and `index.data` by relative name.

## Current Status

✅ **Playable & Integrated**: Core gameplay systems are implemented and playable. Raylib rendering is integrated — tilemap, background, player sprite, and procedural enemy/tile rendering all work.  
✅ **Audio**: SFX and music playback are supported and asset files are included under `assets/audio/` and `assets/music/`.  
✅ **Levels**: Six levels are provided as JSON (`level1.json`–`level6.json`) with a hardcoded fallback builder. Level 4 is "Silicon Ascent", a vertical climb, and Level 5 is "The Rollback", which runs right to left through solid walls, two shafts, a tunnel, lifts, and moving platforms. It is the longest level, with 49 bugs. Level 6, "Thermal Runaway", is overheating, with 41 bugs and hot spots all along the way.  
✅ **Server Room**: Each level has a dual objective (squash bugs + optimize the system via a Server Room terminal), with per-level room variants and chaotic/ordered background lighting.  
✅ **Upgrades**: One disk per level, installed in the Server Room, for six permanent abilities.

### What's Implemented

- ✅ Player physics & movement (run, jump, coyote time, jump buffering, variable jump)
- ✅ Enemy AI (walker patrols, jumper behavior, and charger lock-on/dash)
- ✅ Three enemy species: red bugs (1 stomp), armored green beetles (2 stomps), and heisenbugs (untouchable while observed)
- ✅ Tile-based AABB collision and collision resolution
- ✅ Stomp mechanic, bounce, and scoring (+100 per bug, +200 per beetle, +300 per heisenbug)
- ✅ Upgrade disks (`upgrades.zig`) — High Jump, Extra Hit Point, Hack, Double Jump, Force Stomp, and Cooldown, found in the levels and installed at the Server Room kiosk
- ✅ Hackable platforms (`hack.zig`) on Levels 3 to 6 — targeting, charge, launch, and cooldown
- ✅ Lives, health, respawn, and invincibility frames
- ✅ HUD (score, lives, health/status, game over UI)
- ✅ Level loading from JSON with a fallback builder (6 levels)
- ✅ Moving platforms (horizontal & vertical, carry player, per-level phase offsets)
- ✅ Hazards (falling sparks, bursting hot spots, and heat) and environmental interactions
- ✅ Camera with render-to-texture scaling, window resizing, and world-bounds clamping
- ✅ Graphics rendering (procedural tiles/enemies; player sprite support)
- ✅ Audio playback (SFX and music streaming)
- ✅ Parallax background and decorative elements
- ✅ Game states (opening screen, origin story, level select, playing, paused, server room, game over, victory/level-complete, end credits)
- ✅ Power stomp (high fall speed = double points + screen shake) and simultaneous double-bug stomp
- ✅ Server Room dual objective (`serverroom.zig`) — chaotic vs. ordered background lights, per-level room variants, optimizing-script terminal, upgrade kiosk, score bonus
- ✅ End-credits roll with dedicated music
- ✅ Centralized input handling (`controls.zig`) — keyboard, XInput gamepad, and raw GLFW fallback for unmapped controllers (desktop)
- ✅ Browser gamepad support (Web Gamepad API; the desktop-only raw GLFW joystick path is compiled out on the web target)
- ✅ Gesture touch controls (`touch.zig`) for tablets/phones — tap to jump, hold-and-swipe left/right to move and further to run (multitouch), tap a highlighted platform to hack, swipe down to Force Stomp, a small pause button, and tap-to-confirm on menus; web-only and zero-cost on native

## Project Structure

```
tile-based-raylib-game/
├── build.zig           # Zig build configuration
├── build.zig.zon       # Package manifest
├── dev.ps1             # Build + run on the desktop
├── web.ps1             # Build + serve in the browser
├── src/
│   ├── main.zig        # Entry point, game loop
│   ├── game.zig        # Game state management
│   ├── config.zig      # Game constants
│   ├── controls.zig    # Centralized input (keyboard, gamepad, raw GLFW fallback)
│   ├── touch.zig       # Gesture touch controls (tap=jump, swipe=move) for web/tablet
│   ├── player.zig      # Player physics & rendering
│   ├── enemy.zig       # Bug enemy AI
│   ├── tilemap.zig     # Level tiles, collision, JSON level loading
│   ├── platform.zig    # Moving platform logic & player carry
│   ├── hazards.zig     # Environmental hazards (sparks, hot spots)
│   ├── serverroom.zig  # Server Room scene — optimizing-script terminal, upgrade kiosk, per-level variants
│   ├── upgrades.zig    # Upgrade types, the set PM owns, names & descriptions
│   ├── hack.zig        # Hackable platforms — targeting, charge, launch, cooldown
│   ├── story.zig       # Origin story panels, text & timing
│   ├── highscores.zig  # Top ten table, saving it, and the initials keypad
│   ├── audio.zig       # Music + SFX playback
│   ├── background.zig  # Parallax/background effects
│   ├── gamecontrollerdb.txt # Extra controller mappings
│   └── test_window.zig # Small test harness
├── assets/
│   ├── data/
│   │   ├── level1.json
│   │   ├── level2.json
│   │   ├── level3.json
│   │   ├── level4.json # "Silicon Ascent" — vertical climb level
│   │   ├── level5.json # "The Rollback" — right-to-left level
│   │   ├── level6.json # "Thermal Runaway" — overheating finale
│   │   ├── gamecontrollerdb.txt
│   │   └── tileset.json
│   ├── audio/
│   │   ├── jump.wav
│   │   ├── pounce.wav
│   │   └── stomp.wav
│   ├── music/          # Title, origin-story, level, victory, server-room, and credits tracks (12 files)
│   ├── images/
│   │   ├── PM_OpeningImage.png
│   │   ├── PM_OriginStory1..6.png # Drawn by tools/make_origin_story.py
│   │   └── Screenshot.png
│   └── sprites/
│       └── player.png
├── web/                # Browser page (shell.html), web-app manifest & icons
├── tools/              # Asset helper scripts (Python)
└── docs/
    ├── PRD.md                    # Original Phase-1 product requirements
    ├── PRD_EnhancedGameplay.md   # Server Room / dual-objective feature
    ├── PRD_Level4.md             # "Silicon Ascent" vertical level
    ├── PRD_Opening.md            # Opening/title screen
    ├── PRD_DiskUpgrades.md       # Upgrade disks: High Jump, Extra Hit Point, Hack, Double Jump
    └── PM_BrowserGameplay.md     # WebAssembly browser port plan
```

## Technical Details

### Tile System
- Tile size: 16x16 pixels
- Player size: 24x36 pixels (configured in `src/config.zig`)
- Screen: 800x600 pixels (50x37 tiles)

### Physics
- Runs at 60 FPS; movement is scaled by frame time and split into small steps so fast falls can't pass through platforms
- AABB collision detection
- Tile-based level collision

### Tile Types
- **Solid**: Basic platform tiles (PCB green)
- **Chip**: IC chip decorative platforms
- **Capacitor**: Capacitor decorative platforms
- **Trace**: Non-solid PCB decoration

## Phase 1 MVP Checklist

- [x] Player movement (run, jump)
- [x] Platform collisions
- [x] Basic physics (gravity, max fall speed, variable jump)
- [x] Enemy (bug) movement and patrol AI
- [x] Stomp-to-defeat mechanic with bounce
- [x] One playable level with hardware theme (JSON levels + fallback builder)
- [x] Basic rendering (procedural tiles & shapes; player sprite present)
- [x] Scoring system (+100 per stomp)
- [x] Lives and respawn system
- [x] Game over / Victory states
- [x] Pause functionality
- [x] Graphics rendering (raylib integration complete)
- [x] Audio playback (SFX and music)

## Future Enhancements (Post Phase 1)

- [ ] Expand sprite coverage and animations (enemies, tiles, VFX)
- [ ] More levels with progressive difficulty (beyond the included 6)
- [x] Permanent upgrades (High Jump, Extra Hit Point, Hack, Double Jump, Force Stomp, Cooldown)
- [ ] Temporary power-ups (speed boost, shield, etc.)
- [ ] Save/load system
- [ ] High score tracking and leaderboards
- [ ] Polish art, animations, and audio mix

## Code Statistics

- **~9k lines** of Zig, including unit tests
- **Zero external dependencies** (except graphics library)
- **Full physics simulation** with proper collision
- **Complete game loop** with state management
- **AI system** for enemy behavior
- **Modular design** for easy extension

## License

This project is licensed under the MIT License.

The music belongs to its artists, who are listed in the end credits. Level 5's track,
"Mink Pohawk", is music by BossLevelVGM: [BossLevelVGM.com](https://BossLevelVGM.com).
Level 6's track, "Just Move", is by Trevor Lentz.

## Notes

Graphics, audio, moving platforms, upgrades, and 5 complete levels are integrated. The game is fully playable end-to-end. Next work: art/animation polish, additional levels, balancing, and additional features listed above.