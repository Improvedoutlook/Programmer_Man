//! Game module - Main game state management and coordination
//! Game module - Main game state management and coordination

const std = @import("std");
const builtin = @import("builtin");
const rl = @import("raylib");
const config = @import("config.zig");
const controls = @import("controls.zig");
const Player = @import("player.zig").Player;
const Tilemap = @import("tilemap.zig").Tilemap;
const tilemap_builder = @import("tilemap.zig");
const BugManager = @import("enemy.zig").BugManager;
const terminal_sprite = @import("terminal_sprite.zig");
const AiType = @import("tilemap.zig").AiType;
const SparkManager = @import("hazards.zig").SparkManager;
const MovingPlatformManager = @import("platform.zig").MovingPlatformManager;
const HackManager = @import("hack.zig").HackManager;
const audio = @import("audio.zig");
const touch = @import("touch.zig");
const serverroom = @import("serverroom.zig");
const Story = @import("story.zig").Story;
const Upgrade = @import("upgrades.zig").Upgrade;

// Web only: the custom shell's "Click to Start" button sets window.Module.pmStarted
// (see web/shell.html). raylib only sees input that lands on the <canvas>, so a
// click on that HTML overlay button never registers as an in-game gesture. Poll
// the JS flag via emscripten's script eval so the button arms audio and starts
// the game exactly like a canvas gesture would. The dead branch — and therefore
// this extern symbol — is comptime-eliminated on native builds.
extern fn emscripten_run_script_int(script: [*:0]const u8) c_int;

/// Web only: the page scales the canvas with hard pixel edges, which suits the
/// pixel art but not the origin story's smooth drawings.
extern fn emscripten_run_script(script: [*:0]const u8) void;

fn webSmoothScaling(smooth: bool) void {
    if (builtin.target.os.tag != .emscripten) return;
    emscripten_run_script(if (smooth)
        "document.getElementById('canvas').style.imageRendering='auto'"
    else
        "document.getElementById('canvas').style.imageRendering=''");
}

fn webStartPressed() bool {
    if (builtin.target.os.tag != .emscripten) return false;
    return emscripten_run_script_int("(window.Module&&window.Module.pmStarted)?1:0") != 0;
}

pub const GameState = enum {
    opening,
    origin_story,
    playing,
    paused,
    game_over,
    victory,
    credits,
    server_room,
};

pub const Camera = struct {
    rl_camera: rl.Camera2D,

    pub fn init() Camera {
        return Camera{
            .rl_camera = .{
                .offset = .{ .x = @as(f32, @floatFromInt(config.GAME_WIDTH)) / 2.0, .y = @as(f32, @floatFromInt(config.GAME_HEIGHT)) / 2.0 },
                .target = .{ .x = @as(f32, @floatFromInt(config.GAME_WIDTH)) / 2.0, .y = @as(f32, @floatFromInt(config.GAME_HEIGHT)) / 2.0 },
                .rotation = 0,
                .zoom = config.CAMERA_ZOOM,
            },
        };
    }

    /// Follow the player, clamping so the camera never shows beyond the world bounds.
    pub fn follow(self: *Camera, player_x: f32, player_y: f32, level_pixel_w: f32, level_pixel_h: f32) void {
        const half_w = config.VIEW_WIDTH / 2.0;
        const half_h = config.VIEW_HEIGHT / 2.0;

        // Target = player position, clamped so edges never exceed world bounds
        var tx = player_x;
        var ty = player_y;

        // Clamp horizontal
        if (tx < half_w) tx = half_w;
        if (tx > level_pixel_w - half_w) tx = level_pixel_w - half_w;

        // Clamp vertical
        if (ty < half_h) ty = half_h;
        if (ty > level_pixel_h - half_h) ty = level_pixel_h - half_h;

        // If level is smaller than the viewport, centre it
        if (level_pixel_w <= config.VIEW_WIDTH) {
            tx = level_pixel_w / 2.0;
        }
        if (level_pixel_h <= config.VIEW_HEIGHT) {
            ty = level_pixel_h / 2.0;
        }

        self.rl_camera.target = .{ .x = config.snapToPixel(tx), .y = config.snapToPixel(ty) };
    }

    /// Return the top-left corner of the visible area in world coordinates.
    pub fn getWorldOffset(self: *const Camera) struct { x: f32, y: f32 } {
        return .{
            .x = self.rl_camera.target.x - self.rl_camera.offset.x / self.rl_camera.zoom,
            .y = self.rl_camera.target.y - self.rl_camera.offset.y / self.rl_camera.zoom,
        };
    }
};

/// The level's upgrade disk. Position is the tile it occupies while in the world.
const Disk = struct {
    x: i32,
    y: i32,
    upgrade: Upgrade,
    state: enum { in_world, carried, installed },
};

/// A single line of scrolling credits text.
const CreditLine = struct {
    text: [:0]const u8,
    size: i32,
    color: rl.Color,
};

const credit_title = rl.Color{ .r = 100, .g = 180, .b = 255, .a = 255 }; // Programmer blue
const credit_body = rl.Color{ .r = 0, .g = 255, .b = 128, .a = 255 }; // Terminal green
const credit_dim = rl.Color{ .r = 150, .g = 150, .b = 160, .a = 255 }; // Muted grey (URLs)
const credit_track = rl.Color{ .r = 230, .g = 200, .b = 120, .a = 255 }; // Warm gold (track titles)

/// The end-credits roll. Scrolls from the bottom of the screen to the top.
const credit_lines = [_]CreditLine{
    .{ .text = "PROGRAMMER_MAN", .size = 48, .color = credit_title },
    .{ .text = "", .size = 80, .color = credit_body },
    .{ .text = "Thank You", .size = 40, .color = credit_body },
    .{ .text = "", .size = 40, .color = credit_body },

    .{ .text = "To the creators of Zig", .size = 28, .color = credit_body },
    .{ .text = "and the creators of Raylib", .size = 28, .color = credit_body },
    .{ .text = "for the tools that made this game possible", .size = 22, .color = credit_body },
    .{ .text = "", .size = 40, .color = credit_body },

    .{ .text = "To everyone who loves playing games", .size = 28, .color = credit_body },
    .{ .text = "and to everyone who creates them", .size = 28, .color = credit_body },
    .{ .text = "for others to enjoy", .size = 28, .color = credit_body },
    .{ .text = "", .size = 40, .color = credit_body },

    .{ .text = "A special thanks for the amazing 8-bit music", .size = 26, .color = credit_title },
    .{ .text = "found on OpenGameArt", .size = 22, .color = credit_body },
    .{ .text = "https://opengameart.org/", .size = 18, .color = credit_dim },
    .{ .text = "", .size = 28, .color = credit_body },

    .{ .text = "shiru8bit  -  Alex Semenov", .size = 24, .color = credit_body },
    .{ .text = "https://shiru.untergrund.net/", .size = 18, .color = credit_dim },
    .{ .text = "Lost In Hyperspace", .size = 20, .color = credit_track },
    .{ .text = "Lone Fighter", .size = 20, .color = credit_track },
    .{ .text = "Transmission", .size = 20, .color = credit_track },
    .{ .text = "Danger Streets", .size = 20, .color = credit_track },
    .{ .text = "Snowball Game", .size = 20, .color = credit_track },
    .{ .text = "", .size = 24, .color = credit_body },

    .{ .text = "request", .size = 24, .color = credit_body },
    .{ .text = "http://request.moe/", .size = 18, .color = credit_dim },
    .{ .text = "Their Spears Fell Like Rain", .size = 20, .color = credit_track },
    .{ .text = "", .size = 24, .color = credit_body },

    .{ .text = "quantumelle  -  Jordan Trudgett", .size = 24, .color = credit_body },
    .{ .text = "A Hero Is Born", .size = 20, .color = credit_track },
    .{ .text = "", .size = 24, .color = credit_body },

    .{ .text = "Tad Miller", .size = 24, .color = credit_body },
    .{ .text = "Amber Forest", .size = 20, .color = credit_track },
    .{ .text = "", .size = 50, .color = credit_body },

    .{ .text = "And finally...", .size = 28, .color = credit_body },

    // A full screen of blank space so every earlier line scrolls away and the
    // closing line rises into view — and comes to rest — entirely on its own.
    .{ .text = "", .size = config.SCREEN_HEIGHT, .color = credit_body },

    .{ .text = "Thanks for playing!", .size = 44, .color = credit_title },
};

/// Vertical advance between consecutive lines (pixels of padding added to size).
const CREDIT_LINE_PADDING: i32 = 16;

/// Total pixel height of the whole credits block (computed at comptime).
const credits_block_height: f32 = blk: {
    var h: f32 = 0;
    for (credit_lines) |line| {
        h += @floatFromInt(line.size + CREDIT_LINE_PADDING);
    }
    break :blk h;
};

