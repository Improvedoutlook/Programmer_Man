//! Game configuration constants for Programmer_Man

const rl = @import("raylib");
const Upgrade = @import("upgrades.zig").Upgrade;

pub const Momentum = struct {
    accel: f32, // speeding up
    friction: f32, // slowing down: input released, or moving faster than it asks for
    turn: f32, // braking while the input points the other way

    /// Move `vx` toward the speed the input asks for, over `dt` seconds.
    pub fn apply(self: Momentum, vx: f32, target: f32, dt: f32) f32 {
        const rate = if (vx * target < 0)
            self.turn
        else if (@abs(target) > @abs(vx))
            self.accel
        else
            self.friction;
        const step = rate * dt;
        return vx + @max(-step, @min(step, target - vx));
    }
};

// Internal game resolution (fixed for consistent gameplay)
pub const GAME_WIDTH: i32 = 800;
pub const GAME_HEIGHT: i32 = 600;

// Window settings (can be resized)
pub const INITIAL_WINDOW_WIDTH: i32 = 800;
pub const INITIAL_WINDOW_HEIGHT: i32 = 600;
pub const MIN_WINDOW_WIDTH: i32 = 400;
pub const MIN_WINDOW_HEIGHT: i32 = 300;
pub const WINDOW_RESIZABLE: bool = true;

// For backward compatibility, keep SCREEN_WIDTH/HEIGHT pointing to game resolution
pub const SCREEN_WIDTH: i32 = GAME_WIDTH;
pub const SCREEN_HEIGHT: i32 = GAME_HEIGHT;

// How much the level is magnified on screen. PM and the platforms are tiny on a phone at
// 1.0. Text, menus and touch buttons are not affected. Keep it a multiple of 0.5, or the
// 16px tiles stop landing on whole pixels.
pub const CAMERA_ZOOM: f32 = 1.5;
// The part of the level that fits on screen, in world pixels.
pub const VIEW_WIDTH: f32 = @as(f32, GAME_WIDTH) / CAMERA_ZOOM;
pub const VIEW_HEIGHT: f32 = @as(f32, GAME_HEIGHT) / CAMERA_ZOOM;

/// Move a world coordinate to the nearest whole screen pixel. The camera and PM both do
/// this when drawn, or his outline breaks up as he moves between pixels.
pub fn snapToPixel(world: f32) f32 {
    return @round(world * CAMERA_ZOOM) / CAMERA_ZOOM;
}

// Looking up: how far the camera rises, in world pixels, and how fast.
pub const LOOK_UP_DISTANCE: f32 = 110.0;
pub const LOOK_UP_SPEED: f32 = 320.0; // pixels/second
pub const LOOK_UP_FLOOR_MARGIN: f32 = 24.0; // always this much in view below PM's feet

// Tile dimensions
pub const TILE_SIZE: i32 = 16;
pub const TILES_X: i32 = GAME_WIDTH / TILE_SIZE; // 50 tiles (one screen at 1.0 zoom)
pub const TILES_Y: i32 = GAME_HEIGHT / TILE_SIZE; // 37 tiles (one screen at 1.0 zoom)

// Player dimensions and physics. This is the box that collides; PM is drawn taller than
// it, at his own proportions (see pm_sprite.zig).
pub const PLAYER_WIDTH: f32 = 24; // Was 14
pub const PLAYER_HEIGHT: f32 = 36; // Was 16
pub const PLAYER_CROUCH_HEIGHT: f32 = 28; // fits a gap of two tiles, which standing doesn't
pub const PLAYER_CROUCH_SPEED: f32 = 90.0; // pixels/second
pub const PLAYER_WALK_SPEED: f32 = 200.0; // pixels/second — default pace
pub const PLAYER_GRAVITY: f32 = 1200.0; // pixels/second²
pub const PLAYER_JUMP_IMPULSE: f32 = 450.0; // pixels/second
pub const PLAYER_MAX_FALL_SPEED: f32 = 900.0; // pixels/second
pub const PLAYER_AIR_CONTROL: f32 = 0.6; // top speed in the air, as a fraction of ground speed
pub const PLAYER_BOUNCE_FACTOR: f32 = 0.6; // 60% of jump impulse on stomp
pub const GAMEPAD_AXIS_DEADZONE: f32 = 0.25;
// How far up or down the stick counts as looking up or crouching. High, so that pushing it
// sideways a little off level doesn't.
pub const GAMEPAD_STICK_VERTICAL: f32 = 0.6;
pub const MAX_GAMEPADS: i32 = 4;

