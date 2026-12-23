# Product Requirements Document (PRD)

## Feature: Disk Upgrades — find the disk, install it, get a new ability

### Project: Programmer_Man

---

## 1. Overview

Every level hides one floppy disk. Programmer Man (PM) grabs it, carries it to the
level's Server Room, and inserts it into a new, smaller **upgrade terminal**. That
installs a permanent ability he keeps for the rest of the run.

| Level | Upgrade | Shown as | Effect |
|-------|---------|----------|--------|
| 1 | `high_jump` | `HIGH_JUMP.EXE` | Every jump is about 44% higher |
| 2 | `extra_hp` | `EXTRA_HP.DLL` | A 4th hit point, plus a full heal on install |
| 3 | `hack` | `HACK.SH` | Hack marked platforms to launch the bugs on them into oblivion |
| 4 | `double_jump` | `DOUBLE_JUMP.BIN` | One extra jump in mid-air |

The loop per level: **find disk → carry to Server Room → insert → play with the new toy.**

### Design decisions

The owner confirmed 1, 3 (reset on game over), and 5 on 2026-12-22. The rest are defaults.

1. **Disks are optional.** The PR terminal still needs only "bugs squashed + system
   optimized". Skipping a disk costs the ability, never the level.
2. **A missed disk is gone for that run.** Finishing a level without installing its disk
   forfeits that upgrade.
3. **Upgrades last for the whole run.** They survive death and level changes, and reset on
   game over and after the credits, exactly like score.
4. **A carried disk survives losing a life.** No re-collecting.
5. **Hack is on Level 3**, so it is usable on the two biggest levels.
6. **The level → upgrade mapping lives in the level JSON**, so reordering is a data edit.
   If `hack` moves earlier, also add `hackable` platforms to those levels (Phase 4).

---

## 2. Rules for the implementing agent

- Toolchain is pinned: **Zig 0.13.0, raylib-zig v5.5**. No newer APIs. Follow the
  documentation references in `docs/PRD_EnhancedGameplay.md` §3, and prefer copying a raylib
  call pattern already used in `src/` over looking up a new one.
- No allocations in update or render paths. Use fixed-capacity arrays plus a count.
- No new asset files. Draw with primitives; synthesize sounds like
  `audio.generatePowWave`.
- **On-screen text must be ASCII.** The default raylib font has no check marks or dashes.
- **Never show key bindings during play.** Bindings belong in the pause screen's CONTROLS
  list (`controls.reference_entries`) only. The one exception here is the upgrade
  terminal's install text, which is inside the Server Room.
- When a new enum value breaks an exhaustive `switch`, handle it explicitly. Do not add an
  `else` to silence the compiler.
- Do phases in order. Each ends with `zig build` and `zig build test` passing and the game
  playable.
- If `zig build` fails with a bare `error: FileNotFound`, antivirus has quarantined the
  cached build runner. Delete the whole `.zig-cache` directory and rebuild.

---

## 3. Existing behavior that will bite you

Read these before starting. Each one breaks this feature if missed.

| Where | What happens today | Consequence |
|-------|--------------------|-------------|
| `game.zig` `playerAtServerDoor` | Returns false once the system is optimized: the door is one-shot | A player who optimizes first and finds the disk later is locked out |
| `serverroom.zig` `ServerRoom.enter` | Always starts with `script_state = .idle` | Once re-entry is allowed, the +500 optimize bonus can be farmed |
| `serverroom.zig` `update` | Returns a single `RoomEvent` per frame | Script finish and disk install landing on one frame would drop one |
| `game.zig` `loadLevel` | Rebuilds the player with `Player.init()`, saving only score and lives | Upgrades vanish at every level change |
| `game.zig` `updateGameOver`, `updateCredits` | Each resets score and lives by hand | Both must also reset upgrades |
| `player.zig` | Health `3` is hardcoded in `init`, `respawn`, `addHealth`, and `renderHUD` | At 4 HP the HUD falls into the `else` arm and shows a red "Build failed" |
| `platform.zig` `resolvePlayer` | Sets `on_ground` *after* `player.update` | Refresh the double jump at the start of `Player.update`, not on tile landing |
| `controls.zig` | X / Square is already run + submit + restart | Hack needs a different button |
| `web/shell.html` | `F` toggles browser fullscreen | Do not bind hack to `F` |
| `touch.zig` | A tap anywhere means jump *and* submit | Touch needs its own way to hack (Phase 4) |