pub const Game = struct {
    player: Player,
    tilemap: Tilemap,
    bugs: BugManager,
    sparks: SparkManager,
    moving_platforms: MovingPlatformManager,
    hacks: HackManager,
    camera: Camera,
    state: GameState,
    current_level: u8,
    music: ?audio.ChiptunePlayer,
    victory_music: ?audio.VictoryMusic,
    game_over_music: ?audio.GameOverMusic,
    opening_music: ?audio.OpeningMusic,
    credits_music: ?audio.CreditsMusic,
    origin_music: ?audio.OriginMusic,
    credits_scroll: f32,
    all_bugs_defeated: bool,
    terminal_pos: ?struct { x: i32, y: i32 },
    /// Top-left tile coords of the Server Room door, or null if this level has
    /// none. When null the level auto-optimizes at load so it stays completable.
    server_door_pos: ?struct { x: i32, y: i32 },
    /// This level's upgrade disk, or null if it has none.
    disk: ?Disk,
    /// Temporary message shown by showToast while toast_timer is positive.
    toast_buf: [96:0]u8,
    toast_timer: f32,
    /// The active Server Room scene, or null when the player is not inside one.
    /// The level world freezes (its updatePlaying stops running) while set.
    server_room: ?serverroom.ServerRoom,
    player_texture: ?rl.Texture2D,
    bug_texture: ?rl.Texture2D,
    tile_texture: ?rl.Texture2D,
    terminal_texture: ?rl.Texture2D,
    room_texture: ?rl.Texture2D,
    opening_texture: ?rl.Texture2D,
    /// Seconds the title screen has been up with its music playing.
    opening_timer: f32,
    story: Story,
    game_complete: bool,
    has_gamepad: bool,
    gamepad_name: ?[:0]const u8,
    /// Web autoplay gate: browsers mute all audio until the first user gesture,
    /// so on emscripten we hold off starting the opening track until then. On
    /// native there is no such restriction, so audio is armed from the start
    /// and behaviour is unchanged. (PM_BrowserGameplay.md Phase 4.)
    audio_armed: bool,
    /// Seconds of screen shake remaining. Set by a power stomp; counts down each
    /// frame and jitters the camera in render() while positive.
    shake_timer: f32,
    /// Scroll offset (pixels) of the pause screen's controls list. Reset every
    /// time the game is paused so the list always opens at the top.
    pause_scroll: f32,

    const Self = @This();
    const MAX_LEVELS: u8 = 4; // Total number of levels (Level 1 = index 0, ..., Level 4 = index 3)

    pub fn init() Self {
        // Audio device is initialized in main.zig
        // Load SFX first
        audio.loadSfx();

        const music_player: ?audio.ChiptunePlayer = audio.ChiptunePlayer.init() catch null;

        const victory_music_player: ?audio.VictoryMusic = audio.VictoryMusic.init() catch null;
        const game_over_music_player: ?audio.GameOverMusic = audio.GameOverMusic.init() catch null;
        const opening_music_player: ?audio.OpeningMusic = audio.OpeningMusic.init() catch null;
        const credits_music_player: ?audio.CreditsMusic = audio.CreditsMusic.init() catch null;
        const origin_music_player: ?audio.OriginMusic = audio.OriginMusic.init() catch null;

        const player_texture = rl.loadTexture("assets/sprites/player.png") catch null;
        const bug_texture = rl.loadTexture("assets/sprites/bugs.png") catch null;
        const tile_texture = rl.loadTexture("assets/sprites/tiles.png") catch null;
        const terminal_texture = rl.loadTexture("assets/sprites/terminal.png") catch null;
        const room_texture = rl.loadTexture("assets/sprites/room.png") catch null;
        const opening_texture = rl.loadTexture("assets/images/PM_OpeningImage.png") catch null;

        var game = Self{
            .player = Player.init(),
            .tilemap = Tilemap.initDefault(),
            .bugs = BugManager.init(),
            .sparks = SparkManager.init(),
            .moving_platforms = MovingPlatformManager.init(),
            .hacks = .{},
            .camera = Camera.init(),
            .state = .opening,
            .current_level = 0,
            .music = music_player,
            .victory_music = victory_music_player,
            .game_over_music = game_over_music_player,
            .opening_music = opening_music_player,
            .credits_music = credits_music_player,
            .origin_music = origin_music_player,
            .credits_scroll = 0,
            .opening_texture = opening_texture,
            .opening_timer = 0,
            .story = Story.init(),
            .all_bugs_defeated = false,
            .terminal_pos = null,
            .server_door_pos = null,
            .disk = null,
            .toast_buf = std.mem.zeroes([96:0]u8),
            .toast_timer = 0,
            .server_room = null,
            .player_texture = player_texture,
            .bug_texture = bug_texture,
            .tile_texture = tile_texture,
            .terminal_texture = terminal_texture,
            .room_texture = room_texture,
            .game_complete = false,
            .has_gamepad = false,
            .gamepad_name = null,
            // Native: armed immediately (no autoplay restriction). Web: wait
            // for the first user gesture before starting any track.
            .audio_armed = builtin.target.os.tag != .emscripten,
            .shake_timer = 0,
            .pause_scroll = 0,
        };

        // Only start the opening track now if audio is already armed (native).
        // On web, armAudio() starts it on the first input gesture instead.
        if (game.audio_armed) {
            if (game.opening_music) |*m| {
                m.play();
            }
        }

        return game;
    }

    pub fn deinit(self: *Self) void {
        if (self.music) |*music| {
            music.deinit();
        }
        if (self.victory_music) |*victory_music| {
            victory_music.deinit();
        }
        if (self.game_over_music) |*game_over_music| {
            game_over_music.deinit();
        }
        if (self.opening_music) |*opening_music| {
            opening_music.deinit();
        }
        if (self.credits_music) |*credits_music| {
            credits_music.deinit();
        }
        if (self.origin_music) |*origin_music| {
            origin_music.deinit();
        }
        self.story.deinit();
        if (self.opening_texture) |tex| {
            rl.unloadTexture(tex);
        }
        audio.unloadSfx();

        if (self.player_texture) |tex| {
            rl.unloadTexture(tex);
        }
        if (self.bug_texture) |tex| {
            rl.unloadTexture(tex);
        }
        if (self.tile_texture) |tex| {
            rl.unloadTexture(tex);
        }
        if (self.terminal_texture) |tex| {
            rl.unloadTexture(tex);
        }
        if (self.room_texture) |tex| {
            rl.unloadTexture(tex);
        }
    }

    /// Camera's world-space X offset (pixels from left edge of level).
    pub fn getCameraWorldX(self: *const Self) f32 {
        const wo = self.camera.getWorldOffset();
        return wo.x;
    }

    /// Looping background track for a given level index.
    fn levelMusicPath(level: u8) [:0]const u8 {
        return switch (level) {
            0 => "assets/music/lost_in_hyperspace.mp3",
            1 => "assets/music/danger_streets.mp3",
            2 => "assets/music/lone_fighter.mp3",
            3 => "assets/music/transmission.mp3",
            else => "assets/music/lost_in_hyperspace.mp3",
        };
    }

    /// Track that plays inside the Server Room.
    const server_room_music = "assets/music/bit_space.mp3";

    pub fn loadLevel(self: *Self, level: u8) void {
        self.current_level = level;

        // Reset tilemap (keep current dimensions; loadLevel can resize if needed)
        self.tilemap = Tilemap.initDefault();
        self.tilemap.setBackgroundTheme(switch (level) {
            0 => .motherboard,
            1 => .cooling_bay,
            2 => .core_chamber,
            3 => .silicon_ascent,
            else => .motherboard,
        });

        // Reset bugs
        self.bugs.reset();

        // Reset sparks
        self.sparks.reset();

        // Reset moving platforms
        self.moving_platforms.reset();

        // Forget the old level's hackable platforms, charges, and cooldowns
        self.hacks.reset();

        // Reset terminal state
        self.all_bugs_defeated = false;

        // Reset Server Room door (set from level data below when present)
        self.server_door_pos = null;
        self.server_room = null;

        // Drop the old level's disk (set from level data below when present)
        self.disk = null;
        self.toast_timer = 0;

        // Player spawn defaults (overridden by JSON data when available)
        var spawn_x: i32 = config.SPAWN_TILE_X;
        var spawn_y: i32 = config.SPAWN_TILE_Y;

        // Load level data
        switch (level) {
            0 => {
                if (tilemap_builder.loadLevel1FromJson(&self.tilemap)) |level_data| {
                    self.applyLevelData(level_data, &spawn_x, &spawn_y);
                } else |_| {
                    // Fallback to hardcoded level if JSON parsing fails
                    tilemap_builder.createLevel1(&self.tilemap);
                    self.spawnBugsLevel1();
                    self.spawnSparksLevel1();
                    self.terminal_pos = .{ .x = 6, .y = 28 };
                }
            },
            1 => {
                if (tilemap_builder.loadLevelFromJson(&self.tilemap, "assets/data/level2.json")) |level_data| {
                    self.applyLevelData(level_data, &spawn_x, &spawn_y);
                } else |_| {
                    // Fallback to hardcoded Level 1 if Level 2 JSON fails
                    tilemap_builder.createLevel1(&self.tilemap);
                    self.spawnBugsLevel1();
                    self.spawnSparksLevel1();
                    self.terminal_pos = .{ .x = 6, .y = 28 };
                }
            },
            2 => {
                if (tilemap_builder.loadLevelFromJson(&self.tilemap, "assets/data/level3.json")) |level_data| {
                    self.applyLevelData(level_data, &spawn_x, &spawn_y);
                } else |_| {
                    // Fallback to hardcoded Level 1 if Level 3 JSON fails
                    tilemap_builder.createLevel1(&self.tilemap);
                    self.spawnBugsLevel1();
                    self.spawnSparksLevel1();
                    self.terminal_pos = .{ .x = 6, .y = 28 };
                }
            },
            3 => {
                if (tilemap_builder.loadLevelFromJson(&self.tilemap, "assets/data/level4.json")) |level_data| {
                    self.applyLevelData(level_data, &spawn_x, &spawn_y);
                } else |_| {
                    tilemap_builder.createLevel1(&self.tilemap);
                    self.spawnBugsLevel1();
                    self.spawnSparksLevel1();
                    self.terminal_pos = .{ .x = 6, .y = 28 };
                }
            },
            else => {
                // Default fallback for any unknown level index
                tilemap_builder.createLevel1(&self.tilemap);
                self.spawnBugsLevel1();
                self.spawnSparksLevel1();
                self.terminal_pos = .{ .x = 6, .y = 28 };
            },
        }

        // Defensive: a level with no Server Room door (old JSON or the hardcoded
        // createLevel1 fallback) has nothing to run the optimizing script, so it
        // would soft-lock once dual-objective gating lands. Mark such levels
        // optimized at load so they stay completable.
        if (self.server_door_pos == null) {
            self.tilemap.system_optimized = true;
        }

        // Switch background music based on level (only if not in opening state)
        if (self.state != .opening) {
            if (self.music) |*music| {
                music.switchTrack(levelMusicPath(level));
            }
        }

        // Reset player and position at the level's spawn point
        // Preserve score, lives, and upgrades across level transitions
        const saved_score = self.player.score;
        const saved_lives = self.player.lives;
        const saved_upgrades = self.player.upgrades;
        self.player = Player.init();
        self.player.score = saved_score;
        self.player.lives = saved_lives;
        self.player.upgrades = saved_upgrades;
        self.player.health = self.player.maxHealth(); // init() didn't know about the upgrades
        self.player.spawn_tile_x = spawn_x;
        self.player.spawn_tile_y = spawn_y;
        self.player.x = @as(f32, @floatFromInt(spawn_x * config.TILE_SIZE)) + config.PLAYER_WIDTH / 2;
        self.player.y = @as(f32, @floatFromInt(spawn_y * config.TILE_SIZE));
        self.state = .playing;

        // Snap the camera onto the new spawn point. Without this, the camera
        // keeps the previous level's position, and the very first frame after a
        // level transition renders with a stale/out-of-bounds camera (the
        // transition frame runs render() before updatePlaying re-clamps it).
        // For a narrow level following a wide one (e.g. Level 3 -> Level 4) that
        // stale x is past the new level's right edge, which made tilemap.render
        // compute start_col > end_col and panic.
        self.camera.follow(
            self.player.x,
            self.player.y - config.PLAYER_HEIGHT / 2.0,
            self.tilemap.getLevelPixelWidth(),
            self.tilemap.getLevelPixelHeight(),
        );
    }

    fn applyLevelData(self: *Self, level_data: tilemap_builder.LevelData, spawn_x: *i32, spawn_y: *i32) void {
        // Spawn bugs from loaded data
        for (0..level_data.bug_count) |i| {
            const bug = level_data.bug_spawns[i];
            const base_speed: f32 = switch (bug.kind) {
                .bug => config.BUG_WALK_SPEED,
                .beetle => config.BEETLE_WALK_SPEED,
            };
            const actual_speed = base_speed * bug.speed;
            self.bugs.spawn(bug.tile_x, bug.tile_y, bug.facing_right, actual_speed, bug.ai, bug.kind);
        }

        // Register spark spawn points from loaded data
        for (0..level_data.spark_count) |i| {
            const sp = level_data.spark_spawns[i];
            self.sparks.addSpawnPoint(
                @as(f32, @floatFromInt(sp.tile_x * config.TILE_SIZE)),
                @as(f32, @floatFromInt(sp.tile_y * config.TILE_SIZE)),
            );
        }

        // Tell spark manager how tall the level is (for deactivation)
        self.sparks.level_pixel_height = self.tilemap.getLevelPixelHeight();

        // Spawn moving platforms from loaded data
        for (0..level_data.moving_platform_count) |i| {
            self.moving_platforms.spawn(level_data.moving_platforms[i]);
        }

        for (level_data.hack_pads[0..level_data.hack_pad_count]) |pad| self.hacks.addPad(pad);

        self.terminal_pos = .{ .x = level_data.terminal_x, .y = level_data.terminal_y };
        if (level_data.has_server_door) {
            self.server_door_pos = .{ .x = level_data.server_door_x, .y = level_data.server_door_y };
        }
        if (level_data.disk) |disk| {
            self.disk = .{ .x = disk.tile_x, .y = disk.tile_y, .upgrade = disk.upgrade, .state = .in_world };
        }
        spawn_x.* = level_data.player_spawn_x;
        spawn_y.* = level_data.player_spawn_y;
    }

    fn spawnBugsLevel1(self: *Self) void {
        // Spawn bugs at strategic locations
        // Bug on ground floor, left side
        self.bugs.spawn(8, 34, true, config.BUG_WALK_SPEED, .walker, .bug);

        // Bug on ground floor, middle
        self.bugs.spawn(22, 34, false, config.BUG_WALK_SPEED, .walker, .bug);

        // Bug on Platform 2
        self.bugs.spawn(20, 27, true, config.BUG_WALK_SPEED, .walker, .bug);

        // Bug on Platform 3
        self.bugs.spawn(34, 23, false, config.BUG_WALK_SPEED, .walker, .bug);

        // Bug on high platform
        self.bugs.spawn(44, 17, true, config.BUG_WALK_SPEED, .walker, .bug);

        // NEW: Bug on bottom far-right platform
        self.bugs.spawn(46, 34, false, config.BUG_WALK_SPEED, .walker, .bug);

        // Green beetles: one of each behaviour, so the fallback level still
        // teaches all three the way the JSON level does.
        self.bugs.spawn(36, 34, false, config.BEETLE_WALK_SPEED, .charger, .beetle);
        self.bugs.spawn(10, 29, true, config.BEETLE_WALK_SPEED, .jumper, .beetle);
        self.bugs.spawn(78, 34, false, config.BEETLE_WALK_SPEED, .walker, .beetle);
    }

    /// Fallback: register hardcoded spark spawn points for Level 1.
    fn spawnSparksLevel1(self: *Self) void {
        const ts: f32 = @floatFromInt(config.TILE_SIZE);
        const spark_offset: f32 = 1.5 * ts; // 1.5 tiles below platform
        self.sparks.addSpawnPoint(20.0 * ts, (27.0 * ts) + spark_offset); // Platform 2
        self.sparks.addSpawnPoint(34.0 * ts, (23.0 * ts) + spark_offset); // Platform 3
        self.sparks.addSpawnPoint(44.0 * ts, (17.0 * ts) + spark_offset); // Platform 5
    }

    /// Web audio-unlock gate. On the first user gesture (mouse/key/gamepad) we
    /// mark audio as armed and start the track for whatever screen we're on. In
    /// practice the gesture always lands on the opening screen, since every
    /// later screen transition is itself driven by input (a gesture) and starts
    /// its own track. The same gesture also unlocks the browser's WebAudio
    /// context, so playback is audible from here on (SFX included).
    fn armAudio(self: *Self) void {
        self.audio_armed = true;
        switch (self.state) {
            .opening => if (self.opening_music) |*m| m.play(),
            else => {},
        }
    }

    pub fn update(self: *Self, dt: f32) void {
        // Hold off starting audio on web until the player starts the game: either
        // by clicking the shell's "Click to Start" button (webStartPressed) or by
        // any input that lands on the canvas (isUserGesture). On native
        // audio_armed is already true at init, so this is a no-op.
        if (!self.audio_armed and (webStartPressed() or controls.isUserGesture())) {
            self.armAudio();
        }

        // DEBUG PREVIEW: press F12 to jump straight to the end-credits roll.
        // Temporary aid for previewing the credits without a full playthrough.
        if (rl.isKeyPressed(.f12) and self.state != .credits) {
            if (self.music) |*m| m.stop();
            if (self.victory_music) |*m| m.stop();
            if (self.opening_music) |*m| m.stop();
            if (self.origin_music) |*m| m.stop();
            if (self.game_over_music) |*m| m.stop();
            if (self.credits_music) |*cm| cm.play();
            self.credits_scroll = 0;
            self.game_complete = true;
            self.state = .credits;
        }

        // Decay any active power-stomp screen shake. Done here (not in
        // updatePlaying) so it keeps settling even if the player pauses or the
        // state changes mid-shake, rather than freezing the camera jittered.
        if (self.shake_timer > 0) {
            self.shake_timer -= dt;
            if (self.shake_timer < 0) self.shake_timer = 0;
        }

        // Toasts keep expiring in the Server Room, but wait out a pause.
        if (self.toast_timer > 0 and self.state != .paused) self.toast_timer -= dt;

        self.tilemap.updateBackground(dt);
        const input = controls.poll();
        self.has_gamepad = input.has_gamepad;
        self.gamepad_name = input.gamepad_name;

        // Update music stream
        if (self.music) |*music| {
            music.update(dt);
        }

        // Update victory music stream
        if (self.victory_music) |*victory_music| {
            victory_music.update();
        }

        // Update game over music stream
        if (self.game_over_music) |*game_over_music| {
            game_over_music.update();
        }

        // Update opening music stream
        if (self.opening_music) |*opening_music| {
            opening_music.update();
        }

        // Update credits music stream
        if (self.credits_music) |*credits_music| {
            credits_music.update();
        }

        // Update origin story music stream
        if (self.origin_music) |*origin_music| {
            origin_music.update();
        }

        switch (self.state) {
            .opening => self.updateOpening(dt),
            .origin_story => self.updateOriginStory(dt),
            .playing => self.updatePlaying(dt, input),
            .paused => self.updatePaused(dt, input),
            .game_over => self.updateGameOver(input),
            .victory => self.updateVictory(input),
            .credits => self.updateCredits(dt, input),
            .server_room => self.updateServerRoom(dt, input),
        }

        // Last, so it sees whatever state this frame ended in.
        touch.setHackTarget(self.hackTargetOnScreen());
    }

    /// Where the current hack target is on screen, or null outside of play.
    fn hackTargetOnScreen(self: *const Self) ?rl.Rectangle {
        if (self.state != .playing) return null;
        const rect = self.hacks.targetRect() orelse return null;
        const view = self.camera.getWorldOffset();
        const zoom = config.CAMERA_ZOOM;
        return .{
            .x = (rect.x - view.x) * zoom,
            .y = (rect.y - view.y) * zoom,
            .width = rect.width * zoom,
            .height = rect.height * zoom,
        };
    }

    fn updateServerRoom(self: *Self, dt: f32, input: controls.FrameInput) void {
        // The level world is frozen while in the room — only the room updates.
        // Pause is intentionally inert here: the scene is seconds long and
        // resuming from a pause would eject the player back into .playing.
        if (self.server_room) |*room| {
            const events = room.update(dt, input);

            if (events.script_finished and !self.tilemap.system_optimized) {
                self.tilemap.system_optimized = true;
                self.player.addScore(config.OPTIMIZE_BONUS);
            }
            if (events.upgrade_installed) |upgrade| self.finishInstall(upgrade);
            // Last, because it discards the room. An unfinished script or install
            // is lost with it, and PM still has the disk.
            if (events.exit_requested) {
                self.server_room = null;
                self.state = .playing;
                // Restore this level's background track.
                if (self.music) |*music| music.switchTrack(levelMusicPath(self.current_level));
            }
        } else {
            // Defensive: no active room — fall back to normal play.
            self.state = .playing;
        }
    }

    /// The kiosk finished installing the carried disk: grant its upgrade, once.
    fn finishInstall(self: *Self, upgrade: Upgrade) void {
        if (self.carriedUpgrade() != upgrade) return;
        self.disk.?.state = .installed;
        self.player.installUpgrade(upgrade);
        self.player.addScore(config.UPGRADE_INSTALL_BONUS);
        audio.playUpgradeInstalled(config.SFX_VOLUME);
    }

    /// The upgrade on the disk PM is carrying, or null if he isn't carrying one.
    fn carriedUpgrade(self: *const Self) ?Upgrade {
        const disk = self.disk orelse return null;
        return if (disk.state == .carried) disk.upgrade else null;
    }

    /// The button that starts the game from the title screen.
    fn startPressed() bool {
        return rl.isKeyPressed(.enter) or rl.isKeyPressed(.kp_enter) or controls.isAnyGamepadButtonPressed() or touch.anyTapPressed();
    }

    fn startGame(self: *Self) void {
        if (self.opening_music) |*m| m.stop();
        self.state = .playing;
        self.loadLevel(0);
    }

    /// Show the title screen from the top, with its music.
    fn enterOpening(self: *Self) void {
        self.state = .opening;
        self.opening_timer = 0;
        webSmoothScaling(false);
        if (self.opening_music) |*m| m.play();
    }

    fn updateOpening(self: *Self, dt: f32) void {
        if (startPressed()) {
            self.startGame();
            return;
        }

        // Left alone, the title screen gives way to the origin story. On web the
        // clock waits for "Click to Start", which is when the music begins.
        if (!self.audio_armed) return;
        self.opening_timer += dt;
        if (self.opening_timer >= config.STORY_DELAY) {
            if (self.opening_music) |*m| m.stop();
            if (self.origin_music) |*m| m.play();
            self.story.restart();
            webSmoothScaling(true);
            self.state = .origin_story;
        }
    }

    fn updateOriginStory(self: *Self, dt: f32) void {
        // Any key, button, click or tap skips back to the title screen.
        const finished = self.story.update(dt) or controls.isUserGesture();
        if (self.origin_music) |*m| m.setFade(self.story.musicFade());
        if (finished) {
            if (self.origin_music) |*m| m.stop();
            self.enterOpening();
        }
    }

    fn updatePlaying(self: *Self, dt: f32, input: controls.FrameInput) void {
        // Check for pause
        if (input.pause_pressed) {
            self.state = .paused;
            self.pause_scroll = 0; // controls list always opens at the top
            return;
        }

        // Advance moving platforms first so their per-frame delta is current,
        // then run player tile physics, then land/carry the player on top.
        self.moving_platforms.update(dt);

        // Update player
        self.player.handleInput(input);
        self.player.update(dt, &self.tilemap);

        // Land the player on / carry the player with any ridden moving platform
        self.moving_platforms.resolvePlayer(&self.player);
        self.player.updatePose(dt);

        self.updateDiskPickup();

        // Update enemies
        // Chargers need the player's position to decide when to lock on.
        self.bugs.update(dt, &self.tilemap, self.player.x, self.player.y);

        // Update sparks
        self.sparks.update(dt);

        // Update camera to follow player
        self.camera.follow(
            self.player.x,
            self.player.y - config.PLAYER_HEIGHT / 2.0, // Centre on player's middle
            self.tilemap.getLevelPixelWidth(),
            self.tilemap.getLevelPixelHeight(),
        );

        // Before the collisions, so a bug launched this frame can't hurt PM.
        self.updateHack(dt, input.hack_pressed);

        // Check player-enemy collisions. A power stomp (smashing a bug at high
        // fall speed) kicks off a screen shake for extra impact.
        if (self.bugs.checkPlayerCollision(&self.player, dt)) {
            self.shake_timer = config.SCREEN_SHAKE_DURATION;
        }

        // Check player-spark collisions
        self.sparks.checkPlayerCollision(&self.player);

        // Check for player death (game over)
        if (self.player.state == .dead) {
            // Stop background music and play game over track
            if (self.music) |*music| {
                music.stop();
            }
            if (self.game_over_music) |*game_over_music| {
                game_over_music.play();
            }
            self.state = .game_over;
            return; // a submit on this same frame must not open a door or win the level
        }

        // Check if all bugs defeated (but don't trigger victory yet)
        if (self.bugs.getActiveCount() == 0 and !self.all_bugs_defeated) {
            self.all_bugs_defeated = true;
        }

        // Server Room door: stepping into it and pressing submit switches to the
        // room scene. The player's world position, camera, bugs, sparks, and
        // platforms are untouched — the world freezes and resumes intact on exit.
        if (self.canEnterServerRoom() and input.submit_pressed) {
            self.server_room = serverroom.ServerRoom.enter(
                self.current_level,
                self.tilemap.system_optimized,
                self.carriedUpgrade(),
            );
            self.player.vx = 0; // or he would slide on when he comes back out
            self.state = .server_room;
            // Swap the level track for the Server Room theme.
            if (self.music) |*music| music.switchTrack(server_room_music);
        }

        // Check for terminal interaction to submit PR and win. Both objectives
        // must be complete: all bugs squashed AND the system optimized.
        if (self.all_bugs_defeated and self.tilemap.system_optimized) {
            if (self.terminal_pos) |term| {
                const term_x = @as(f32, @floatFromInt(term.x * config.TILE_SIZE));
                const term_y = @as(f32, @floatFromInt(term.y * config.TILE_SIZE));
                const term_w: f32 = 32.0;
                const term_h: f32 = 48.0;

                const player_rect = self.player.getRect();
                const overlaps = player_rect.x < term_x + term_w and
                    player_rect.x + player_rect.width > term_x and
                    player_rect.y < term_y + term_h and
                    player_rect.y + player_rect.height > term_y;

                if (overlaps and input.submit_pressed) {
                    // STOP BACKGROUND MUSIC AND PLAY VICTORY MUSIC
                    if (self.music) |*music| {
                        music.stop();
                    }
                    if (self.victory_music) |*victory_music| {
                        victory_music.play();
                    }

                    // Determine if this is the final level
                    self.game_complete = (self.current_level >= Self.MAX_LEVELS - 1);
                    self.state = .victory;
                }
            }
        }
    }

    /// Track the hack target, and reward PM for any bugs a hack launches.
    fn updateHack(self: *Self, dt: f32, pressed: bool) void {
        const view = self.camera.getWorldOffset();
        const result = self.hacks.update(
            dt,
            pressed,
            self.player.upgrades.has(.hack),
            .{ .x = self.player.x, .y = self.player.y - config.PLAYER_HEIGHT / 2.0 },
            .{ .x = view.x, .y = view.y, .width = config.VIEW_WIDTH, .height = config.VIEW_HEIGHT },
            &self.bugs,
        );
        if (result.launched == 0) return;

        self.player.addScore(result.points);
        self.shake_timer = config.SCREEN_SHAKE_DURATION;
        audio.playHackLaunch(config.SFX_VOLUME);
    }

    /// Pick up the level's disk when the player touches it.
    fn updateDiskPickup(self: *Self) void {
        if (self.disk) |*disk| {
            if (disk.state != .in_world) return;

            const tile_size: f32 = @floatFromInt(config.TILE_SIZE);
            const disk_rect = rl.Rectangle{
                .x = @floatFromInt(disk.x * config.TILE_SIZE),
                .y = @floatFromInt(disk.y * config.TILE_SIZE),
                .width = tile_size,
                .height = tile_size,
            };
            if (!rl.checkCollisionRecs(self.player.getRect(), disk_rect)) return;

            disk.state = .carried;
            self.player.addScore(config.DISK_PICKUP_POINTS);
            audio.playDiskPickup(config.SFX_VOLUME);
            self.showToast("Got {s}! Take it to the Server Room", .{disk.upgrade.fileName()});
        }
    }

    /// Show a short message for TOAST_DURATION seconds, replacing any current one.
    fn showToast(self: *Self, comptime fmt: []const u8, args: anytype) void {
        _ = std.fmt.bufPrintZ(&self.toast_buf, fmt, args) catch return;
        self.toast_timer = config.TOAST_DURATION;
    }

    fn updatePaused(self: *Self, dt: f32, input: controls.FrameInput) void {
        // Resume: the pause key/button again, or (on touch) the pause button in
        // the corner or the RESUME pill — both report as pause_pressed. A tap
        // anywhere else on the menu scrolls the controls list instead, so a
        // swipe over the list can't dump the player back into play.
        if (input.pause_pressed) {
            self.state = .playing;
            return;
        }

        // Scroll the controls list (keys, wheel, stick, or a finger drag).
        self.pause_scroll = std.math.clamp(
            self.pause_scroll + controls.menuScrollDelta(dt),
            0,
            pauseMaxScroll(),
        );
    }

    /// Forget everything earned this run. loadLevel carries these across level
    /// changes, so a new run has to clear them explicitly.
    fn resetRun(self: *Self) void {
        self.player.lives = config.INITIAL_LIVES;
        self.player.score = 0;
        self.player.upgrades = .{};
    }

    fn updateGameOver(self: *Self, input: controls.FrameInput) void {
        if (input.restart_pressed or touch.anyTapPressed()) {
            // Stop game over music before restarting
            if (self.game_over_music) |*game_over_music| {
                game_over_music.stop();
            }
            // Full reset: go back to level 1 with fresh lives, score, and upgrades
            self.resetRun();
            self.loadLevel(0);
        }
    }

    fn updateVictory(self: *Self, input: controls.FrameInput) void {
        if (self.game_complete) {
            // Final victory — once the victory fanfare has played, any button
            // rolls the end credits.
            if (controls.isAnyInputPressed() or touch.anyTapPressed()) {
                if (self.victory_music) |*victory_music| {
                    victory_music.stop();
                }
                if (self.credits_music) |*credits_music| {
                    credits_music.play();
                }
                self.credits_scroll = 0;
                self.state = .credits;
            }
        } else {
            // Level complete — press Enter to advance to next level
            if (input.submit_pressed or touch.anyTapPressed()) {
                if (self.victory_music) |*victory_music| {
                    victory_music.stop();
                }
                if (self.current_level + 1 < Self.MAX_LEVELS) {
                    self.loadLevel(self.current_level + 1);
                }
            }
        }
    }

    /// Highest scroll value — credits stop here so the final lines rest on
    /// screen rather than disappearing off the top.
    fn creditsMaxScroll() f32 {
        const last = credit_lines[credit_lines.len - 1];
        const last_h: f32 = @floatFromInt(last.size + CREDIT_LINE_PADDING);
        const screen_h: f32 = @floatFromInt(config.SCREEN_HEIGHT);
        const rest_y: f32 = screen_h * 0.45; // Final line settles ~45% down
        return screen_h - rest_y + (credits_block_height - last_h);
    }

    fn updateCredits(self: *Self, dt: f32, input: controls.FrameInput) void {
        // Scroll the credits upward until the final line settles into place,
        // faster for as long as the jump button (or a finger) is held down.
        const max_scroll = creditsMaxScroll();
        if (self.credits_scroll < max_scroll) {
            const fast = input.jump_down or touch.isAnyDown();
            const speed = if (fast) config.CREDITS_FAST_SCROLL_SPEED else config.CREDITS_SCROLL_SPEED;
            self.credits_scroll += speed * dt;
            if (self.credits_scroll > max_scroll) self.credits_scroll = max_scroll;
        }

        // Once the roll has finished, return to the opening screen — same
        // music and image the player sees when first starting the game.
        if (self.credits_scroll >= max_scroll and (input.restart_pressed or touch.anyTapPressed())) {
            if (self.credits_music) |*credits_music| {
                credits_music.stop();
            }
            self.game_complete = false;
            self.credits_scroll = 0;
            self.current_level = 0;
            self.resetRun();
            self.enterOpening();
        }
    }

    /// Current per-frame camera jitter for the power-stomp screen shake. Returns
    /// a zero vector when no shake is active. The magnitude eases out linearly as
    /// the timer runs down so the shake settles instead of cutting off abruptly.
    fn shakeOffset(self: *const Self) rl.Vector2 {
        if (self.shake_timer <= 0) return .{ .x = 0, .y = 0 };
        const falloff = self.shake_timer / config.SCREEN_SHAKE_DURATION; // 1 -> 0
        const mag = config.SCREEN_SHAKE_MAGNITUDE * falloff;
        const rx: f32 = @floatFromInt(rl.getRandomValue(-100, 100));
        const ry: f32 = @floatFromInt(rl.getRandomValue(-100, 100));
        // Whole pixels, so the art stays sharp while it shakes.
        return .{ .x = @round((rx / 100.0) * mag), .y = @round((ry / 100.0) * mag) };
    }

    /// A subtle flashing prompt, centered near the bottom of the screen.
    fn renderPrompt(text: [:0]const u8, y: i32, font_size: i32) void {
        const x = @divTrunc(config.GAME_WIDTH - rl.measureText(text, font_size), 2);
        // Flash text using time (sine wave)
        const time = @as(f32, @floatCast(rl.getTime()));
        var color = config.HUD_COLOR;
        color.a = @intFromFloat(127.0 + 127.0 * @sin(time * 4.0));
        rl.drawText(text, x, y, font_size, color);
    }

    pub fn render(self: *Self) void {
        if (self.state == .credits) {
            self.renderCredits();
            return;
        }

        if (self.state == .server_room) {
            if (self.server_room) |*room| {
                room.render(self.player_texture, self.room_texture, self.tilemap.background_time, self.has_gamepad);
            }
            // Keep web touch buttons usable inside the room.
            touch.render(self.state);
            return;
        }

        if (self.state == .origin_story) {
            self.story.render();
            renderPrompt("PRESS ANY BUTTON TO SKIP", config.GAME_HEIGHT - 32, 16);
            return;
        }

        if (self.state == .opening) {
            rl.clearBackground(rl.Color.black);
            if (self.opening_texture) |tex| {
                const src = rl.Rectangle{
                    .x = 0,
                    .y = 0,
                    .width = @floatFromInt(tex.width),
                    .height = @floatFromInt(tex.height),
                };
                const dest = rl.Rectangle{
                    .x = 0,
                    .y = 0,
                    .width = @floatFromInt(config.GAME_WIDTH),
                    .height = @floatFromInt(config.GAME_HEIGHT),
                };
                rl.drawTexturePro(tex, src, dest, rl.Vector2{ .x = 0, .y = 0 }, 0, rl.Color.white);
            }
            renderPrompt("PRESS ENTER OR ANY CONTROLLER BUTTON TO START", config.GAME_HEIGHT - 60, 20);
            return;
        }

        // === World-space rendering (scrolls with camera) ===
        // Jitter the camera while a power-stomp shake is active. The offset is
        // saved and restored around the draw so the shake never accumulates and
        // camera.follow (which only sets target) stays unaffected.
        const shake = self.shakeOffset();
        const base_offset = self.camera.rl_camera.offset;
        self.camera.rl_camera.offset.x = base_offset.x + shake.x;
        self.camera.rl_camera.offset.y = base_offset.y + shake.y;

        self.camera.rl_camera.begin();
        {
            // Render background first
            self.tilemap.renderBackground();

            // Render tilemap (viewport-culled)
            const cam_wo = self.camera.getWorldOffset();
            self.tilemap.render(self.tile_texture, cam_wo.x, cam_wo.y);

            // Render hackable platform markings
            self.hacks.render(self.tilemap.background_time, self.player.upgrades.has(.hack));

            // Render terminal
            self.renderTerminal();

            // Render Server Room door
            self.renderServerDoor();

            // Render the upgrade disk waiting to be found
            self.renderDiskInWorld();

            // Render moving platforms (after tilemap, before bugs/player)
            self.moving_platforms.render(self.tile_texture);

            // Render sparks (behind bugs and player)
            self.sparks.render(self.tile_texture);

            // Render enemies
            self.bugs.render(self.bug_texture);

            // Render player
            // Render player
            if (self.player_texture) |tex| {
                self.player.render(tex);
            } else {
                const rect = self.player.getRect();
                rl.drawRectangleRec(rect, config.PLAYER_COLOR);
            }
        }
        self.camera.rl_camera.end();
        // Restore the un-jittered offset for the next frame's follow/clamp logic.
        self.camera.rl_camera.offset = base_offset;

        // === Screen-space rendering (HUD & overlays — not affected by camera) ===
        // The pause screen is a full-screen menu and reuses the same corners as
        // the HUD, so the HUD steps aside for it rather than showing through the
        // dim behind the controls list.
        if (self.state != .paused) {
            self.player.renderHUD(self.has_gamepad, self.gamepad_name);

            // Two-task status line under the HUD (bugs remaining + system state).
            self.renderTaskStatus();
        }

        // Adaptive objective hint — always points at whatever task is left.
        if (self.state == .playing) {
            self.renderObjectiveHint();
        }

        // Prompt the player to enter the Server Room while standing at the door
        // (suppressed once there is nothing left to do inside).
        if (self.state == .playing and self.canEnterServerRoom()) {
            self.renderServerDoorHint();
        }

        if (self.state == .playing and self.toast_timer > 0) {
            self.renderHintBox(std.mem.sliceTo(&self.toast_buf, 0), 155);
        }

        // Render state-specific overlays
        switch (self.state) {
            .paused => self.renderPausedOverlay(),
            .victory => self.renderVictoryOverlay(),
            else => {},
        }

        // On-screen touch controls (web/tablet only; no-op on native and until a
        // touch is detected). Drawn last so the buttons sit above the HUD/overlays.
        touch.render(self.state);
    }

    // --- Pause screen layout (all in the 800x600 framebuffer) ---------------
    // The pause screen is the game's controls menu: nothing advertises the
    // bindings during play, and the web page around the canvas carries no
    // legend, so everything the player needs to look up lives in the scrolling
    // list below. The rows themselves come from controls.reference_entries.
    const PAUSE_VIEW_TOP: i32 = 138;
    /// Bottom of the scroll viewport. The strip below it stays clear for the
    /// touch RESUME button (touch.resume_rect).
    const PAUSE_VIEW_BOTTOM: i32 = 526;
    const PAUSE_MARGIN: i32 = 84; // left edge of the list / action column
    const PAUSE_COL_KEY: i32 = 236;
    const PAUSE_COL_PAD: i32 = 520;
    const PAUSE_ROW_H: i32 = 27;
    const PAUSE_NOTE_H: i32 = 22;
    const PAUSE_SECTION_H: i32 = 40;
    const PAUSE_COLUMNS_H: i32 = 26;
    const PAUSE_ROW_SIZE: i32 = 18;
    const PAUSE_SMALL_SIZE: i32 = 16;

    fn pauseEntryHeight(entry: controls.ReferenceEntry) i32 {
        return switch (entry) {
            .row => PAUSE_ROW_H,
            .note => PAUSE_NOTE_H,
            .section => PAUSE_SECTION_H,
            .columns => PAUSE_COLUMNS_H,
            .gap => |px| px,
        };
    }

    fn pauseContentHeight() i32 {
        var content: i32 = 0;
        for (controls.reference_entries) |entry| content += pauseEntryHeight(entry);
        return content;
    }

    /// How far the controls list can scroll before its last line is on screen.
    /// 0 when the whole list already fits (desktop, where there are no touch or
    /// browser sections), which also hides the scroll affordances.
    fn pauseMaxScroll() f32 {
        const overflow = pauseContentHeight() - (PAUSE_VIEW_BOTTOM - PAUSE_VIEW_TOP);
        return if (overflow > 0) @floatFromInt(overflow) else 0;
    }

    fn renderPausedOverlay(self: *Self) void {
        // Dim the frozen world so the menu text reads clearly over it.
        rl.drawRectangle(0, 0, config.SCREEN_WIDTH, config.SCREEN_HEIGHT, .{ .r = 0, .g = 0, .b = 0, .a = 210 });

        const dim = rl.Color{ .r = 110, .g = 150, .b = 130, .a = 255 };

        const title_w = rl.measureText("PAUSED", 40);
        rl.drawText("PAUSED", @divTrunc(config.SCREEN_WIDTH - title_w, 2), 24, 40, config.HUD_COLOR);

        var resume_buf: [96]u8 = undefined;
        const resume_prompt = controls.getActionPrompt(.pause, self.has_gamepad);
        const resume_text = std.fmt.bufPrintZ(&resume_buf, "Press {s} to resume", .{resume_prompt}) catch "Press P or ESC to resume";
        const resume_w = rl.measureText(resume_text, 20);
        rl.drawText(resume_text, @divTrunc(config.SCREEN_WIDTH - resume_w, 2), 72, 20, config.HUD_COLOR);

        rl.drawText("CONTROLS", PAUSE_MARGIN, 104, 24, config.HUD_COLOR);
        rl.drawLine(PAUSE_MARGIN, 132, config.SCREEN_WIDTH - PAUSE_MARGIN, 132, dim);

        const max_scroll = pauseMaxScroll();
        if (max_scroll > 0) {
            const hint = "scroll: Up / Down, wheel, stick, or swipe";
            const hint_w = rl.measureText(hint, PAUSE_SMALL_SIZE);
            rl.drawText(hint, config.SCREEN_WIDTH - PAUSE_MARGIN - hint_w, 112, PAUSE_SMALL_SIZE, dim);
        }

        // The list itself, clipped to its viewport so scrolled-off rows don't
        // bleed into the title or the RESUME button.
        rl.beginScissorMode(0, PAUSE_VIEW_TOP, config.SCREEN_WIDTH, PAUSE_VIEW_BOTTOM - PAUSE_VIEW_TOP);
        var y: i32 = PAUSE_VIEW_TOP - @as(i32, @intFromFloat(self.pause_scroll));
        for (controls.reference_entries) |entry| {
            switch (entry) {
                .columns => {
                    rl.drawText("KEYBOARD", PAUSE_COL_KEY, y, PAUSE_SMALL_SIZE, dim);
                    rl.drawText("CONTROLLER", PAUSE_COL_PAD, y, PAUSE_SMALL_SIZE, dim);
                },
                .section => |label| rl.drawText(label, PAUSE_MARGIN, y + 12, 20, config.HUD_COLOR),
                .row => |row| {
                    rl.drawText(row.label, PAUSE_MARGIN, y, PAUSE_ROW_SIZE, config.HUD_COLOR);
                    rl.drawText(row.keyboard, PAUSE_COL_KEY, y, PAUSE_ROW_SIZE, rl.Color.white);
                    if (row.pad.len > 0) {
                        rl.drawText(row.pad, PAUSE_COL_PAD, y, PAUSE_ROW_SIZE, rl.Color.white);
                    }
                },
                .note => |note| rl.drawText(note, PAUSE_MARGIN, y, PAUSE_SMALL_SIZE, dim),
                .gap => {},
            }
            y += pauseEntryHeight(entry);
        }
        rl.endScissorMode();

        // Scrollbar down the right edge — how much list there is and where you
        // are in it. Sits outside the text columns, so it can't collide with a
        // row the way an arrow between the rule and the first row would.
        if (max_scroll > 0) {
            const view_h: i32 = PAUSE_VIEW_BOTTOM - PAUSE_VIEW_TOP;
            const track_x: i32 = config.SCREEN_WIDTH - PAUSE_MARGIN + 12;
            var track_dim = dim;
            track_dim.a = 90;
            rl.drawRectangle(track_x, PAUSE_VIEW_TOP, 5, view_h, track_dim);

            const view_f: f32 = @floatFromInt(view_h);
            const thumb_h: f32 = @max(28, view_f * view_f / @as(f32, @floatFromInt(pauseContentHeight())));
            const thumb_y: f32 = @as(f32, @floatFromInt(PAUSE_VIEW_TOP)) +
                (view_f - thumb_h) * (self.pause_scroll / max_scroll);
            rl.drawRectangle(track_x, @intFromFloat(thumb_y), 5, @intFromFloat(thumb_h), config.HUD_COLOR);
        }
    }

    fn renderVictoryOverlay(self: *Self) void {
        // Semi-transparent overlay
        var overlay_color = rl.Color.black;
        overlay_color.a = 150;
        rl.drawRectangle(0, 0, config.SCREEN_WIDTH, config.SCREEN_HEIGHT, overlay_color);

        var green = rl.Color.green;
        green.a = 255;

        if (self.game_complete) {
            // Final victory — all levels beaten
            rl.drawText("You beat the game!", config.SCREEN_WIDTH / 2 - 160, config.SCREEN_HEIGHT / 2 - 60, 40, green);
            rl.drawText("All PRs merged successfully!", config.SCREEN_WIDTH / 2 - 160, config.SCREEN_HEIGHT / 2 - 15, 24, green);

            // Final score display
            var score_buf: [64]u8 = undefined;
            const score_text = std.fmt.bufPrintZ(&score_buf, "Final Score: {d}", .{self.player.score}) catch "Final Score: ???";
            rl.drawText(score_text, config.SCREEN_WIDTH / 2 - 80, config.SCREEN_HEIGHT / 2 + 25, 24, config.HUD_COLOR);

            const credits_text = "Press any button for the credits";
            const credits_text_width = rl.measureText(credits_text, 20);
            const credits_x: i32 = @divTrunc(config.SCREEN_WIDTH - credits_text_width, 2);
            rl.drawText(credits_text, credits_x, config.SCREEN_HEIGHT / 2 + 65, 20, config.HUD_COLOR);
        } else {
            // Level complete — more levels ahead
            // Show which level was completed (current_level is 0-indexed, display as 1-indexed)
            var level_buf: [64]u8 = undefined;
            const level_text = std.fmt.bufPrintZ(&level_buf, "PR Submitted - Level {d} Complete!", .{self.current_level + 1}) catch "PR Submitted - Level Complete!";
            // Measure and center the level text to ensure proper alignment on any screen size
            const level_text_width: i32 = rl.measureText(level_text, 32);
            const level_x: i32 = @divTrunc(config.SCREEN_WIDTH - level_text_width, 2);
            rl.drawText(level_text, level_x, config.SCREEN_HEIGHT / 2 - 60, 32, green);

            // Score display
            var score_buf: [64]u8 = undefined;
            const score_text = std.fmt.bufPrintZ(&score_buf, "Score: {d}", .{self.player.score}) catch "Score: ???";
            const score_text_width: i32 = rl.measureText(score_text, 24);
            const score_x: i32 = @divTrunc(config.SCREEN_WIDTH - score_text_width, 2);
            rl.drawText(score_text, score_x, config.SCREEN_HEIGHT / 2 - 10, 24, config.HUD_COLOR);

            var continue_buf: [112]u8 = undefined;
            const continue_prompt = controls.getActionPrompt(.submit, self.has_gamepad);
            const continue_text = std.fmt.bufPrintZ(&continue_buf, "Press {s} to continue", .{continue_prompt}) catch "Press Enter to continue";
            const continue_text_width = rl.measureText(continue_text, 20);
            const continue_x: i32 = @divTrunc(config.SCREEN_WIDTH - continue_text_width, 2);
            rl.drawText(continue_text, continue_x, config.SCREEN_HEIGHT / 2 + 30, 20, config.HUD_COLOR);
        }
    }

    fn renderCredits(self: *Self) void {
        // NOTE: do NOT clear the framebuffer here. main.zig already clears the
        // whole frame to BACKGROUND_COLOR and then draws the animated circuit
        // background (background.render) *before* this runs. Clearing again
        // would wipe that backdrop. On native it only survived by accident —
        // raylib's batched geometry flushed after the clear — but on the web
        // build the clear erased the chips/traces/grid, leaving just the dots.

        // First line's top starts just below the screen, then rises as the
        // scroll value grows.
        var cursor_y: f32 = @as(f32, @floatFromInt(config.SCREEN_HEIGHT)) - self.credits_scroll;

        for (credit_lines) |line| {
            const line_h: f32 = @floatFromInt(line.size + CREDIT_LINE_PADDING);

            // Only draw lines that fall within (or just outside) the viewport.
            if (line.text.len > 0 and cursor_y > -line_h and cursor_y < @as(f32, @floatFromInt(config.SCREEN_HEIGHT))) {
                const text_width = rl.measureText(line.text, line.size);
                const x = @divTrunc(config.SCREEN_WIDTH - text_width, 2);
                rl.drawText(line.text, x, @intFromFloat(cursor_y), line.size, line.color);
            }

            cursor_y += line_h;
        }

        // Mention the speed-up as the roll begins; it fades out before the text
        // has climbed far, so nothing sits on top of the credits.
        const hint_fade = std.math.clamp((200 - self.credits_scroll) / 60, 0, 1);
        if (hint_fade > 0) {
            const hint = if (touch.isActive()) "Hold to speed up" else if (self.has_gamepad) "Hold Space or A / Cross to speed up" else "Hold Space to speed up";
            var hint_color = credit_dim;
            hint_color.a = @intFromFloat(255 * hint_fade);
            rl.drawText(hint, config.SCREEN_WIDTH - rl.measureText(hint, 16) - 16, 16, 16, hint_color);
        }

        // Once the roll has settled, show a gentle flashing restart prompt.
        if (self.credits_scroll >= creditsMaxScroll()) {
            var prompt_buf: [96]u8 = undefined;
            const restart_prompt = controls.getActionPrompt(.restart, self.has_gamepad);
            const prompt = std.fmt.bufPrintZ(&prompt_buf, "Press {s} to play again", .{restart_prompt}) catch "Press R to play again";
            const prompt_width = rl.measureText(prompt, 18);
            const prompt_x: i32 = @divTrunc(config.SCREEN_WIDTH - prompt_width, 2);

            const time = @as(f32, @floatCast(rl.getTime()));
            const alpha = @as(u8, @intFromFloat(127.0 + 127.0 * @sin(time * 4.0)));
            var prompt_color = config.HUD_COLOR;
            prompt_color.a = alpha;
            rl.drawText(prompt, prompt_x, config.SCREEN_HEIGHT - 40, 18, prompt_color);
        }
    }

    /// True when the player is overlapping the Server Room door and has something
    /// to do inside: a system to optimize or a disk to install.
    fn canEnterServerRoom(self: *const Self) bool {
        if (self.tilemap.system_optimized and self.carriedUpgrade() == null) return false;
        if (self.server_door_pos) |door| {
            const dx = @as(f32, @floatFromInt(door.x * config.TILE_SIZE));
            const dy = @as(f32, @floatFromInt(door.y * config.TILE_SIZE));
            const dw: f32 = 16.0; // 1 tile wide
            const dh: f32 = 32.0; // 2 tiles tall

            const player_rect = self.player.getRect();
            return player_rect.x < dx + dw and
                player_rect.x + player_rect.width > dx and
                player_rect.y < dy + dh and
                player_rect.y + player_rect.height > dy;
        }
        return false;
    }

    /// Draw the Server Room door in the world: a lit 32x48 doorway with a "SERVER"
    /// sign and a status light. It is drawn larger than the 16x32 tiles it occupies,
    /// centered on them with its base on the platform, so it stands out on a phone.
    /// The part PM has to touch is still those tiles.
    ///
    /// The light blinks red while the system is bugged, then glows steady green. If a
    /// disk is still to be installed, it blinks in the disk's color instead of green.
    /// The doorway pulses while there is something to do inside, and dims after that.
    fn renderServerDoor(self: *Self) void {
        const door = self.server_door_pos orelse return;
        const w: i32 = 32;
        const h: i32 = 48;
        const cx = door.x * config.TILE_SIZE + @divTrunc(config.TILE_SIZE, 2);
        const px = cx - @divTrunc(w, 2);
        const py = (door.y + 2) * config.TILE_SIZE - h;

        const time = self.tilemap.background_time;
        const blink_on = @sin(time * 9.0) > 0.0;
        const carried = self.carriedUpgrade();
        const has_task = !self.tilemap.system_optimized or carried != null;
        const status = if (!self.tilemap.system_optimized)
            rl.Color{ .r = 255, .g = 70, .b = 60, .a = 255 }
        else if (carried) |upgrade|
            config.upgradeColor(upgrade)
        else
            rl.Color{ .r = 0, .g = 220, .b = 100, .a = 255 };
        const light_color = if (blink_on or !has_task)
            status
        else
            rl.Color{ .r = status.r / 4, .g = status.g / 4, .b = status.b / 4, .a = 255 };

        // Light spilling out: stacked translucent circles, brightest in the middle.
        const pulse = 0.5 + 0.5 * @sin(time * 3.0);
        if (has_task) {
            const glow = rl.Color{ .r = 120, .g = 215, .b = 255, .a = @intFromFloat(20.0 + 16.0 * pulse) };
            for ([_]f32{ 54, 42, 31 }) |radius| {
                rl.drawCircle(cx, py + @divTrunc(h, 2), radius + 3.0 * pulse, glow);
            }
        }

        // Frame, then the lit doorway with the seam of its sliding doors.
        const frame = if (has_task)
            rl.Color{ .r = 205, .g = 235, .b = 250, .a = 255 }
        else
            rl.Color{ .r = 105, .g = 125, .b = 140, .a = 255 };
        rl.drawRectangle(px, py, w, h, frame);
        rl.drawRectangle(px + 2, py + 2, w - 4, h - 2, rl.Color{ .r = 22, .g = 30, .b = 40, .a = 255 });
        const lit = if (has_task)
            rl.Color{ .r = 60, .g = @intFromFloat(150.0 + 45.0 * pulse), .b = @intFromFloat(190.0 + 50.0 * pulse), .a = 255 }
        else
            rl.Color{ .r = 38, .g = 72, .b = 88, .a = 255 };
        rl.drawRectangle(px + 5, py + 13, w - 10, h - 13, lit);
        rl.drawRectangle(cx - 1, py + 13, 2, h - 13, rl.Color{ .r = 22, .g = 30, .b = 40, .a = 255 });

        rl.drawCircle(cx, py + 7, 4, light_color);

        // Sign above the door, on a dark plate so the background can't swallow it.
        const label = "SERVER";
        const label_size = 14;
        const label_w = rl.measureText(label, label_size);
        const label_x = cx - @divTrunc(label_w, 2);
        rl.drawRectangle(label_x - 4, py - 20, label_w + 8, 17, rl.Color{ .r = 10, .g = 16, .b = 24, .a = 220 });
        rl.drawText(label, label_x, py - 18, label_size, frame);
    }

    /// Screen-space "enter the Server Room" prompt shown while at the door.
    fn renderServerDoorHint(self: *Self) void {
        var hint_buf: [128]u8 = undefined;
        const submit_prompt = controls.getActionPrompt(.submit, self.has_gamepad);
        const hint = std.fmt.bufPrintZ(&hint_buf, "Press {s} to enter the Server Room", .{submit_prompt}) catch "Press to enter the Server Room";
        const hint_y: i32 = 125;

        const hint_text_width: i32 = rl.measureText(hint, 18);
        const padding: i32 = 10;
        const hint_x: i32 = @divTrunc(config.SCREEN_WIDTH - hint_text_width, 2);

        var bg_color = rl.Color.black;
        bg_color.a = 180;
        rl.drawRectangle(hint_x - padding, hint_y - 5, hint_text_width + (padding * 2), 30, bg_color);

        rl.drawText(hint, hint_x, hint_y, 18, config.HUD_COLOR);
    }

    fn renderDiskInWorld(self: *const Self) void {
        const disk = self.disk orelse return;
        if (disk.state != .in_world) return;

        const time = self.tilemap.background_time;
        const half_tile: f32 = @as(f32, @floatFromInt(config.TILE_SIZE)) / 2.0;
        // Rests a little above the tile's center so the bob clears the platform.
        const cx = @as(f32, @floatFromInt(disk.x * config.TILE_SIZE)) + half_tile;
        const cy = @as(f32, @floatFromInt(disk.y * config.TILE_SIZE)) + half_tile - 3.0 +
            @sin(time * 3.0) * config.DISK_BOB_HEIGHT;

        // Soft pulsing glow: stacked translucent circles, brightest in the middle.
        const pulse = 0.5 + 0.5 * @sin(time * 4.0);
        var glow = config.upgradeColor(disk.upgrade);
        glow.a = @intFromFloat(18.0 + 22.0 * pulse);
        for ([_]f32{ 20, 15, 11 }) |radius| {
            rl.drawCircleV(.{ .x = cx, .y = cy }, radius + 2.0 * pulse, glow);
        }

        drawFloppy(cx, cy, disk.upgrade);
    }

    /// Draw a 14x14 floppy disk centered on (cx, cy).
    fn drawFloppy(cx: f32, cy: f32, upgrade: Upgrade) void {
        const Part = struct { x: f32, y: f32, w: f32, h: f32, color: rl.Color };
        const outline = rl.Color{ .r = 15, .g = 18, .b = 24, .a = 255 };
        const metal = rl.Color{ .r = 200, .g = 205, .b = 215, .a = 255 };
        const label = rl.Color{ .r = 245, .g = 245, .b = 235, .a = 255 };
        const accent = config.upgradeColor(upgrade);

        const parts = [_]Part{
            .{ .x = 0, .y = 0, .w = 14, .h = 14, .color = outline },
            .{ .x = 1, .y = 1, .w = 12, .h = 12, .color = accent },
            .{ .x = 4, .y = 1, .w = 6, .h = 4, .color = metal }, // shutter
            .{ .x = 7, .y = 2, .w = 2, .h = 2, .color = outline }, // shutter window
            .{ .x = 3, .y = 7, .w = 8, .h = 6, .color = label },
            .{ .x = 4, .y = 9, .w = 6, .h = 1, .color = accent }, // label text
        };
        for (parts) |part| {
            rl.drawRectangleRec(.{
                .x = cx + part.x - 7.0,
                .y = cy + part.y - 7.0,
                .width = part.w,
                .height = part.h,
            }, part.color);
        }
    }

    /// Draw the terminal PM submits his PR at: locked, then glowing once both tasks are done.
    fn renderTerminal(self: *const Self) void {
        const term = self.terminal_pos orelse return;
        const px = term.x * config.TILE_SIZE;
        const py = term.y * config.TILE_SIZE;
        const size = config.TILE_SIZE * 2;
        const unlocked = self.all_bugs_defeated and self.tilemap.system_optimized;
        const time = self.tilemap.background_time;

        // Light spilling out, like the Server Room door's, to draw the player over.
        if (unlocked) {
            const pulse = 0.5 + 0.5 * @sin(time * 3.0);
            const glow = rl.Color{ .r = 90, .g = 255, .b = 150, .a = @intFromFloat(20.0 + 16.0 * pulse) };
            for ([_]f32{ 48, 37, 27 }) |radius| {
                rl.drawCircle(px + size / 2, py + size / 2, radius + 3.0 * pulse, glow);
            }
        }

        if (self.terminal_texture) |tex| {
            terminal_sprite.draw(tex, unlocked, time, @floatFromInt(px), @floatFromInt(py));
        } else {
            rl.drawRectangle(px, py, size, size, if (unlocked) config.HUD_COLOR else config.CHIP_COLOR);
        }
    }

    /// Compact task checklist under the HUD: bugs remaining and system state, then
    /// the optional disk on its own line if this level has one. Each item turns HUD-green when done, dim grey while outstanding.
    /// ASCII only — the default font has no check glyph, so "OK"/"--" stand in.
    fn renderTaskStatus(self: *Self) void {
        const status_y: i32 = 105;
        const pending = rl.Color{ .r = 150, .g = 150, .b = 160, .a = 255 };

        // Bugs task.
        const bugs_left = self.bugs.getActiveCount();
        var bugs_buf: [32]u8 = undefined;
        const bugs_text = if (self.all_bugs_defeated)
            std.fmt.bufPrintZ(&bugs_buf, "BUGS [OK]", .{}) catch "BUGS [OK]"
        else
            std.fmt.bufPrintZ(&bugs_buf, "BUGS [{d} left]", .{bugs_left}) catch "BUGS [-- left]";
        const bugs_color = if (self.all_bugs_defeated) config.HUD_COLOR else pending;
        rl.drawText(bugs_text, 10, status_y, 16, bugs_color);

        // System task, drawn just to the right of the bugs item.
        const gap: i32 = 20;
        const sys_x = 10 + rl.measureText(bugs_text, 16) + gap;
        const sys_text = if (self.tilemap.system_optimized) "SYS [OK]" else "SYS [ERR]";
        const sys_color = if (self.tilemap.system_optimized) config.HUD_COLOR else pending;
        rl.drawText(sys_text, sys_x, status_y, 16, sys_color);

        // Disk, on the next line: the row above already runs under the hint box.
        if (self.disk) |disk| {
            const disk_y: i32 = 123;
            switch (disk.state) {
                .in_world => rl.drawText("DISK [FIND]", 10, disk_y, 16, pending),
                .carried => rl.drawText("DISK [HELD]", 10, disk_y, 16, config.upgradeColor(disk.upgrade)),
                .installed => rl.drawText("DISK [OK]", 10, disk_y, 16, config.HUD_COLOR),
            }
        }
    }

    /// Adaptive objective hint. Points at whichever task is still outstanding —
    /// bugs, the system optimization, or (once both are done) the PR terminal, with
    /// a reminder first if PM still has a disk he would lose by finishing.
    /// Silent early game while both tasks remain, matching the previous behavior.
    fn renderObjectiveHint(self: *Self) void {
        const bugs_done = self.all_bugs_defeated;
        const system_done = self.tilemap.system_optimized;
        const objective_hint_y: i32 = 90;

        if (bugs_done and !system_done) {
            self.renderHintBox("Bugs squashed! Update the system in the Server Room", objective_hint_y);
        } else if (system_done and !bugs_done) {
            self.renderHintBox("System updated! Squash the remaining bugs", objective_hint_y);
        } else if (bugs_done and system_done and self.carriedUpgrade() != null) {
            self.renderHintBox("All tasks complete! You still have a disk to install", objective_hint_y);
        } else if (bugs_done and system_done) {
            var hint_buf: [128]u8 = undefined;
            const submit_prompt = controls.getActionPrompt(.submit, self.has_gamepad);
            const hint = std.fmt.bufPrintZ(&hint_buf, "All tasks complete! Submit your PR at the terminal - press {s}", .{submit_prompt}) catch "All tasks complete! Submit your PR at the terminal";
            self.renderHintBox(hint, objective_hint_y);
        }
        // Neither done → no hint (unchanged early-game silence).
    }

    /// Draw a horizontally centered hint string at `hint_y` inside a dark padded
    /// box sized to the text. Shared by the objective hint and toasts.
    fn renderHintBox(self: *Self, hint: [:0]const u8, hint_y: i32) void {
        _ = self;

        // Measure the exact pixel width of the hint text and add padding so the
        // background box always covers the full length of the rendered text.
        const hint_text_width: i32 = rl.measureText(hint, 18);
        const padding: i32 = 10;
        const hint_x: i32 = @divTrunc(config.SCREEN_WIDTH - hint_text_width, 2);

        // Background box
        var bg_color = rl.Color.black;
        bg_color.a = 180;
        rl.drawRectangle(hint_x - padding, hint_y - 5, hint_text_width + (padding * 2), 30, bg_color);

        // Hint text
        rl.drawText(hint, hint_x, hint_y, 18, config.HUD_COLOR);
    }
};