// Run modifier — hold the run button (Shift / X / Square) with a direction.
// Walk speed is deliberately the old PLAYER_RUN_SPEED value, so every jump the
// existing levels were tuned around still clears exactly as it always did;
// running is purely additive on top.
pub const PLAYER_RUN_SPEED: f32 = 330.0; // pixels/second — 1.65x a walk
// Momentum: how fast PM's speed changes, in pixels/second². The rates are constant,
// so the distance he slides grows with the square of his speed: ~14px (under a tile)
// from a walk and ~39px from a run.
pub const GROUND_MOMENTUM = Momentum{ .accel = 1600.0, .friction = 1400.0, .turn = 2600.0 };
// Levels are tuned around the air speed cap, so `friction` also has to shed the extra
// takeoff speed quickly. At 1000 it adds under 9px of reach to a running jump; much
// lower and jumps start clearing gaps they shouldn't.
pub const AIR_MOMENTUM = Momentum{ .accel = 1200.0, .friction = 1000.0, .turn = 1800.0 };
// Reversing on the ground faster than this kicks up dust and a skid sound. Above walking
// speed, so only turning around from a run does it.
pub const SKID_MIN_SPEED: f32 = 220.0;
pub const SKID_DUST_TIME: f32 = 0.35; // seconds the dust lasts
// Knockback from a hit PM survives: a short, low hop away from what hit him. It lifts
// him ~6px. Keep that under 8, or he can come down on the bug that hit him and stomp it.
pub const KNOCKBACK_SPEED: f32 = 220.0; // pixels/second, sideways
pub const KNOCKBACK_HOP: f32 = 120.0; // pixels/second, upward
pub const INVINCIBLE_BLINK_ALPHA: u8 = 90; // PM's opacity on the faint half of each blink
// Taller jump when taking off at a run. Apex height goes as the square of the
// impulse, so 1.12x of 450 lifts the apex from ~84px to ~106px — a touch over
// one extra tile, enough to feel earned without trivialising a climb.
pub const PLAYER_RUN_JUMP_MULTIPLIER: f32 = 1.12;
// High Jump upgrade; stacks with the run multiplier. Apex goes from ~84px to
// ~121px walking and ~106px to ~152px running. Don't raise it: a fall of ~150px
// is already a power stomp, so any higher makes every running jump a free one.
pub const HIGH_JUMP_MULTIPLIER: f32 = 1.2;
// Double Jump upgrade: strength of the mid-air jump. High Jump does not apply to it,
// or PM would skip whole sections of Level 4.
pub const AIR_JUMP_MULTIPLIER: f32 = 0.9;
pub const AIR_JUMP_BURST_TIME: f32 = 0.3; // seconds the puff of pixels under his feet lasts
// The walk and run cycles advance with the ground PM covers, so his legs speed up and
// slow down with him. World pixels per frame, 8 frames per cycle.
pub const PLAYER_WALK_FRAME_DISTANCE: f32 = 10.0;
pub const PLAYER_RUN_FRAME_DISTANCE: f32 = 14.0;
pub const PLAYER_CROUCH_FRAME_DISTANCE: f32 = 6.0;
pub const PLAYER_IDLE_TICK: f32 = 0.15; // seconds per step of the breathing animation

// Enemy (Bug) parameters
pub const BUG_WIDTH: f32 = 16;
pub const BUG_HEIGHT: f32 = 16;
pub const BUG_WALK_SPEED: f32 = 80.0; // pixels/second (increased for visibility)
pub const MAX_BUGS: usize = 64;
// World pixels an enemy covers per frame of its 6-frame walk cycle.
pub const BUG_WALK_FRAME_DISTANCE: f32 = 5.0;
pub const BUG_CHARGE_FRAME_DISTANCE: f32 = 9.0;