---

## 4. Phases

### Phase 0 — Upgrade data model and persistence (DONE)

**Goal:** the game can remember which upgrades PM owns. Nothing visible changes.

**Files:** new `src/upgrades.zig`; `src/player.zig`, `src/game.zig`

1. Create `src/upgrades.zig`, importing only `std`:
   ```zig
   pub const Upgrade = enum { high_jump, extra_hp, hack, double_jump };

   pub const UpgradeSet = struct {
       owned: std.EnumSet(Upgrade) = .{},
       pub fn has(self: UpgradeSet, u: Upgrade) bool { return self.owned.contains(u); }
       pub fn add(self: *UpgradeSet, u: Upgrade) void { self.owned.insert(u); }
   };

   /// Unknown names return null, so a JSON typo means "no disk", not a crash.
   pub fn fromName(name: []const u8) ?Upgrade {
       return std.meta.stringToEnum(Upgrade, name);
   }
   ```
   Also add `fileName(u) [:0]const u8` (the "Shown as" column in §1) and
   `description(u) [:0]const u8` (one short ASCII line).
2. Add `upgrades: UpgradeSet` to `Player`, defaulting to empty in `init`.
3. In `Game.loadLevel`, save and restore `player.upgrades` alongside `saved_score` and
   `saved_lives`.
4. Add `Game.resetRun()`, which resets lives, score, and upgrades. Use it in
   `updateGameOver` and `updateCredits` in place of their hand-written resets.
5. Add temporary debug keys next to the existing F12 one: **F9** grants all upgrades,
   **F10** loads the next level. Phase 6 removes both.

**Tests:** `fromName` round-trips every enum value and returns null for junk; `UpgradeSet`
starts empty and `add` is idempotent. Every file with tests must be listed in the
`test` block at the bottom of `src/main.zig`, or `zig build test` silently skips it.

**Done when:** the game plays exactly as before.

---

### Phase 1 — Disks in the levels (DONE)

**Goal:** PM can find a disk and pick it up.

**Files:** `src/tilemap.zig`, `src/game.zig`, `src/config.zig`, `src/audio.zig`,
`assets/data/level1..4.json`

1. **JSON.** Add an optional field to `JsonLevelSchema` and carry it through `LevelData`:
   ```json
   "disk": { "x": 11, "y": 19, "upgrade": "high_jump" }
   ```
   `x`/`y` are the tile the disk occupies, so the platform is at `y + 1`. Document the
   field in each level's `meta` block.
2. **Placements.** These were checked by simulating the current player physics against the
   level files, with no upgrades:

   | Level | Disk tile | Where | How to reach it |
   |-------|-----------|-------|-----------------|
   | 1 | (11, 19) | Capacitor platform, upper left; empty today | **Needs a running jump** from the y=26 platform. Teaches the run button. |
   | 2 | (34, 17) | Dead-end capacitor platform, upper left | Normal jumps |
   | 3 | (32, 18) | Dead-end platform atop the left staircase | Normal jumps |
   | 4 | (57, 147) | Far right of the ground floor | Walk. Then carry it up the tower to the door. |

   If Level 1 feels too hard in playtesting, (28, 21) is reachable with a normal jump.
3. **State.** Add to `Game`:
   ```zig
   disk: ?struct { x: i32, y: i32, upgrade: Upgrade, state: enum { in_world, carried, installed } }
   ```
   Clear it in `loadLevel` and set it in `applyLevelData`. If a level has a disk but no
   `server_door`, leave it null, because there would be nowhere to use it.
4. **Pickup.** In `updatePlaying`, when the player's rect overlaps the 16x16 disk, set
   `.carried`, play the pickup sound, and add `DISK_PICKUP_POINTS` (100).
5. **Drawing.** In world space, after the terminal and door: a 14x14 floppy (colored body,
   metal shutter, label), bobbing ±3 px with a soft pulsing glow, one accent color per
   upgrade. A carried disk is shown only in the HUD, not above PM's head (the owner
   dropped the hovering copy after Phase 2).