test "pause list scrolls to exactly its last line, never past it" {
    const view_h = Game.PAUSE_VIEW_BOTTOM - Game.PAUSE_VIEW_TOP;
    try std.testing.expect(view_h > 0);
    try std.testing.expect(Game.pauseContentHeight() > 0);

    const max_scroll = Game.pauseMaxScroll();
    try std.testing.expect(max_scroll >= 0);

    if (Game.pauseContentHeight() > view_h) {
        // Scrolled all the way down, the last line sits on the bottom edge.
        try std.testing.expectEqual(
            Game.pauseContentHeight() - view_h,
            @as(i32, @intFromFloat(max_scroll)),
        );
    } else {
        // Whole list already visible — no scrolling, no scrollbar.
        try std.testing.expectEqual(@as(f32, 0), max_scroll);
    }
}

/// A Game with no window, audio, or textures, for driving game logic in tests.
fn testGame() Game {
    return .{
        .player = Player.init(),
        .tilemap = Tilemap.initDefault(),
        .bugs = BugManager.init(),
        .sparks = SparkManager.init(),
        .moving_platforms = MovingPlatformManager.init(),
        .hacks = .{},
        .camera = Camera.init(),
        .state = .playing,
        .current_level = 0,
        .music = null,
        .victory_music = null,
        .game_over_music = null,
        .opening_music = null,
        .credits_music = null,
        .origin_music = null,
        .credits_scroll = 0,
        .all_bugs_defeated = false,
        .terminal_pos = null,
        .server_door_pos = null,
        .disk = null,
        .toast_buf = std.mem.zeroes([96:0]u8),
        .toast_timer = 0,
        .server_room = null,
        .player_texture = null,
        .bug_texture = null,
        .tile_texture = null,
        .terminal_texture = null,
        .room_texture = null,
        .opening_texture = null,
        .opening_timer = 0,
        .story = .{},
        .game_complete = false,
        .has_gamepad = false,
        .gamepad_name = null,
        .audio_armed = true,
        .shake_timer = 0,
        .pause_scroll = 0,
    };
}