// Beetle (green armored bug) — the tougher cousin of the red bug, inspired by
// the green rhino beetle on the title art. It takes two stomps: the first only
// cracks its shell, flipping it onto its back before it rights itself and comes
// back faster and angrier.
pub const BEETLE_WIDTH: f32 = 20;
pub const BEETLE_HEIGHT: f32 = 18;
pub const BEETLE_WALK_SPEED: f32 = 55.0; // slower patrol than a red bug — it's heavy
pub const BEETLE_HITS_TO_KILL: i32 = 2;
pub const BEETLE_CRACKED_SPEED_MULT: f32 = 1.7; // speed-up once the shell is cracked
pub const BEETLE_STUN_DURATION: f32 = 0.7; // seconds on its back after the first stomp
pub const BEETLE_HIT_FLASH_TIME: f32 = 0.25; // white flash on an armor hit

// Beetles jump noticeably higher and more often than red-bug jumpers.
pub const BEETLE_JUMP_VELOCITY: f32 = -400.0; // vs JUMPER_JUMP_VELOCITY (-250)
pub const BEETLE_JUMP_INTERVAL_MIN: f32 = 0.8;
pub const BEETLE_JUMP_INTERVAL_MAX: f32 = 2.0;

// Heisenbug: it changes when observed. While PM faces it, it freezes and phases out, and
// nothing can touch it. Once he looks away it turns solid and creeps up on him.
pub const HEISENBUG_WIDTH: f32 = 18;
pub const HEISENBUG_HEIGHT: f32 = 18;
pub const HEISENBUG_WALK_SPEED: f32 = 65.0;
pub const HEISENBUG_SIGHT_X: f32 = 260.0; // how near PM has to be to observe it: about what's on screen
pub const HEISENBUG_SIGHT_Y: f32 = 190.0;
pub const HEISENBUG_STALK_VERTICAL: f32 = 100.0; // it only creeps toward PM on about its own floor
pub const HEISENBUG_PHASE_TIME: f32 = 0.2; // seconds to go from solid to fully phased out, or back
pub const HEISENBUG_GHOST_ALPHA: f32 = 70.0; // its opacity when fully phased out

// Charger AI — the beetle's third behaviour. It patrols slowly until the player
// steps into its sight line on the same floor, rears up as a telegraph, then
// dashes. Slamming into a wall or a ledge ends the dash early.
pub const CHARGE_DETECT_RANGE: f32 = 176.0; // pixels ahead (11 tiles)
pub const CHARGE_DETECT_VERTICAL: f32 = 20.0; // feet must be within this many px
pub const CHARGE_TELEGRAPH_TIME: f32 = 0.45; // rear-up wind-up before the dash
pub const CHARGE_SPEED_MULT: f32 = 3.0; // dash speed vs patrol speed
pub const CHARGE_DURATION: f32 = 1.1; // max seconds of dashing
pub const CHARGE_COOLDOWN: f32 = 1.3; // recovery before it can charge again

// Hazard parameters
pub const MAX_SPARKS: usize = 64; // Maximum number of falling sparks

// Hot spots: worn-out places on a platform that keep popping (hazards.zig). They lie quiet,
// crackle as a warning, then burst. Only the burst hurts.
pub const POP_QUIET_TIME: f32 = 1.5; // seconds
pub const POP_WARNING_TIME: f32 = 0.7;
pub const POP_BURST_TIME: f32 = 0.4;
pub const POP_WIDTH: f32 = 14.0; // the burst's size, in world pixels. A jump clears it.
pub const POP_HEIGHT: f32 = 40.0;

// Heat, in levels marked `hot`. The gauge fills, and each time it is full it costs a hit
// point. The Cooldown upgrade empties it for good.
pub const HEAT_FILL_TIME: f32 = 25.0; // seconds from cold to full
pub const HEAT_AFTER_DRAIN: f32 = 0.25; // where the gauge drops back to, so the next one comes sooner
pub const HEAT_COOL_TIME: f32 = 1.5; // seconds for the upgrade to empty a full gauge