6. **HUD.** Add a line at `y = 123`, below BUGS/SYS (that row already runs under the
   centered hint box): `DISK [FIND]` dim, `DISK [HELD]` in the accent color, `DISK [OK]`
   green. Draw nothing if the level has no disk.
7. **Toast.** On pickup, show `Got HIGH_JUMP.EXE! Take it to the Server Room` for 3
   seconds at `y = 155`, clear of the existing hints. Make it a small reusable helper.
8. **Sound.** Add a procedural `playDiskPickup` (quick rising arpeggio), loaded and
   unloaded alongside `pow_sound`.

**Done when:**
- All four disks are visible and collectable without F9.
- Dying while carrying keeps the disk; a new level starts with its own disk.
- A level with no `disk` field, or an unknown upgrade name, loads normally.

---

### Phase 2 — The upgrade terminal (DONE)

**Goal:** PM can install a carried disk in the Server Room.

**Files:** `src/serverroom.zig`, `src/game.zig`, `src/config.zig`, `src/audio.zig`

1. **Door rule.** Rename `playerAtServerDoor` to `canEnterServerRoom`. It allows entry when
   the system is not optimized **or** a disk is carried. The door light stays blinking red
   while bugged; once optimized it is steady green, or blinks in the disk's accent color
   while a disk is carried.
2. **Entering.** Change the signature to
   `ServerRoom.enter(variant, already_optimized, carried: ?Upgrade)`. If already optimized,
   start with `script_state = .done` and all script lines shown.
3. **Events.** Replace the `RoomEvent` enum with a struct so events cannot mask each other:
   ```zig
   pub const RoomEvents = struct {
       script_finished: bool = false,
       upgrade_installed: ?Upgrade = null,
       exit_requested: bool = false,
   };
   ```
4. **Layout.** Put a small kiosk at x 104–156, standing on the floor, about 90 px tall. This
   is the free gap between the door (ends at x=80) and the first rack (starts at x=170) in
   all four room variants. PM is "at the kiosk" when `pm_x` is in 95–190, which touches
   neither the door zone (< 90) nor the main terminal zone (>= 560). It has a small screen,
   a disk slot, and an `UPGRADE` label.
5. **Install flow.**
   - Kiosk screen: `NO DISK`, `INSERT DISK` (blinking) while one is carried, a progress bar
     while installing, then `INSTALLED`.
   - Submit at the kiosk with a disk starts a `DISK_INSTALL_TIME` (2.0 s) install.
   - On completion emit `upgrade_installed` once. `Game` then calls
     `player.installUpgrade(u)`, sets the disk to `.installed`, and adds
     `UPGRADE_INSTALL_BONUS` (250).
   - Leaving mid-install cancels it. PM still has the disk.
   - The install and `optimize.sh` can run at the same time.
6. **Result card.** After installing, show the file name, its description, and for `hack`
   its control, using `controls.getActionPrompt` (wired in Phase 4). It clears when PM
   walks away.
7. **Hints.** At the kiosk: `Press {submit} to insert HIGH_JUMP.EXE`. If both main tasks are
   done and a disk is still carried, the objective hint becomes
   `All tasks complete! You still have a disk to install`.
8. **Sound.** A procedural `playUpgradeInstalled` fanfare.

**Tests:** drive `ServerRoom.update` with fake `FrameInput`s and no window:
- entering already optimized never emits `script_finished`;
- a full install emits `upgrade_installed` exactly once;
- script and install finishing on the same frame report both;
- submit at the kiosk with no disk does nothing.

**Done when:** all of these orders work: disk then optimize, optimize then disk (re-entering
the room), and both in one visit. The +500 bonus is only ever awarded once per level.

---

### Phase 3 — High Jump and Extra Hit Point (DONE)

**Files:** `src/player.zig`, `src/config.zig`, `src/game.zig`

**High Jump**
1. Add `HIGH_JUMP_MULTIPLIER: f32 = 1.2` and multiply it into `jump_impulse` where the jump
   starts. It stacks with the run multiplier.

   | Jump | Today | With High Jump |
   |------|-------|----------------|
   | Walking | ~84 px (5.3 tiles) | ~121 px (7.6 tiles) |
   | Running | ~106 px (6.6 tiles) | ~152 px (9.5 tiles) |

2. Leave `bounce()` alone, so stomp rhythm does not change.
3. Do not raise the multiplier casually. Power stomps trigger at 600 px/s, a fall of about
   150 px. Much above 1.2, every running jump becomes a free power stomp.