test "disk is picked up once, survives losing a life, and is replaced by the next level's" {
    var game = testGame();
    game.loadLevel(0);
    game.updateDiskPickup(); // still at the spawn point, nowhere near it
    try std.testing.expect(game.disk.?.state == .in_world);

    // Stand on the disk's tile.
    game.player.x = @floatFromInt(game.disk.?.x * config.TILE_SIZE);
    game.player.y = @floatFromInt((game.disk.?.y + 1) * config.TILE_SIZE);
    game.updateDiskPickup();
    game.updateDiskPickup();
    try std.testing.expect(game.disk.?.state == .carried);
    try std.testing.expectEqual(config.DISK_PICKUP_POINTS, game.player.score);
    try std.testing.expect(game.toast_timer > 0);
    try std.testing.expectEqualStrings(
        "Got HIGH_JUMP.EXE! Take it to the Server Room",
        std.mem.sliceTo(&game.toast_buf, 0),
    );

    game.player.health = 1;
    game.player.invincible_timer = 0;
    game.player.takeDamage();
    try std.testing.expectEqual(config.INITIAL_LIVES - 1, game.player.lives);
    try std.testing.expect(game.disk.?.state == .carried);

    game.loadLevel(1);
    try std.testing.expect(game.disk.?.state == .in_world);
    try std.testing.expectEqual(Upgrade.extra_hp, game.disk.?.upgrade);
    try std.testing.expect(game.toast_timer <= 0);

    // An unknown level uses the hardcoded fallback, which has no disk.
    game.loadLevel(99);
    try std.testing.expect(game.disk == null);
}