// Scoring
pub const POINTS_PER_STOMP: i32 = 100;
pub const POINTS_PER_BEETLE: i32 = 200; // awarded only on the killing blow
pub const POINTS_PER_HEISENBUG: i32 = 300;
pub const INITIAL_LIVES: i32 = 3; // spare lives: PM still plays on at 0, and the game ends when he loses that one
pub const BASE_HEALTH: i32 = 3; // hit points per life, before the Extra Hit Point upgrade
pub const DISK_PICKUP_POINTS: i32 = 100; // awarded for grabbing a level's upgrade disk

// Power stomp — reward for smashing a bug at high fall speed (a well-timed big
// jump from a high platform). Landing on a bug while falling at or above this
// speed triggers a stronger POW sound, a screen shake, and double points.
pub const POWER_STOMP_MIN_FALL_SPEED: f32 = 600.0; // pixels/second (downward vy)
pub const POWER_STOMP_MULTIPLIER: i32 = 2; // points multiplier on a power stomp
pub const POWER_STOMP_VOLUME: f32 = 1.0; // louder than the normal stomp SFX

// Screen shake (used by the power stomp for a satisfying impact)
pub const SCREEN_SHAKE_DURATION: f32 = 0.35; // seconds the shake lasts
pub const SCREEN_SHAKE_MAGNITUDE: f32 = 7.0; // peak camera offset in pixels

// Colors (retro hardware theme)
pub const BACKGROUND_COLOR = rl.Color{ .r = 20, .g = 30, .b = 40, .a = 255 }; // Dark PCB green-blue
pub const PLATFORM_COLOR = rl.Color{ .r = 60, .g = 90, .b = 60, .a = 255 }; // PCB substrate green
pub const PLAYER_COLOR = rl.Color{ .r = 100, .g = 180, .b = 255, .a = 255 }; // Bright blue (programmer)
pub const BUG_COLOR = rl.Color{ .r = 200, .g = 80, .b = 80, .a = 255 }; // Red bug
pub const BEETLE_COLOR = rl.Color{ .r = 60, .g = 170, .b = 75, .a = 255 }; // Green beetle carapace
pub const HEISENBUG_COLOR = rl.Color{ .r = 150, .g = 80, .b = 215, .a = 255 }; // Purple heisenbug
pub const TRACE_COLOR = rl.Color{ .r = 180, .g = 150, .b = 50, .a = 255 }; // Gold PCB traces
pub const CHIP_COLOR = rl.Color{ .r = 40, .g = 40, .b = 45, .a = 255 }; // IC chip black
pub const HUD_COLOR = rl.Color{ .r = 0, .g = 255, .b = 128, .a = 255 }; // Green terminal text

/// Accent color of each upgrade's disk. Green is left out because the HUD uses it
/// to mean "done".
pub fn upgradeColor(upgrade: Upgrade) rl.Color {
    return switch (upgrade) {
        .high_jump => .{ .r = 255, .g = 190, .b = 60, .a = 255 }, // Amber
        .extra_hp => .{ .r = 255, .g = 95, .b = 130, .a = 255 }, // Pink-red
        .hack => .{ .r = 195, .g = 120, .b = 255, .a = 255 }, // Violet
        .double_jump => .{ .r = 80, .g = 210, .b = 255, .a = 255 }, // Cyan
        .force_stomp => .{ .r = 95, .g = 140, .b = 255, .a = 255 }, // Blue
        .cooldown => .{ .r = 175, .g = 235, .b = 245, .a = 255 }, // Frost
    };
}

// Upgrade disk
pub const DISK_BOB_HEIGHT: f32 = 3.0; // pixels either side of its rest position
pub const TOAST_DURATION: f32 = 3.0; // seconds a toast message stays up