**Extra Hit Point**
1. Add `BASE_HEALTH: i32 = 3` and `Player.maxHealth()`, which returns 4 with `extra_hp`.
   Replace every hardcoded 3 in `init`, `respawn`, and `addHealth`.
2. In `loadLevel`, set health to `maxHealth()` *after* restoring upgrades.
3. `installUpgrade(.extra_hp)` also heals to full.
4. Rewrite the `renderHUD` health line to work for any maximum, and make it ASCII; the
   current check marks are not in the default font. For example
   `git status: [####] All tests passing`, with one `#` per hit point and `-` for lost ones.
   Full is green, 1 HP is orange, 0 is red, anything between is yellow.

**Tests:** `maxHealth` with and without the upgrade; respawn restores to the current
maximum; four hits (clearing invincibility between them) cost a life with the upgrade,
three without.

**Done when:** both abilities work from the moment of install, carry into later levels, and
disappear after a game over.

---

### Phase 4 — Hack (DONE)

**Goal:** PM hacks a marked platform and it hurls the bugs on it off the screen.

**Files:** new `src/hack.zig`; `src/enemy.zig`, `src/tilemap.zig`, `src/game.zig`,
`src/controls.zig`, `src/touch.zig`, `src/config.zig`, `src/audio.zig`,
`assets/data/level3.json`, `assets/data/level4.json`

**4a. Marked platforms**
1. Add `hackable: bool = false` to `JsonPlatform`. Collect these into `LevelData` as
   `HackPadSpawn { x1, x2, y }`, capped at `MAX_HACK_PADS = 16`.
2. Mark these platforms. Bugs already live on all of them:

   | Level | Platforms (x1–x2, y) |
   |-------|----------------------|
   | 3 | 40–48 y27 · 64–72 y27 · 88–96 y27 · 100–107 y19 · 112–120 y11 |
   | 4 | 26–36 y132 · 18–28 y108 · 28–38 y74 · 30–40 y46 · 12–24 y14 |

3. The tiles stay solid and unchanged. Draw circuit lines over them: dim without the
   upgrade, brighter with it.

**4b. Input**
1. Add `Action.hack` and `FrameInput.hack_pressed` (press only, not hold).
   Keyboard **Q** or **H**; gamepad **Y / Triangle** (`right_face_up`, raw button index 3).
2. Add a `Hack` row to `shared_reference`, plus a note that it needs the Level 3 upgrade.
   Extend the "documents every gameplay action" test.
3. **Touch: tap the highlighted platform.** No new on-screen button. Each frame `Game` gives
   `touch` the current target's screen rect, or null. A new finger landing inside it (with
   24 px padding) becomes `Kind.hack` and fires hack instead of jump. Clear the rect
   whenever the state is not `.playing`. Add the gesture to `web_reference`.

**4c. Targeting and launch** (`HackManager` in `hack.zig`)
1. With the upgrade owned, the target is the nearest ready pad that has at least one bug on
   it, is on screen, and is within `HACK_RANGE` (200 px) of PM's center, measured to the
   closest point of the platform. Draw pulsing brackets around it.
2. Hacking the target starts a `HACK_CHARGE_TIME` (0.35 s) charge: the platform flashes and
   shakes. Then it fires. Pressing hack with no target does nothing.
3. At the moment of firing, a bug is caught if it is active, `.walking` or `.stunned`, its
   center is within the platform's columns, **and** either:
   - it is on the ground with its feet within 2 px of the platform top, or
   - it is airborne with its feet less than `HACK_CATCH_HEIGHT` (60 px) above it.

   The airborne case stops jumpers from dodging by luck. It must stay airborne-only and
   under 64 px, because other platforms sit 64 px above and overlap these columns.
4. The pad then cools down: `HACK_COOLDOWN` (6 s), or 1 s if it caught nothing. Show it
   refilling.
5. PM is never launched or hurt by a hack.
6. In `updatePlaying`, run this after `bugs.update` and before
   `bugs.checkPlayerCollision`.

**4d. Launched bugs** (`enemy.zig`)
1. Add `BugState.launched`. Upward at about 900 px/s with some sideways drift; no gravity,
   no tile collision. It spins, shrinks, and trails sparks, then goes inactive after 1.2 s.
   Launched bugs are drawn as a simple tumbling ball in the species color, so no sprite
   rotation is needed.