fn testInput(submit: bool) controls.FrameInput {
    return .{
        .move_x = 0,
        .jump_pressed = false,
        .jump_down = false,
        .run_down = false,
        .submit_pressed = submit,
        .pause_pressed = false,
        .restart_pressed = false,
        .hack_pressed = false,
        .has_gamepad = false,
        .gamepad_name = null,
    };
}

/// Level 1 with its disk already picked up and PM standing at the Server Room door.
fn testGameAtDoor() Game {
    var game = testGame();
    game.loadLevel(0);
    game.bugs.reset(); // nothing to interrupt the test
    const door = game.server_door_pos.?;
    game.player.x = @floatFromInt(door.x * config.TILE_SIZE + 8);
    game.player.y = @floatFromInt((door.y + 2) * config.TILE_SIZE);
    game.disk.?.state = .carried;
    return game;
}

/// Submit at the door in the level. Returns whether that let PM in.
fn testEnterRoom(game: *Game) bool {
    game.updatePlaying(1.0 / 60.0, testInput(true));
    return game.state == .server_room;
}

/// Submit at `x` in the room, then let `seconds` pass.
fn testUseRoom(game: *Game, x: f32, seconds: f32) void {
    const dt: f32 = 1.0 / 60.0;
    game.server_room.?.pm_x = x;
    var elapsed: f32 = 0;
    while (elapsed < seconds and game.state == .server_room) : (elapsed += dt) {
        game.updateServerRoom(dt, testInput(elapsed == 0));
    }
}