// Hack upgrade (hack.zig)
pub const HACK_RANGE: f32 = 200.0; // pixels from PM's center to the closest point of the platform
pub const HACK_CHARGE_TIME: f32 = 0.35; // seconds between hacking a platform and the launch
pub const HACK_COOLDOWN: f32 = 6.0; // seconds before the same platform can be hacked again
pub const HACK_MISS_COOLDOWN: f32 = 1.0; // ...or this, if the hack caught nothing
// How far above the platform a jumping bug is still caught. Keep it under 64: other
// platforms sit 64 px above the hackable ones and overlap their columns.
pub const HACK_CATCH_HEIGHT: f32 = 60.0;
pub const HACK_LAUNCH_SPEED: f32 = 900.0; // pixels/second, straight up
pub const HACK_LAUNCH_DRIFT: f32 = 160.0; // sideways pixels/second for a bug at the platform's edge
pub const HACK_LAUNCH_TIME: f32 = 1.2; // seconds a launched bug flies before it is gone

// Force Stomp upgrade. The slam is fast enough to make every stomp a power stomp, but no
// faster than this, or PM could pass right through a moving platform between two frames.
pub const SLAM_SPEED: f32 = 750.0; // pixels/second, straight down
pub const SHOCKWAVE_RANGE: f32 = 80.0; // pixels either side of where PM lands
pub const SHOCKWAVE_HEIGHT: f32 = 24.0; // how far a bug's feet may be above or below his
pub const SHOCKWAVE_TIME: f32 = 0.35; // seconds the wave is drawn for

// Background parallax
pub const BG_PARALLAX_FACTOR: f32 = 0.15; // Far background scrolls at 15% of camera speed
pub const BG_CHIP_PARALLAX_FACTOR: f32 = 0.25; // Mid-layer IC chips scroll at 25% (closer than traces)
pub const BG_CHIP_COUNT: usize = 8; // Number of decorative IC chips in background

// Level dimensions — compile-time maximums for array sizing
pub const MAX_LEVEL_WIDTH: i32 = 320; // Max tiles wide (5120 px)
pub const MAX_LEVEL_HEIGHT: i32 = 160; // Max tiles tall (2560 px) — supports tall vertical levels

// Default level dimensions (used when no level data specifies otherwise)
pub const DEFAULT_LEVEL_WIDTH: i32 = TILES_X; // 50 tiles — same as screen
pub const DEFAULT_LEVEL_HEIGHT: i32 = TILES_Y; // 37 tiles — same as screen

// Spawn point (in tile coordinates)
// Player spawns with feet on top of the ground at tile y=35
pub const SPAWN_TILE_X = 3;
pub const SPAWN_TILE_Y = 35; // Ground level tile - player will be placed on top of this

// Jumper enemy AI
pub const JUMPER_INTERVAL_MIN: f32 = 1.0; // seconds between jumps (minimum)
pub const JUMPER_INTERVAL_MAX: f32 = 3.0; // seconds between jumps (maximum)
pub const JUMPER_JUMP_VELOCITY: f32 = -250.0; // pixels/second (negative = upward)

// Audio settings
pub const MUSIC_VOLUME: f32 = 0.5;
pub const SFX_VOLUME: f32 = 0.7;

// Credits screen
pub const CREDITS_SCROLL_SPEED: f32 = 20.0; // pixels/second — slow, chill, reflective pace
pub const CREDITS_FAST_SCROLL_SPEED: f32 = 120.0; // pixels/second — while the jump button is held

// Origin story (plays when the title screen is left alone)
pub const STORY_DELAY: f32 = 30.0; // seconds of title music before the story starts
pub const STORY_PANEL_TIME: f32 = 12.0; // seconds each panel stays up, fades included
pub const STORY_FADE_TIME: f32 = 1.0; // seconds to fade a panel in or out

// Server Room scene
pub const ROOM_WALK_SPEED: f32 = 160.0; // pixels/second — PM's stroll inside the room
pub const SCRIPT_LINE_INTERVAL: f32 = 0.45; // seconds between optimize.sh output lines
pub const ROOM_COOL_TIME: f32 = 4.0; // seconds Level 6's room thermometer takes to drop once the script is done
pub const OPTIMIZE_BONUS: i32 = 500; // score awarded for running the optimizing script
pub const DISK_INSTALL_TIME: f32 = 2.0; // seconds the upgrade terminal takes to install a disk
pub const THUMBS_UP_TIME: f32 = 1.0; // seconds PM gives the player a thumbs up for a new upgrade
pub const UPGRADE_INSTALL_BONUS: i32 = 250; // score awarded for installing a level's disk