2. `checkPlayerCollision` only considers `.walking` bugs, so launched ones are already
   harmless.
3. One launch kills anything, including armored beetles.
4. Score is the normal `pointValue()` per bug. A power stomp still pays double, so stomping
   stays worthwhile.
5. A hit triggers a screen shake and a procedural `playHackLaunch` sound (rising zap, then a
   boom).

**Tests:** the catch rule as a pure function: grounded on the pad, stunned on the pad,
airborne just above, grounded on a platform 64 px higher (not caught), outside the columns,
and already dying. Also: cooldown blocks a second hack, and a launched bug goes inactive.

**Done when:**
- Several bugs on one pad launch together, and the bug counter reaches 0 when the last bugs
  are launched rather than stomped.
- Without the upgrade, the hack button does nothing.
- Both levels are still completable without it.

---

### Phase 5 — Double Jump (DONE)

**Files:** `src/player.zig`, `src/config.zig`

1. Add `air_jump_ready: bool`. At the top of `Player.update`, set it true if `on_ground`.
   Also set it in `bounce()` and `respawn()`, so a stomp refreshes it.
2. Add a branch after the existing ground-jump check:
   ```zig
   } else if (self.jump_buffer_timer > 0 and self.upgrades.has(.double_jump) and self.air_jump_ready) {
       self.jump_impulse = config.PLAYER_JUMP_IMPULSE * config.AIR_JUMP_MULTIPLIER;
       self.vy = -self.jump_impulse;
       self.air_jump_ready = false;
       self.jump_buffer_timer = 0;
       self.state = .jumping;
   }
   ```
   Because the ground jump is checked first, coyote-time jumps do not use up the air jump.
3. `AIR_JUMP_MULTIPLIER: f32 = 0.9`. High Jump does not apply to it, or PM would skip whole
   sections of Level 4.
4. Draw a small burst of pixels under PM's feet on an air jump.

**Tests:** one air jump per airtime; none without the upgrade; refreshed by landing and by
`bounce()`; a coyote jump leaves it available.

**Done when:** it works after ordinary jumps, after walking off a ledge, and from moving
platforms, on keyboard, gamepad, and touch.

---

### Phase 6 — Balance, web check, cleanup (DONE)

1. **Playthroughs:** Levels 1–4 collecting every disk, and again collecting none.
2. **Edge cases:** game over while carrying a disk; game over with upgrades; finishing a
   level with an uninstalled disk; credits then a new game.
3. **Fallback:** rename a level JSON temporarily. It should load, have no disk, and be
   completable.
4. **Web:** `.\web.ps1`. Check touch pickup, install, tap-to-hack, and double jump, and that
   `F` still toggles fullscreen.
5. **Pause screen:** the CONTROLS list still lays out and scrolls properly.
6. Remove the F9 and F10 debug keys.
7. Update `README.md`: features, controls table, project structure, and the "Power-ups" item
   under Future Enhancements.

---

## 5. Files changed

| File | Change |
|------|--------|
| `src/upgrades.zig` | **New.** Upgrade enum, owned set, names and descriptions |
| `src/hack.zig` | **New.** Hack pads: targeting, charge, cooldown, drawing |
| `src/player.zig` | Owned upgrades, high jump, max health, double jump, HUD health line |
| `src/game.zig` | Disk state, pickup, HUD, toast, door rule, `resetRun`, hack wiring |
| `src/serverroom.zig` | Upgrade kiosk, install flow, `RoomEvents`, re-entry |
| `src/enemy.zig` | `launched` state and the launch function |
| `src/tilemap.zig` | `disk` and `hackable` in the level JSON |
| `src/controls.zig`, `src/touch.zig` | Hack input and its CONTROLS entries |
| `src/audio.zig` | Pickup, install, and hack sounds |
| `src/config.zig` | New tuning constants |
| `assets/data/level1..4.json` | Disks; hackable platforms on Levels 3 and 4 |
| `README.md` | Documentation |

## 6. Out of scope

- Saving upgrades between sessions
- An inventory screen, swapping upgrades, or more than one disk per level
- Hacking moving platforms, or launching PM himself
- New levels, music, or art files