const TEST_ROOM_DOOR: f32 = 60;
const TEST_ROOM_KIOSK: f32 = 140;
const TEST_ROOM_TERMINAL: f32 = 600;

fn expectAllInstalled(game: *Game) !void {
    try std.testing.expect(game.tilemap.system_optimized);
    try std.testing.expect(game.disk.?.state == .installed);
    try std.testing.expect(game.player.upgrades.has(.high_jump));
    try std.testing.expectEqual(config.OPTIMIZE_BONUS + config.UPGRADE_INSTALL_BONUS, game.player.score);

    // Nothing left to do inside, so the door is closed for good.
    if (game.state == .server_room) testUseRoom(game, TEST_ROOM_DOOR, 0.1);
    try std.testing.expectEqual(GameState.playing, game.state);
    try std.testing.expect(!testEnterRoom(game));
}

test "disk then optimize, on separate visits" {
    var game = testGameAtDoor();
    try std.testing.expect(testEnterRoom(&game));
    testUseRoom(&game, TEST_ROOM_KIOSK, 3.0);
    try std.testing.expectEqual(config.UPGRADE_INSTALL_BONUS, game.player.score);
    testUseRoom(&game, TEST_ROOM_DOOR, 0.1);

    // Back in to optimize. The kiosk has no disk to take this time.
    try std.testing.expect(testEnterRoom(&game));
    testUseRoom(&game, TEST_ROOM_KIOSK, 3.0);
    try std.testing.expectEqual(config.UPGRADE_INSTALL_BONUS, game.player.score);
    testUseRoom(&game, TEST_ROOM_TERMINAL, 6.0);
    try expectAllInstalled(&game);
}

test "optimize then disk, re-entering the optimized room" {
    var game = testGameAtDoor();
    game.disk.?.state = .in_world;
    try std.testing.expect(testEnterRoom(&game));
    testUseRoom(&game, TEST_ROOM_TERMINAL, 6.0);
    testUseRoom(&game, TEST_ROOM_DOOR, 0.1);
    try std.testing.expect(!testEnterRoom(&game)); // optimized, and no disk yet

    // Going in and out with the disk pays nothing until it is installed, and
    // leaving mid-install keeps the disk.
    game.disk.?.state = .carried;
    for (0..3) |_| {
        try std.testing.expect(testEnterRoom(&game));
        testUseRoom(&game, TEST_ROOM_TERMINAL, 6.0);
        testUseRoom(&game, TEST_ROOM_KIOSK, 1.0);
        testUseRoom(&game, TEST_ROOM_DOOR, 0.1);
        try std.testing.expect(game.disk.?.state == .carried);
        try std.testing.expectEqual(config.OPTIMIZE_BONUS, game.player.score);
    }

    try std.testing.expect(testEnterRoom(&game));
    testUseRoom(&game, TEST_ROOM_KIOSK, 3.0);
    try expectAllInstalled(&game);
}

test "disk and optimize in one visit" {
    var game = testGameAtDoor();
    try std.testing.expect(testEnterRoom(&game));
    testUseRoom(&game, TEST_ROOM_KIOSK, 0.5);
    testUseRoom(&game, TEST_ROOM_TERMINAL, 6.0);
    try expectAllInstalled(&game);
}

test "leaving mid-script discards its progress" {
    var game = testGameAtDoor();
    try std.testing.expect(testEnterRoom(&game));
    testUseRoom(&game, TEST_ROOM_TERMINAL, 2.0);
    testUseRoom(&game, TEST_ROOM_DOOR, 0.1);
    try std.testing.expect(!game.tilemap.system_optimized);
    try std.testing.expect(testEnterRoom(&game));
    try std.testing.expectEqual(serverroom.ScriptState.idle, game.server_room.?.script_state);
}

test "a level with no server door never lets the player in" {
    var game = testGameAtDoor();
    game.loadLevel(99); // hardcoded fallback
    try std.testing.expect(game.tilemap.system_optimized);
    try std.testing.expect(!game.canEnterServerRoom());
    try std.testing.expect(!testEnterRoom(&game));
}

test "installed upgrades work at once, carry into later levels, and end with the run" {
    var game = testGameAtDoor();

    // Level 1's disk, installed while hurt: High Jump is granted, with no heal.
    game.player.health = 1;
    try std.testing.expect(testEnterRoom(&game));
    testUseRoom(&game, TEST_ROOM_KIOSK, 3.0);
    try std.testing.expect(game.player.upgrades.has(.high_jump));
    try std.testing.expectEqual(@as(i32, 1), game.player.health);

    // Level 2's disk: Extra Hit Point heals to the new maximum.
    game.loadLevel(1);
    try std.testing.expectEqual(config.BASE_HEALTH, game.player.health);
    game.bugs.reset();
    const door = game.server_door_pos.?;
    game.player.x = @floatFromInt(door.x * config.TILE_SIZE + 8);
    game.player.y = @floatFromInt((door.y + 2) * config.TILE_SIZE);
    game.disk.?.state = .carried;
    game.player.health = 1;
    try std.testing.expect(testEnterRoom(&game));
    testUseRoom(&game, TEST_ROOM_KIOSK, 3.0);
    try std.testing.expectEqual(config.BASE_HEALTH + 1, game.player.health);

    // Both carry into the next level, which starts at the raised maximum.
    game.loadLevel(2);
    try std.testing.expect(game.player.upgrades.has(.high_jump));
    try std.testing.expectEqual(config.BASE_HEALTH + 1, game.player.health);

    // Restarting after a game over clears both.
    game.state = .game_over;
    var restart = testInput(false);
    restart.restart_pressed = true;
    game.updateGameOver(restart);
    try std.testing.expectEqual(GameState.playing, game.state);
    try std.testing.expect(!game.player.upgrades.has(.high_jump));
    try std.testing.expectEqual(config.BASE_HEALTH, game.player.maxHealth());
    try std.testing.expectEqual(config.BASE_HEALTH, game.player.health);
}

/// PM's last hit point on his last life, with a bug walking into him.
fn testAboutToDie(game: *Game) void {
    game.player.lives = 1;
    game.player.health = 1;
    game.player.invincible_timer = 0;
    game.player.on_ground = true;
    const tile_x: i32 = @intFromFloat(game.player.x / config.TILE_SIZE);
    const tile_y: i32 = @intFromFloat(game.player.y / config.TILE_SIZE);
    game.bugs.spawn(tile_x, tile_y - 1, true, 0, .walker, .bug);
}

fn expectFreshRun(game: *const Game) !void {
    try std.testing.expectEqual(@as(u8, 0), game.current_level);
    try std.testing.expectEqual(config.INITIAL_LIVES, game.player.lives);
    try std.testing.expectEqual(@as(i32, 0), game.player.score);
    try std.testing.expectEqual(@as(usize, 0), game.player.upgrades.owned.count());
    try std.testing.expectEqual(config.BASE_HEALTH, game.player.health);
    try std.testing.expect(game.disk.?.state == .in_world);
    try std.testing.expectEqual(Upgrade.high_jump, game.disk.?.upgrade);
}

test "game over while carrying a disk and owning upgrades starts a clean run" {
    var game = testGameAtDoor();
    game.loadLevel(2);
    for (std.enums.values(Upgrade)) |upgrade| game.player.installUpgrade(upgrade);
    game.player.score = 1234;
    game.disk.?.state = .carried;
    game.bugs.reset();
    game.updatePlaying(1.0 / 60.0, testInput(false)); // settle on the ground
    testAboutToDie(&game);
    game.updatePlaying(1.0 / 60.0, testInput(false));
    try std.testing.expectEqual(GameState.game_over, game.state);

    var restart = testInput(false);
    restart.restart_pressed = true;
    game.updateGameOver(restart);
    try std.testing.expectEqual(GameState.playing, game.state);
    try expectFreshRun(&game);
}

test "losing the last life beats pressing submit on the same frame" {
    // At the Server Room door...
    var game = testGameAtDoor();
    testAboutToDie(&game);
    game.updatePlaying(1.0 / 60.0, testInput(true));
    try std.testing.expectEqual(GameState.game_over, game.state);
    try std.testing.expect(game.server_room == null);

    // ...and at the PR terminal, with everything done.
    game = testGameAtTerminal(0);
    testAboutToDie(&game);
    game.all_bugs_defeated = true;
    game.updatePlaying(1.0 / 60.0, testInput(true));
    try std.testing.expectEqual(GameState.game_over, game.state);
}

/// `level` with both tasks done and PM standing at its PR terminal.
fn testGameAtTerminal(level: u8) Game {
    var game = testGame();
    game.loadLevel(level);
    game.bugs.reset();
    game.tilemap.system_optimized = true;
    const terminal = game.terminal_pos.?;
    game.player.x = @floatFromInt((terminal.x + 1) * config.TILE_SIZE);
    game.player.y = @floatFromInt((terminal.y + 2) * config.TILE_SIZE);
    return game;
}

test "finishing a level with an uninstalled disk forfeits only that upgrade" {
    var game = testGameAtTerminal(1);
    game.player.upgrades.add(.high_jump);
    game.player.score = 700;
    game.player.lives = 2;
    game.disk.?.state = .carried;
    game.updatePlaying(1.0 / 60.0, testInput(true));
    try std.testing.expectEqual(GameState.victory, game.state);

    game.updateVictory(testInput(true));
    try std.testing.expectEqual(GameState.playing, game.state);
    try std.testing.expectEqual(@as(u8, 2), game.current_level);
    try std.testing.expect(game.carriedUpgrade() == null);
    try std.testing.expectEqual(Upgrade.hack, game.disk.?.upgrade);
    try std.testing.expect(game.disk.?.state == .in_world);
    try std.testing.expect(game.player.upgrades.has(.high_jump));
    try std.testing.expect(!game.player.upgrades.has(.extra_hp));
    try std.testing.expectEqual(@as(i32, 700), game.player.score);
    try std.testing.expectEqual(@as(i32, 2), game.player.lives);
}

test "a new game after the credits starts with nothing from the last run" {
    var game = testGameAtTerminal(3);
    for (std.enums.values(Upgrade)) |upgrade| game.player.installUpgrade(upgrade);
    game.player.score = 9999;
    game.player.lives = 1;
    game.disk.?.state = .carried;
    game.updatePlaying(1.0 / 60.0, testInput(true));
    try std.testing.expectEqual(GameState.victory, game.state);
    try std.testing.expect(game.game_complete);

    // The button that leaves the victory screen is read straight from raylib.
    game.state = .credits;
    var restart = testInput(false);
    restart.restart_pressed = true;
    game.updateCredits(1.0 / 60.0, restart); // still rolling
    try std.testing.expectEqual(GameState.credits, game.state);
    game.credits_scroll = Game.creditsMaxScroll();
    game.updateCredits(1.0 / 60.0, restart);
    try std.testing.expectEqual(GameState.opening, game.state);
    try std.testing.expect(!game.game_complete);

    game.loadLevel(0); // what the opening screen does
    try expectFreshRun(&game);
}

test "holding the jump button speeds up the credits until it is released" {
    var game = testGame();
    game.state = .credits;
    var held = testInput(false);
    held.jump_down = true;

    game.updateCredits(1, testInput(false));
    try std.testing.expectEqual(config.CREDITS_SCROLL_SPEED, game.credits_scroll);
    game.updateCredits(1, held);
    try std.testing.expectEqual(config.CREDITS_SCROLL_SPEED + config.CREDITS_FAST_SCROLL_SPEED, game.credits_scroll);
    game.updateCredits(1, testInput(false));
    try std.testing.expectEqual(2 * config.CREDITS_SCROLL_SPEED + config.CREDITS_FAST_SCROLL_SPEED, game.credits_scroll);

    // Still held when the roll ends: it stops there and waits.
    game.updateCredits(1000, held);
    game.updateCredits(1, held);
    try std.testing.expectEqual(Game.creditsMaxScroll(), game.credits_scroll);
    try std.testing.expectEqual(GameState.credits, game.state);
}

test "the title screen gives way to the origin story and back again" {
    var game = testGame();
    game.state = .opening;

    // Web: nothing counts down until the player clicks and the music starts.
    game.audio_armed = false;
    game.updateOpening(config.STORY_DELAY * 2);
    try std.testing.expectEqual(GameState.opening, game.state);

    game.audio_armed = true;
    game.updateOpening(config.STORY_DELAY - 1);
    try std.testing.expectEqual(GameState.opening, game.state);
    game.updateOpening(1);
    try std.testing.expectEqual(GameState.origin_story, game.state);

    game.updateOriginStory(@import("story.zig").duration - 1);
    try std.testing.expectEqual(GameState.origin_story, game.state);
    game.updateOriginStory(1);
    try std.testing.expectEqual(GameState.opening, game.state);

    // The title gets its full time again, and so does the next showing.
    game.updateOpening(config.STORY_DELAY - 1);
    try std.testing.expectEqual(GameState.opening, game.state);
    game.updateOpening(1);
    game.updateOriginStory(1);
    try std.testing.expectEqual(GameState.origin_story, game.state);

    game.startGame();
    try std.testing.expectEqual(GameState.playing, game.state);
}

test "every level's terminal stands on a platform" {
    var game = testGame();
    for ([_]u8{ 0, 1, 2, 3, 99 }) |level| { // 99 is the hardcoded fallback
        game.loadLevel(level);
        const terminal = game.terminal_pos.?;
        for ([_]i32{ 0, 1 }) |column| {
            try std.testing.expect(game.tilemap.isSolid(terminal.x + column, terminal.y + 2));
            try std.testing.expect(!game.tilemap.isSolid(terminal.x + column, terminal.y + 1));
        }
    }
}

test "the hardcoded fallback level can be finished without a disk or Server Room" {
    var game = testGameAtTerminal(99);
    try std.testing.expect(game.disk == null);
    try std.testing.expect(game.server_door_pos == null);
    try std.testing.expectEqual(@as(usize, 0), game.hacks.count);
    game.updatePlaying(1.0 / 60.0, testInput(true));
    try std.testing.expectEqual(GameState.victory, game.state);
}

/// Level 3 with only two bugs left, both on its first hackable platform, and PM on
/// the ground underneath.
fn testGameUnderPad() Game {
    var game = testGame();
    game.loadLevel(2);
    game.bugs.reset();
    game.bugs.spawn(43, 26, true, config.BUG_WALK_SPEED, .walker, .bug);
    game.bugs.spawn(45, 26, false, config.BEETLE_WALK_SPEED, .walker, .beetle);
    game.player.x = 38 * config.TILE_SIZE;
    game.player.y = 35 * config.TILE_SIZE;
    game.player.invincible_timer = 100; // sparks fall here
    return game;
}

/// Press hack once in the level, then let `seconds` pass.
fn testHack(game: *Game, seconds: f32) void {
    const dt: f32 = 1.0 / 60.0;
    var press = testInput(false);
    press.hack_pressed = true;
    game.updatePlaying(dt, press);
    var elapsed = dt;
    while (elapsed < seconds) : (elapsed += dt) game.updatePlaying(dt, testInput(false));
}

test "hacking the last bugs scores them once and completes the bug task" {
    var game = testGameUnderPad();
    const points = config.POINTS_PER_STOMP + config.POINTS_PER_BEETLE;
    game.player.upgrades.add(.hack);

    testHack(&game, config.HACK_CHARGE_TIME + 0.1);
    try std.testing.expectEqual(points, game.player.score);
    try std.testing.expect(game.shake_timer > 0);
    try std.testing.expect(!game.all_bugs_defeated); // still in flight

    testHack(&game, config.HACK_LAUNCH_TIME + 0.1);
    try std.testing.expectEqual(@as(usize, 0), game.bugs.getActiveCount());
    try std.testing.expect(game.all_bugs_defeated);
    try std.testing.expectEqual(points, game.player.score);
}

test "hack does nothing without the upgrade" {
    var game = testGameUnderPad();
    testHack(&game, 2.0);
    try std.testing.expectEqual(@as(usize, 2), game.bugs.getActiveCount());
    try std.testing.expectEqual(@as(i32, 0), game.player.score);
    try std.testing.expect(game.hackTargetOnScreen() == null);
}

test "every level load clears the hack pads, charges, and cooldowns" {
    var game = testGameUnderPad();
    game.player.upgrades.add(.hack);
    testHack(&game, 0.1);
    try std.testing.expect(game.hacks.pads[0].state == .charging);

    game.loadLevel(2);
    try std.testing.expectEqual(@as(usize, 5), game.hacks.count);
    for (game.hacks.pads[0..game.hacks.count]) |pad| try std.testing.expect(pad.state == .ready);
    try std.testing.expect(game.hacks.target == null);

    game.loadLevel(99); // hardcoded fallback
    try std.testing.expectEqual(@as(usize, 0), game.hacks.count);
}

test "the touch target follows a camera that scrolls both ways, only during play" {
    var game = testGame();
    game.loadLevel(3);
    game.player.upgrades.add(.hack);
    game.player.invincible_timer = 100;
    game.player.x = 32 * config.TILE_SIZE; // under the y=74 platform, mid-tower
    game.player.y = 79 * config.TILE_SIZE;
    game.updatePlaying(1.0 / 60.0, testInput(false));

    const world = game.hacks.targetRect().?;
    const screen = game.hackTargetOnScreen().?;
    try std.testing.expectEqual(@as(f32, 74 * config.TILE_SIZE), world.y);
    // This far from the level's edges, PM's middle is at the center of the screen,
    // give or take the half pixel the camera snaps by.
    try std.testing.expectApproxEqAbs(400 + (world.x - game.player.x) * config.CAMERA_ZOOM, screen.x, 0.51);
    try std.testing.expectApproxEqAbs(300 + (world.y - (game.player.y - config.PLAYER_HEIGHT / 2.0)) * config.CAMERA_ZOOM, screen.y, 0.51);

    for ([_]GameState{ .paused, .server_room, .victory, .game_over }) |state| {
        game.state = state;
        try std.testing.expect(game.hackTargetOnScreen() == null);
    }
}

test "PM stands, walks, and double jumps on a moving platform like on the ground" {
    const dt: f32 = 1.0 / 60.0;
    var game = testGame();
    game.loadLevel(3);
    game.bugs.reset();
    game.player.upgrades.add(.double_jump);
    const platform = &game.moving_platforms.platforms[0]; // a horizontal one
    platform.x = 460; // partway along, with nothing low overhead
    game.player.x = platform.x + platform.width / 2;
    game.player.y = platform.y;

    // Carried along, but standing still.
    const start_x = game.player.x;
    for (0..30) |i| {
        game.updatePlaying(dt, testInput(false));
        if (i > 0) try std.testing.expect(game.player.state == .idle);
    }
    try std.testing.expect(game.player.x > start_x + 20);

    // Walking on it moves his legs.
    var walk = testInput(false);
    walk.move_x = 0.5; // full speed would carry him off the end
    var frames_seen: u8 = 0;
    for (0..15) |_| {
        game.updatePlaying(dt, walk);
        try std.testing.expect(game.player.state == .walking);
        frames_seen |= @as(u8, 1) << @intCast(game.player.anim_frame);
    }
    try std.testing.expect(@popCount(frames_seen) > 1);

    // One jump off it, one in mid-air, and no third.
    var jump = testInput(false);
    jump.jump_down = true;
    for ([_]bool{ true, true, false }) |works| {
        jump.jump_pressed = true;
        game.updatePlaying(dt, jump);
        try std.testing.expectEqual(works, game.player.vy < -300);
        jump.jump_pressed = false;
        for (0..15) |_| game.updatePlaying(dt, jump);
        try std.testing.expect(!game.player.on_ground);
    }
}
