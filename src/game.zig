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
const Bug = @import("enemy.zig").Bug;
const Watcher = @import("enemy.zig").Watcher;
const terminal_sprite = @import("terminal_sprite.zig");
const AiType = @import("tilemap.zig").AiType;
const SparkManager = @import("hazards.zig").SparkManager;
const HotSpotManager = @import("hazards.zig").HotSpotManager;
const MovingPlatformManager = @import("platform.zig").MovingPlatformManager;
const HackManager = @import("hack.zig").HackManager;
const audio = @import("audio.zig");
const touch = @import("touch.zig");
const serverroom = @import("serverroom.zig");
const Story = @import("story.zig").Story;
const Upgrade = @import("upgrades.zig").Upgrade;
const highscores = @import("highscores.zig");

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

/// Web only: keeps the page's F key from toggling fullscreen while it is a letter.
fn webTyping(typing: bool) void {
    if (builtin.target.os.tag != .emscripten) return;
    emscripten_run_script(if (typing) "window.Module.pmTyping=true" else "window.Module.pmTyping=false");
}

fn webStartPressed() bool {
    if (builtin.target.os.tag != .emscripten) return false;
    return emscripten_run_script_int("(window.Module&&window.Module.pmStarted)?1:0") != 0;
}

pub const GameState = enum {
    opening,
    origin_story,
    level_select,
    playing,
    paused,
    game_over,
    victory,
    enter_initials,
    high_scores,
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

    /// Raise the view by up to `distance` after follow(), keeping the top of the level at the
    /// top of the screen and PM's feet on it.
    pub fn lookUp(self: *Camera, distance: f32, feet_y: f32) void {
        const half_h = config.VIEW_HEIGHT / 2.0;
        const y = self.rl_camera.target.y;
        const highest = @max(half_h, feet_y + config.LOOK_UP_FLOOR_MARGIN - half_h);
        self.rl_camera.target.y = config.snapToPixel(@min(y, @max(y - distance, highest)));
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
    high_scores: bool = false, // the table of scores goes here instead of text
};

const CREDIT_SCORE_ROW: i32 = 34;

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
    .{ .text = "", .size = 24, .color = credit_body },

    // The artist asks for this exact wording, or the link; keep both.
    .{ .text = "music by BossLevelVGM", .size = 24, .color = credit_body },
    .{ .text = "https://BossLevelVGM.com", .size = 18, .color = credit_dim },
    .{ .text = "Mink Pohawk", .size = 20, .color = credit_track },
    .{ .text = "", .size = 24, .color = credit_body },

    .{ .text = "Trevor Lentz", .size = 24, .color = credit_body },
    .{ .text = "Just Move", .size = 20, .color = credit_track },
    .{ .text = "", .size = 50, .color = credit_body },

    .{ .text = "HIGH SCORES", .size = 36, .color = credit_title },
    .{ .text = "", .size = highscores.MAX_SCORES * CREDIT_SCORE_ROW, .color = credit_body, .high_scores = true },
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
    hot_spots: HotSpotManager = .{},
    /// An overheating level: PM's battery drains until he has Cooldown.
    hot: bool = false,
    moving_platforms: MovingPlatformManager,
    hacks: HackManager,
    camera: Camera,
    look_up: f32 = 0, // how far the camera has risen because PM is looking up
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
    /// Cups of coffee still to be drunk in this level.
    coffees: [tilemap_builder.MAX_COFFEES]tilemap_builder.CoffeeSpawn,
    coffee_count: usize,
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
    /// The level selector's highlighted level, and whether Back returns to a paused game.
    selected_level: u8 = 0,
    back_selected: bool = false, // Back is highlighted instead, one step below the last level
    selecting_from_pause: bool = false,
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
    /// The pause menu's highlighted button, if any: they come after the end of the list.
    pause_selected: ?PauseButton = null,
    /// RESTART or EXIT, whichever is highlighted, was pressed once; again gives up the run.
    pause_confirming: bool = false,
    high_scores: highscores.HighScores = .{},
    keypad: highscores.Keypad = .{}, // for the initials of high_scores.latest
    after_run: AfterRun = .level_select, // where the initials screen leads

    const AfterRun = enum { level_select, credits, opening };

    const Self = @This();
    const MAX_LEVELS: u8 = 6; // Total number of levels (Level 1 = index 0, ..., Level 6 = index 5)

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
            .coffees = undefined,
            .coffee_count = 0,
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
            .high_scores = highscores.HighScores.load(),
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

    /// The level's data file. An unknown level has none, so it loads the fallback.
    fn levelDataPath(level: u8) []const u8 {
        return switch (level) {
            0 => "assets/data/level1.json",
            1 => "assets/data/level2.json",
            2 => "assets/data/level3.json",
            3 => "assets/data/level4.json",
            4 => "assets/data/level5.json",
            5 => "assets/data/level6.json",
            else => "",
        };
    }

    /// Looping background track for a given level index.
    fn levelMusicPath(level: u8) [:0]const u8 {
        return switch (level) {
            0 => "assets/music/lost_in_hyperspace.mp3",
            1 => "assets/music/danger_streets.mp3",
            2 => "assets/music/lone_fighter.mp3",
            3 => "assets/music/transmission.mp3",
            4 => "assets/music/mink_pohawk.mp3",
            5 => "assets/music/just_move.mp3",
            else => "assets/music/lost_in_hyperspace.mp3",
        };
    }

    /// Track that plays inside the Server Room.
    const server_room_music = "assets/music/bit_space.mp3";

    pub fn loadLevel(self: *Self, level: u8) void {
        self.current_level = level;

        // Reset tilemap (keep current dimensions; loadLevel can resize if needed)
        self.tilemap = Tilemap.initDefault();

        // Reset bugs
        self.bugs.reset();

        // Reset sparks, hot spots and heat
        self.sparks.reset();
        self.hot_spots.reset();
        self.hot = false;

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
        self.coffee_count = 0;
        self.toast_timer = 0;

        // Player spawn defaults (overridden by JSON data when available)
        var spawn_x: i32 = config.SPAWN_TILE_X;
        var spawn_y: i32 = config.SPAWN_TILE_Y;

        // Load level data, or a hardcoded level if the file is missing or broken.
        if (tilemap_builder.loadLevelFromJson(&self.tilemap, levelDataPath(level))) |level_data| {
            self.applyLevelData(level_data, &spawn_x, &spawn_y);
        } else |_| {
            tilemap_builder.createLevel1(&self.tilemap);
            self.spawnBugsLevel1();
            self.spawnSparksLevel1();
            self.terminal_pos = .{ .x = 6, .y = 28 };
        }

        // After loading, which starts the tilemap over with the default theme.
        self.tilemap.setBackgroundTheme(switch (level) {
            0 => .motherboard,
            1 => .cooling_bay,
            2 => .core_chamber,
            3 => .silicon_ascent,
            4 => .rollback,
            5 => .thermal,
            else => .motherboard,
        });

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
        self.player.facing_right = spawn_x * 2 < self.tilemap.level_width; // into the level
        self.state = .playing;

        // Things with a trick to them get a word of warning.
        if (level == 4) self.showToast("Heisenbugs vanish when you look at them. Turn your back!", .{});
        if (self.overheating()) self.showToast("It's running hot! Find COOLDOWN.EXE to save your battery", .{});

        self.look_up = 0;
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
            const actual_speed = Bug.baseSpeed(bug.kind) * bug.speed;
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
        self.coffees = level_data.coffees;
        self.coffee_count = level_data.coffee_count;
        for (level_data.pops[0..level_data.pop_count]) |pop| self.hot_spots.spawn(pop);
        self.hot = level_data.hot;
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
        if (rl.isKeyPressed(.f12) and self.state != .credits and self.state != .enter_initials) {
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
        if (self.toast_timer > 0 and self.state != .paused and self.state != .high_scores) self.toast_timer -= dt;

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
            .level_select => self.updateLevelSelect(input),
            .playing => self.updatePlaying(dt, input),
            .paused => self.updatePaused(dt, input),
            .game_over => self.updateGameOver(input),
            .victory => self.updateVictory(input),
            .enter_initials => self.updateInitials(input),
            .high_scores => self.updateHighScores(input),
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

    /// Start a fresh run at any level, owning the upgrades of the levels before it.
    fn startRun(self: *Self, level: u8) void {
        if (self.victory_music) |*m| m.stop();
        if (self.opening_music) |*m| m.stop();
        if (self.origin_music) |*m| m.stop();
        if (self.game_over_music) |*m| m.stop();
        if (self.credits_music) |*m| m.stop();
        webSmoothScaling(false); // in case the origin story was up
        self.game_complete = false;
        self.resetRun();
        for (startingUpgrades(level)) |upgrade| self.player.upgrades.add(upgrade);
        self.state = .playing; // loadLevel only starts the level's music outside the title screen
        self.loadLevel(level);
    }

    /// What PM would have found on his way to a level: one upgrade each, in order.
    fn startingUpgrades(level: u8) []const Upgrade {
        return std.enums.values(Upgrade)[0..level];
    }

    /// Open the level selector from the title, the pause menu or a game over.
    fn enterLevelSelect(self: *Self) void {
        self.selecting_from_pause = self.state == .paused;
        self.selected_level = self.current_level;
        self.back_selected = false;
        self.state = .level_select;
    }

    fn updateLevelSelect(self: *Self, input: controls.FrameInput) void {
        const menu = input.menu;
        var chosen = menu.confirm;

        const last: i32 = Self.MAX_LEVELS - 1;
        const at: i32 = if (self.back_selected) last + 1 else self.selected_level;
        const next = std.math.clamp(at + menu.step, 0, last + 1);
        self.back_selected = next > last;
        self.selected_level = @intCast(@min(next, last));

        if (menu.pointer) |p| {
            for (0..Self.MAX_LEVELS) |level| {
                if (rl.checkCollisionPointRec(p, levelRow(level))) {
                    self.selected_level = @intCast(level);
                    self.back_selected = false;
                    if (menu.pointer_pressed) chosen = true;
                }
            }
            if (rl.checkCollisionPointRec(p, back_button)) {
                self.back_selected = true;
                if (menu.pointer_pressed) chosen = true;
            }
        }

        if (menu.back or (chosen and self.back_selected)) {
            if (self.selecting_from_pause) {
                self.state = .paused; // the level is still there, untouched
            } else {
                self.state = .opening;
                self.opening_timer = 0;
            }
        } else if (chosen) {
            self.startRun(self.selected_level);
        }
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
            self.enterLevelSelect();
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
            self.selectPauseButton(null);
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
        if (self.player.finishSlam()) self.shockBugs();
        self.player.updatePose(dt);

        self.updateDiskPickup();
        self.updateCoffee();

        // Update enemies
        // Chargers and heisenbugs react to where the player is and which way he faces.
        self.bugs.update(dt, &self.tilemap, Watcher.of(&self.player));

        // Update sparks
        self.sparks.update(dt);

        // Update camera to follow player
        self.camera.follow(
            self.player.x,
            self.player.y - config.PLAYER_HEIGHT / 2.0, // Centre on player's middle
            self.tilemap.getLevelPixelWidth(),
            self.tilemap.getLevelPixelHeight(),
        );

        const look_target: f32 = if (self.player.looking_up) config.LOOK_UP_DISTANCE else 0;
        const look_step = config.LOOK_UP_SPEED * dt;
        self.look_up += std.math.clamp(look_target - self.look_up, -look_step, look_step);
        self.camera.lookUp(self.look_up, self.player.y);

        // Before the collisions, so a bug launched this frame can't hurt PM.
        self.updateHack(dt, input.hack_pressed);

        // Check player-enemy collisions. A power stomp (smashing a bug at high
        // fall speed) kicks off a screen shake for extra impact.
        const slamming = self.player.slamming;
        if (self.bugs.checkPlayerCollision(&self.player, dt)) {
            self.shake_timer = config.SCREEN_SHAKE_DURATION;
            if (slamming) { // slammed right onto a bug: its neighbors feel it too
                self.player.startShockwave();
                self.shockBugs();
            }
        }

        // Check player-spark collisions
        self.sparks.checkPlayerCollision(&self.player);
        self.updateHotSpots(dt);
        self.updateHeat(dt);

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

    /// Hit every bug near where PM's slam just landed.
    fn shockBugs(self: *Self) void {
        self.player.addScore(self.bugs.shockwave(self.player.x, self.player.y));
        self.shake_timer = config.SCREEN_SHAKE_DURATION;
        audio.playPowStomp(config.SFX_VOLUME);
    }

    fn updateHotSpots(self: *Self, dt: f32) void {
        const view = self.camera.getWorldOffset();
        const in_view = rl.Rectangle{ .x = view.x, .y = view.y, .width = config.VIEW_WIDTH, .height = config.VIEW_HEIGHT };
        if (self.hot_spots.update(dt, self.all_bugs_defeated, in_view)) audio.playPop(config.SFX_VOLUME * 0.35);
        self.hot_spots.checkPlayerCollision(&self.player);
    }

    /// Whether the heat is draining PM's battery.
    fn overheating(self: *const Self) bool {
        return self.hot and !self.player.upgrades.has(.cooldown);
    }

    fn updateHeat(self: *Self, dt: f32) void {
        if (self.player.state == .dead) return;
        if (!self.player.updateHeat(dt, self.hot)) return;
        audio.playOverheat(config.SFX_VOLUME);
        if (self.carriedUpgrade() == .cooldown) {
            self.showToast("Overheating! Install COOLDOWN.EXE in the Server Room", .{});
        } else {
            self.showToast("Overheating! Battery -1", .{});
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

    /// Drink any coffee PM touches, for one hit point. At full health it stays for later.
    fn updateCoffee(self: *Self) void {
        const tile_size: f32 = @floatFromInt(config.TILE_SIZE);
        var i: usize = 0;
        while (i < self.coffee_count) {
            const cup = self.coffees[i];
            const touching = rl.checkCollisionRecs(self.player.getRect(), .{
                .x = @floatFromInt(cup.tile_x * config.TILE_SIZE),
                .y = @floatFromInt(cup.tile_y * config.TILE_SIZE),
                .width = tile_size,
                .height = tile_size,
            });
            if (touching and self.player.health < self.player.maxHealth()) {
                self.player.addHealth();
                audio.playCoffee(config.SFX_VOLUME);
                self.showToast("Coffee! Battery +1", .{});
                self.coffee_count -= 1;
                self.coffees[i] = self.coffees[self.coffee_count];
                continue;
            }
            if (touching and self.toast_timer <= 0) self.showToast("Battery full. Save the coffee for later", .{});
            i += 1;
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

        if (input.menu.pointer) |p| {
            self.selectPauseButton(for (std.enums.values(PauseButton)) |button| {
                if (rl.checkCollisionPointRec(p, pauseButtonRect(button))) break button;
            } else null);
        }
        if (self.pause_selected) |button| {
            const last: i32 = @intCast(std.enums.values(PauseButton).len - 1);
            self.selectPauseButton(@enumFromInt(std.math.clamp(@intFromEnum(button) + input.menu.step_x, 0, last)));
        }

        var pressed: ?PauseButton = null;
        if (input.menu.confirm or input.menu.pointer_pressed) pressed = self.pause_selected;
        // Submit opens the level selector from anywhere in the list. On a controller it is also
        // the restart button, so it goes first.
        if (input.menu.submit) {
            pressed = self.pause_selected orelse .level_select;
        } else if (input.restart_pressed) {
            self.selectPauseButton(.restart);
            pressed = .restart;
        }
        if (pressed) |button| {
            switch (button) {
                .level_select => self.enterLevelSelect(),
                .high_scores => self.state = .high_scores,
                .restart, .exit => if (!self.pause_confirming) {
                    self.pause_confirming = true;
                } else if (button == .restart) self.startRun(self.current_level) else self.endRun(.opening),
            }
            return;
        }

        // Scroll the controls list (keys, wheel, stick, or a finger drag).
        self.scrollPauseMenu(controls.menuScrollDelta(dt));
    }

    /// Highlight a button, or none. Moving off a button takes back its first press.
    fn selectPauseButton(self: *Self, button: ?PauseButton) void {
        if (button == null or button != self.pause_selected) self.pause_confirming = false;
        self.pause_selected = button;
    }

    /// The table, opened from the pause menu. Anything that confirms or goes back closes it.
    fn updateHighScores(self: *Self, input: controls.FrameInput) void {
        const menu = input.menu;
        if (menu.back or menu.confirm or menu.pointer_pressed or input.pause_pressed) self.state = .paused;
    }

    /// Scrolling down to the end of the list goes on to the buttons, LEVEL SELECT first;
    /// scrolling up leaves them again.
    fn scrollPauseMenu(self: *Self, delta: f32) void {
        if (delta == 0) return;
        const last = pauseMaxScroll();
        self.pause_scroll = std.math.clamp(self.pause_scroll + delta, 0, last);
        const at_end = delta > 0 and self.pause_scroll >= last;
        self.selectPauseButton(if (at_end) self.pause_selected orelse .level_select else null);
    }

    /// Forget everything earned this run. loadLevel carries these across level
    /// changes, so a new run has to clear them explicitly.
    fn resetRun(self: *Self) void {
        self.player.lives = config.INITIAL_LIVES;
        self.player.score = 0;
        self.player.upgrades = .{};
        self.high_scores.latest = null;
    }

    /// The run is over. Go on to `next`, asking for initials first if its score makes the list.
    fn endRun(self: *Self, next: AfterRun) void {
        self.after_run = next;
        if (self.high_scores.add(self.player.score) == null) return self.leaveRun();
        self.keypad = .{};
        self.state = .enter_initials;
        webTyping(true);
    }

    fn leaveRun(self: *Self) void {
        switch (self.after_run) {
            .level_select => self.leaveGameOver(),
            .credits => self.rollCredits(),
            .opening => {
                if (self.music) |*music| music.stop();
                self.current_level = 0;
                self.resetRun();
                self.enterOpening();
            },
        }
    }

    fn updateInitials(self: *Self, input: controls.FrameInput) void {
        const done = self.keypad.update(input.initials, input.menu.pointer, input.menu.pointer_pressed);
        self.high_scores.entries[self.high_scores.latest.?].initials = self.keypad.initials;
        if (!done) return;

        self.high_scores.save();
        webTyping(false);
        self.leaveRun();
    }

    fn updateGameOver(self: *Self, input: controls.FrameInput) void {
        if (input.restart_pressed or touch.anyTapPressed()) {
            self.endRun(.level_select);
        }
    }

    fn leaveGameOver(self: *Self) void {
        // Stop game over music before restarting
        if (self.game_over_music) |*game_over_music| {
            game_over_music.stop();
        }
        // Offer the level PM fell on, or any other, as a fresh run.
        self.enterLevelSelect();
        if (self.opening_music) |*m| m.play();
    }

    fn rollCredits(self: *Self) void {
        if (self.victory_music) |*victory_music| {
            victory_music.stop();
        }
        if (self.credits_music) |*credits_music| {
            credits_music.play();
        }
        self.credits_scroll = 0;
        self.state = .credits;
    }

    fn updateVictory(self: *Self, input: controls.FrameInput) void {
        if (self.game_complete) {
            // Final victory — once the victory fanfare has played, any button
            // rolls the end credits, by way of the high scores if this run made the list.
            if (controls.isAnyInputPressed() or touch.anyTapPressed()) {
                self.endRun(.credits);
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

        if (self.state == .enter_initials) {
            self.renderInitials();
            touch.render(self.state);
            return;
        }

        if (self.state == .high_scores) {
            self.renderHighScores();
            touch.render(self.state);
            return;
        }

        if (self.state == .level_select) {
            self.renderLevelSelect();
            touch.render(self.state);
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
            self.renderCoffee();

            // Render moving platforms (after tilemap, before bugs/player)
            self.moving_platforms.render(self.tile_texture);

            // Render sparks (behind bugs and player)
            self.sparks.render(self.tile_texture);
            self.hot_spots.render();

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
            if (self.hot and self.player.upgrades.has(.cooldown)) self.renderFrost();
        }
        self.camera.rl_camera.end();
        // Restore the un-jittered offset for the next frame's follow/clamp logic.
        self.camera.rl_camera.offset = base_offset;

        // === Screen-space rendering (HUD & overlays — not affected by camera) ===
        if (self.overheating()) self.renderHeatGlow();

        // The pause screen is a full-screen menu and reuses the same corners as
        // the HUD, so the HUD steps aside for it rather than showing through the
        // dim behind the controls list.
        if (self.state != .paused) {
            self.player.renderHUD(self.has_gamepad, self.gamepad_name);
            if (self.hot) self.renderHeatGauge();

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

    /// The heat closing in from the edges of the screen, stronger as the gauge fills.
    fn renderHeatGlow(self: *const Self) void {
        const heat = self.player.heat;
        const pulse = 0.5 + 0.5 * @sin(self.tilemap.background_time * (3.0 + 5.0 * heat));
        const edge = rl.Color{ .r = 255, .g = 70, .b = 20, .a = @intFromFloat(25.0 + 70.0 * heat + 30.0 * heat * pulse) };
        const clear = rl.Color{ .r = 255, .g = 70, .b = 20, .a = 0 };
        const w = config.GAME_WIDTH;
        const h = config.GAME_HEIGHT;
        const size = 110;
        rl.drawRectangleGradientV(0, 0, w, size, edge, clear);
        rl.drawRectangleGradientV(0, h - size, w, size, clear, edge);
        rl.drawRectangleGradientH(0, 0, size, h, edge, clear);
        rl.drawRectangleGradientH(w - size, 0, size, h, clear, edge);
    }

    /// Beside the battery, which it drains each time it fills up.
    fn renderHeatGauge(self: *const Self) void {
        const x: i32 = 130;
        const y: i32 = 58;
        if (!self.overheating()) {
            rl.drawText("COOLED", x, y + 2, 16, config.upgradeColor(.cooldown));
            return;
        }
        const heat = self.player.heat;
        const urgent = heat > 0.75 and @mod(self.tilemap.background_time, 0.3) < 0.15;
        const color = rl.Color{ .r = 255, .g = @intFromFloat(190.0 - 140.0 * heat), .b = 50, .a = 255 };
        rl.drawText("HEAT", x, y + 2, 16, if (urgent) rl.Color.white else color);
        const bar_x = x + 48;
        const bar_w: i32 = 100;
        rl.drawRectangle(bar_x, y, bar_w + 4, 20, .{ .r = 215, .g = 225, .b = 235, .a = 255 });
        rl.drawRectangle(bar_x + 2, y + 2, bar_w, 16, .{ .r = 14, .g = 18, .b = 26, .a = 255 });
        rl.drawRectangle(bar_x + 2, y + 2, @intFromFloat(heat * @as(f32, bar_w)), 16, if (urgent) rl.Color.white else color);
    }

    /// Flecks of frost falling off PM while Cooldown protects him.
    fn renderFrost(self: *const Self) void {
        const color = config.upgradeColor(.cooldown);
        const top = self.player.bodyHeight() + 10.0; // he is drawn taller than his box
        for (0..6) |i| {
            const n: f32 = @floatFromInt(i);
            const fall = @mod(self.tilemap.background_time * 0.7 + n * 0.37, 1.0);
            const side = @sin(n * 2.4 + self.tilemap.background_time) * 17.0;
            rl.drawRectangleRec(.{
                .x = self.player.x + side - 1,
                .y = self.player.y - top + top * fall,
                .width = 2,
                .height = 2,
            }, .{ .r = color.r, .g = color.g, .b = color.b, .a = @intFromFloat(230.0 * (1.0 - fall)) });
        }
    }

    // --- Level selector (all in the 800x600 framebuffer) --------------------
    const LevelCard = struct { name: [:0]const u8, blurb: [:0]const u8, dark: rl.Color, light: rl.Color };

    /// Names as in each level's data file; colors from its background.
    const level_cards = [Self.MAX_LEVELS]LevelCard{
        .{ .name = "Circuit Board Alpha", .blurb = "The motherboard, where it all begins", .dark = .{ .r = 18, .g = 52, .b = 50, .a = 255 }, .light = .{ .r = 92, .g = 224, .b = 176, .a = 255 } },
        .{ .name = "Danger Streets", .blurb = "High platforms in the cooling bay", .dark = .{ .r = 20, .g = 42, .b = 72, .a = 255 }, .light = .{ .r = 96, .g = 190, .b = 255, .a = 255 } },
        .{ .name = "Lone Fighter", .blurb = "Jumping bugs in the core chamber", .dark = .{ .r = 70, .g = 24, .b = 34, .a = 255 }, .light = .{ .r = 255, .g = 122, .b = 96, .a = 255 } },
        .{ .name = "Silicon Ascent", .blurb = "A long climb up the heatsink tower", .dark = .{ .r = 40, .g = 38, .b = 82, .a = 255 }, .light = .{ .r = 172, .g = 160, .b = 255, .a = 255 } },
        .{ .name = "The Rollback", .blurb = "Right to left, back to the first commit", .dark = .{ .r = 66, .g = 44, .b = 20, .a = 255 }, .light = .{ .r = 255, .g = 194, .b = 92, .a = 255 } },
        .{ .name = "Thermal Runaway", .blurb = "Running hot. Cool down or lose your battery", .dark = .{ .r = 92, .g = 26, .b = 16, .a = 255 }, .light = .{ .r = 255, .g = 128, .b = 72, .a = 255 } },
    };

    const back_button = rl.Rectangle{ .x = 84, .y = 548, .width = 120, .height = 38 };

    /// The pause menu's buttons, from left to right.
    const PauseButton = enum(i32) { level_select, high_scores, restart, exit };

    /// Between the controls list and the touch RESUME button (touch.resume_rect).
    fn pauseButtonRect(button: PauseButton) rl.Rectangle {
        const x: f32, const width: f32 = switch (button) {
            .level_select => .{ 84, 178 },
            .high_scores => .{ 274, 158 },
            .restart => .{ 444, 140 },
            .exit => .{ 596, 120 },
        };
        return .{ .x = x, .y = PAUSE_VIEW_BOTTOM + 10, .width = width, .height = 38 };
    }

    fn levelRow(level: usize) rl.Rectangle {
        return .{ .x = 84, .y = 88 + 69 * @as(f32, @floatFromInt(level)), .width = config.GAME_WIDTH - 168, .height = 62 };
    }

    /// A highlighted button is filled in, with dark text.
    fn drawMenuButton(rect: rl.Rectangle, label: [:0]const u8, highlighted: bool) void {
        const dark = rl.Color{ .r = 16, .g = 34, .b = 32, .a = 255 };
        rl.drawRectangleRec(rect, if (highlighted) config.HUD_COLOR else dark);
        rl.drawRectangleLinesEx(rect, 2, config.HUD_COLOR);
        const width: f32 = @floatFromInt(rl.measureText(label, 20));
        rl.drawText(label, @intFromFloat(rect.x + (rect.width - width) / 2), @intFromFloat(rect.y + 9), 20, if (highlighted) dark else config.HUD_COLOR);
    }

    fn renderLevelSelect(self: *const Self) void {
        rl.clearBackground(.{ .r = 9, .g = 14, .b = 18, .a = 255 });
        const dim = rl.Color{ .r = 130, .g = 160, .b = 150, .a = 255 };

        const title = "SELECT A LEVEL";
        rl.drawText(title, @divTrunc(config.GAME_WIDTH - rl.measureText(title, 40), 2), 28, 40, config.HUD_COLOR);

        for (level_cards, 0..) |card, level| {
            const row = levelRow(level);
            const x: i32 = @intFromFloat(row.x);
            const y: i32 = @intFromFloat(row.y);
            const selected = level == self.selected_level and !self.back_selected;

            rl.drawRectangleRec(row, if (selected) card.dark else .{ .r = 18, .g = 25, .b = 31, .a = 255 });
            rl.drawRectangle(x, y, 72, 62, card.dark);
            var number: [4]u8 = undefined;
            const digit = std.fmt.bufPrintZ(&number, "{d}", .{level + 1}) catch "?";
            rl.drawText(digit, x + 36 - @divTrunc(rl.measureText(digit, 40), 2), y + 12, 40, card.light);
            rl.drawText(card.name, x + 92, y + 9, 24, if (selected) rl.Color.white else card.light);
            rl.drawText(card.blurb, x + 92, y + 38, 16, if (selected) card.light else dim);

            if (selected) {
                rl.drawRectangleLinesEx(row, 3, card.light);
                const tip: f32 = row.x + row.width - 24;
                const middle: f32 = row.y + row.height / 2;
                rl.drawTriangle(.{ .x = tip - 16, .y = middle - 12 }, .{ .x = tip - 16, .y = middle + 12 }, .{ .x = tip, .y = middle }, card.light);
            }
        }

        drawMenuButton(back_button, "BACK", self.back_selected);
        if (self.selecting_from_pause) {
            const warning = "Picking a level starts a new run";
            rl.drawText(warning, config.GAME_WIDTH - 84 - rl.measureText(warning, 16), 559, 16, .{ .r = 255, .g = 205, .b = 60, .a = 255 });
        }
        if (self.back_selected) return;

        // What the highlighted level starts with.
        var buf: [160]u8 = undefined;
        var line = std.io.fixedBufferStream(buf[0 .. buf.len - 1]);
        const upgrades = startingUpgrades(self.selected_level);
        line.writer().writeAll(if (upgrades.len == 0) "Starts with no upgrades" else "Starts with ") catch {};
        for (upgrades, 0..) |upgrade, i| {
            line.writer().print("{s}{s}", .{ if (i > 0) ", " else "", upgrade.fileName() }) catch {};
        }
        buf[line.pos] = 0;
        const text = buf[0..line.pos :0];
        var size: i32 = 16;
        while (size > 10 and rl.measureText(text, size) > config.GAME_WIDTH - 168) size -= 1;
        rl.drawText(text, 84, 514, size, dim);
    }

    // --- Pause screen layout (all in the 800x600 framebuffer) ---------------
    // The pause screen is the game's controls menu: nothing advertises the
    // bindings during play, and the web page around the canvas carries no
    // legend, so everything the player needs to look up lives in the scrolling
    // list below. The rows themselves come from controls.reference_entries.
    const PAUSE_VIEW_TOP: i32 = 138;
    /// Bottom of the scroll viewport. Below it come the menu's buttons, then the
    /// touch RESUME button (touch.resume_rect).
    const PAUSE_VIEW_BOTTOM: i32 = 480;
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

        for (std.enums.values(PauseButton)) |button| {
            const selected = self.pause_selected == button;
            const label: [:0]const u8 = if (selected and self.pause_confirming) "SURE?" else switch (button) {
                .level_select => "LEVEL SELECT",
                .high_scores => "HIGH SCORES",
                .restart => "RESTART",
                .exit => "EXIT",
            };
            drawMenuButton(pauseButtonRect(button), label, selected);
        }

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

            const credits_text = "Press any button to continue";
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

    fn renderInitials(self: *const Self) void {
        rl.clearBackground(.{ .r = 9, .g = 14, .b = 18, .a = 255 });
        const title = "NEW HIGH SCORE!";
        rl.drawText(title, @divTrunc(config.GAME_WIDTH - rl.measureText(title, 40), 2), 20, 40, config.HUD_COLOR);

        self.high_scores.render(76, 27, 24, self.keypad.len);

        const hint = if (touch.isActive()) "Tap your initials" else if (self.has_gamepad) "Type or pick your initials" else "Type your initials, then press Enter";
        rl.drawText(hint, @divTrunc(config.GAME_WIDTH - rl.measureText(hint, 20), 2), 354, 20, rl.Color.white);
        self.keypad.render();
    }

    fn renderHighScores(self: *const Self) void {
        rl.clearBackground(.{ .r = 9, .g = 14, .b = 18, .a = 255 });
        const title = "HIGH SCORES";
        rl.drawText(title, @divTrunc(config.GAME_WIDTH - rl.measureText(title, 40), 2), 40, 40, config.HUD_COLOR);
        self.high_scores.render(120, 40, 30, null);
        drawMenuButton(back_button, "BACK", true);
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

            if (line.high_scores and cursor_y > -line_h and cursor_y < @as(f32, @floatFromInt(config.SCREEN_HEIGHT))) {
                self.high_scores.render(@intFromFloat(cursor_y), CREDIT_SCORE_ROW, 26, null);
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

    /// Steaming mugs, standing on their platforms.
    fn renderCoffee(self: *const Self) void {
        const Part = struct { x: f32, y: f32, w: f32, h: f32, color: rl.Color };
        const ink = rl.Color{ .r = 15, .g = 18, .b = 24, .a = 255 };
        const mug = rl.Color{ .r = 240, .g = 236, .b = 225, .a = 255 };
        const shade = rl.Color{ .r = 188, .g = 180, .b = 168, .a = 255 };
        const coffee = rl.Color{ .r = 112, .g = 66, .b = 34, .a = 255 };
        const heart = rl.Color{ .r = 70, .g = 225, .b = 110, .a = 255 }; // the full battery's green
        // Offsets from the top left of the tile. The mug is 11 wide, with its handle on the right.
        const parts = [_]Part{
            .{ .x = 1, .y = 4, .w = 11, .h = 12, .color = ink },
            .{ .x = 11, .y = 6, .w = 5, .h = 7, .color = ink },
            .{ .x = 12, .y = 7, .w = 3, .h = 5, .color = shade },
            .{ .x = 12, .y = 8, .w = 1, .h = 3, .color = ink },
            .{ .x = 2, .y = 5, .w = 9, .h = 10, .color = mug },
            .{ .x = 9, .y = 7, .w = 2, .h = 8, .color = shade },
            .{ .x = 3, .y = 5, .w = 7, .h = 2, .color = coffee },
            .{ .x = 5, .y = 9, .w = 2, .h = 4, .color = heart }, // a plus sign
            .{ .x = 4, .y = 10, .w = 4, .h = 2, .color = heart },
        };
        const time = self.tilemap.background_time;
        for (self.coffees[0..self.coffee_count]) |cup| {
            const x: f32 = @floatFromInt(cup.tile_x * config.TILE_SIZE);
            const y: f32 = @floatFromInt(cup.tile_y * config.TILE_SIZE);
            const pulse = 0.5 + 0.5 * @sin(time * 4.0);
            for ([_]f32{ 19, 14 }) |radius| {
                rl.drawCircleV(.{ .x = x + 7, .y = y + 9 }, radius + 2.0 * pulse, .{ .r = 255, .g = 214, .b = 150, .a = @intFromFloat(16.0 + 16.0 * pulse) });
            }
            for (parts) |part| rl.drawRectangleRec(.{ .x = x + part.x, .y = y + part.y, .width = part.w, .height = part.h }, part.color);
            // Two wisps of steam, swaying as they rise and fade.
            for ([_]f32{ 4, 8 }, 0..) |wisp, w| {
                for (0..4) |i| {
                    const up = @mod(time * 8.0 + @as(f32, @floatFromInt(i)) * 3.0 + @as(f32, @floatFromInt(w)) * 1.5, 12.0);
                    const sway = @sin(up * 0.7 + time * 2.0) * 1.5;
                    rl.drawRectangleRec(.{ .x = x + wisp + sway, .y = y + 2 - up, .width = 2, .height = 2 }, .{ .r = 255, .g = 255, .b = 255, .a = @intFromFloat(150.0 * (1.0 - up / 12.0)) });
                }
            }
        }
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
        .coffees = undefined,
        .coffee_count = 0,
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
        .slam_pressed = false,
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
    game.selected_level = 0;
    game.updateLevelSelect(testMenu(.{ .confirm = true }));
    try std.testing.expectEqual(GameState.playing, game.state);
    try std.testing.expect(!game.player.upgrades.has(.high_jump));
    try std.testing.expectEqual(config.BASE_HEALTH, game.player.maxHealth());
    try std.testing.expectEqual(config.BASE_HEALTH, game.player.health);
}

/// PM's last hit point with no lives to spare, with a bug walking into him.
fn testAboutToDie(game: *Game) void {
    game.player.lives = 0;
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
    try std.testing.expectEqual(GameState.enter_initials, game.state);
    try testEnterInitials(&game);
    try std.testing.expectEqual(GameState.level_select, game.state);
    try std.testing.expectEqual(@as(u8, 2), game.selected_level); // where he fell
    game.selected_level = 0;
    game.updateLevelSelect(testMenu(.{ .confirm = true }));
    try std.testing.expectEqual(GameState.playing, game.state);
    try expectFreshRun(&game);
}

/// Type initials on the high score screen and confirm them.
fn testEnterInitials(game: *Game) !void {
    var input = testInput(false);
    const row = game.high_scores.latest.?;
    input.initials.typed = "ZIG".*;
    game.updateInitials(input);
    try std.testing.expectEqual(GameState.enter_initials, game.state);
    input.initials = .{ .pick = true };
    game.updateInitials(input);
    try std.testing.expectEqualStrings("ZIG", &game.high_scores.entries[row].initials);
}

test "a run that makes the list asks for initials; one that doesn't goes straight on" {
    var restart = testInput(false);
    restart.restart_pressed = true;

    // Nothing scored, nothing to enter.
    var game = testGame();
    game.state = .game_over;
    game.updateGameOver(restart);
    try std.testing.expectEqual(GameState.level_select, game.state);
    try std.testing.expectEqual(0, game.high_scores.count);

    // After the last level it leads to the credits, with the new row still highlighted there.
    game = testGame();
    game.state = .victory;
    game.game_complete = true;
    game.player.score = 5000;
    game.endRun(.credits);
    try std.testing.expectEqual(GameState.enter_initials, game.state);
    try testEnterInitials(&game);
    try std.testing.expectEqual(GameState.credits, game.state);
    try std.testing.expectEqual(0, game.high_scores.latest.?);

    // The table outlives the run, but the highlight doesn't.
    game.startRun(0);
    try std.testing.expectEqual(1, game.high_scores.count);
    try std.testing.expectEqual(null, game.high_scores.latest);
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
    var game = testGameAtTerminal(Game.MAX_LEVELS - 1);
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

    game.startRun(0);
    try std.testing.expectEqual(GameState.playing, game.state);
}

fn testMenu(menu: controls.MenuInput) controls.FrameInput {
    var input = testInput(false);
    input.menu = menu;
    return input;
}

test "the level selector starts any level, by keys or by pointer" {
    for (0..Game.MAX_LEVELS) |level| {
        var game = testGame();
        game.state = .opening;
        game.enterLevelSelect();
        for (0..level) |_| game.updateLevelSelect(testMenu(.{ .step = 1 }));
        try std.testing.expectEqual(GameState.level_select, game.state);
        game.updateLevelSelect(testMenu(.{ .confirm = true }));
        try std.testing.expectEqual(GameState.playing, game.state);
        try std.testing.expectEqual(level, game.current_level);

        const row = Game.levelRow(level);
        const middle = rl.Vector2{ .x = row.x + row.width / 2, .y = row.y + row.height / 2 };
        game = testGame();
        game.state = .opening;
        game.enterLevelSelect();
        game.updateLevelSelect(testMenu(.{ .pointer = middle })); // hovering only highlights
        try std.testing.expectEqual(GameState.level_select, game.state);
        try std.testing.expectEqual(level, game.selected_level);
        game.updateLevelSelect(testMenu(.{ .pointer = middle, .pointer_pressed = true }));
        try std.testing.expectEqual(GameState.playing, game.state);
        try std.testing.expectEqual(level, game.current_level);
    }
}

test "the level selector stops at both ends, and Back goes where it came from" {
    var game = testGame();
    game.state = .opening;
    game.enterLevelSelect();
    game.updateLevelSelect(testMenu(.{ .step = -1 }));
    try std.testing.expectEqual(@as(u8, 0), game.selected_level);
    for (0..Game.MAX_LEVELS + 2) |_| game.updateLevelSelect(testMenu(.{ .step = 1 }));
    try std.testing.expectEqual(Game.MAX_LEVELS - 1, game.selected_level);

    // Back is one step past the last level, and choosing it leaves. So does the back button.
    try std.testing.expect(game.back_selected);
    game.updateLevelSelect(testMenu(.{ .step = -1 }));
    try std.testing.expect(!game.back_selected);
    try std.testing.expectEqual(Game.MAX_LEVELS - 1, game.selected_level);
    game.updateLevelSelect(testMenu(.{ .step = 1 }));
    game.updateLevelSelect(testMenu(.{ .confirm = true }));
    try std.testing.expectEqual(GameState.opening, game.state);
    game.enterLevelSelect();
    try std.testing.expect(!game.back_selected);
    game.updateLevelSelect(testMenu(.{ .back = true }));
    try std.testing.expectEqual(GameState.opening, game.state);

    // From a paused game, nothing about that game changes.
    game.startRun(2);
    game.player.score = 700;
    game.state = .paused;
    game.updatePaused(0, testMenu(.{ .submit = true }));
    try std.testing.expectEqual(GameState.level_select, game.state);
    try std.testing.expectEqual(@as(u8, 2), game.selected_level);
    game.updateLevelSelect(testMenu(.{ .step = 1 }));
    const button = Game.back_button;
    game.updateLevelSelect(testMenu(.{ .pointer = .{ .x = button.x + 5, .y = button.y + 5 }, .pointer_pressed = true }));
    try std.testing.expectEqual(GameState.paused, game.state);
    try std.testing.expectEqual(@as(u8, 2), game.current_level);
    try std.testing.expectEqual(@as(i32, 700), game.player.score);
}

test "the pause menu's LEVEL SELECT button is reached by scrolling down, or by pointer" {
    var game = testGame();
    game.startRun(2);
    var pause = testInput(false);
    pause.pause_pressed = true;
    game.updatePlaying(0, pause);
    try std.testing.expectEqual(GameState.paused, game.state);

    // Confirm does nothing until the button is highlighted.
    game.scrollPauseMenu(1);
    try std.testing.expectEqual(null, game.pause_selected);
    game.updatePaused(0, testMenu(.{ .confirm = true }));
    try std.testing.expectEqual(GameState.paused, game.state);

    game.scrollPauseMenu(10000);
    try std.testing.expectEqual(.level_select, game.pause_selected.?);
    game.scrollPauseMenu(-1);
    try std.testing.expectEqual(null, game.pause_selected);
    game.scrollPauseMenu(1);
    game.updatePaused(0, testMenu(.{ .confirm = true }));
    try std.testing.expectEqual(GameState.level_select, game.state);
    game.updateLevelSelect(testMenu(.{ .back = true }));

    // Pausing again starts over at the top.
    game.updatePaused(0, pause);
    game.updatePlaying(0, pause);
    try std.testing.expectEqual(null, game.pause_selected);

    // The mouse highlights it, and a click anywhere else doesn't open it.
    const button = Game.pauseButtonRect(.level_select);
    const over = rl.Vector2{ .x = button.x + 5, .y = button.y + 5 };
    game.updatePaused(0, testMenu(.{ .pointer = over }));
    try std.testing.expectEqual(.level_select, game.pause_selected.?);
    game.updatePaused(0, testMenu(.{ .pointer = .{ .x = 100, .y = 300 }, .pointer_pressed = true }));
    try std.testing.expectEqual(GameState.paused, game.state);
    game.updatePaused(0, testMenu(.{ .pointer = over, .pointer_pressed = true }));
    try std.testing.expectEqual(GameState.level_select, game.state);
}

test "the pause menu shows the high scores and comes back to the same paused game" {
    var game = testGame();
    game.startRun(1);
    game.player.score = 300;
    game.state = .paused;
    game.scrollPauseMenu(10000);
    game.updatePaused(0, testMenu(.{ .step_x = 1 }));
    game.scrollPauseMenu(1); // Down still held keeps the highlight
    game.updatePaused(0, testMenu(.{ .submit = true, .confirm = true }));
    try std.testing.expectEqual(GameState.high_scores, game.state);
    game.updateHighScores(testInput(false));
    try std.testing.expectEqual(GameState.high_scores, game.state);
    game.updateHighScores(testMenu(.{ .back = true }));
    try std.testing.expectEqual(GameState.paused, game.state);
    try std.testing.expectEqual(300, game.player.score);
}

test "restarting from the pause menu takes two presses and starts the level as a fresh run" {
    var game = testGame();
    game.startRun(2);
    game.player.score = 300;
    game.player.lives = 1;
    game.state = .paused;
    var restart = testInput(false);
    restart.restart_pressed = true;

    game.updatePaused(0, restart);
    try std.testing.expectEqual(GameState.paused, game.state);
    game.updatePaused(0, testMenu(.{ .step_x = -1 })); // second thoughts
    game.updatePaused(0, restart);
    try std.testing.expectEqual(GameState.paused, game.state);
    game.updatePaused(0, restart);
    try std.testing.expectEqual(GameState.playing, game.state);
    try std.testing.expectEqual(2, game.current_level);
    try std.testing.expectEqual(0, game.player.score);
    try std.testing.expectEqual(config.INITIAL_LIVES, game.player.lives);

    // By pointer too.
    const button = Game.pauseButtonRect(.restart);
    const click = testMenu(.{ .pointer = .{ .x = button.x + 5, .y = button.y + 5 }, .pointer_pressed = true });
    game.player.score = 300;
    game.state = .paused;
    game.selectPauseButton(null); // as pausing does
    game.updatePaused(0, click);
    try std.testing.expectEqual(GameState.paused, game.state);
    game.updatePaused(0, click);
    try std.testing.expectEqual(GameState.playing, game.state);
    try std.testing.expectEqual(0, game.player.score);

    // X on a controller is both submit and restart: in the list it opens the level selector.
    game.state = .paused;
    game.selectPauseButton(null);
    restart.menu = .{ .submit = true, .confirm = true };
    game.updatePaused(0, restart);
    try std.testing.expectEqual(GameState.level_select, game.state);
}

test "exiting from the pause menu takes two presses, keeps a high score, and ends at the title" {
    var game = testGame();
    const press = testMenu(.{ .confirm = true });
    for ([_]i32{ 300, 0 }) |score| {
        game.startRun(2);
        game.player.score = score;
        game.state = .paused;

        // A first press of RESTART doesn't count toward EXIT.
        game.selectPauseButton(.restart);
        game.updatePaused(0, press);
        game.updatePaused(0, testMenu(.{ .step_x = 1, .confirm = true }));
        try std.testing.expectEqual(.exit, game.pause_selected.?);
        try std.testing.expectEqual(GameState.paused, game.state);
        game.updatePaused(0, press);

        if (score > 0) {
            try std.testing.expectEqual(GameState.enter_initials, game.state);
            try testEnterInitials(&game);
        }
        try std.testing.expectEqual(GameState.opening, game.state);
        try std.testing.expectEqual(0, game.player.score);
        try std.testing.expectEqual(0, game.current_level);
        try std.testing.expectEqual(1, game.high_scores.count);
        try std.testing.expectEqual(300, game.high_scores.entries[0].score);
        try std.testing.expectEqualStrings("ZIG", &game.high_scores.entries[0].initials);
    }
}

test "the level selector's names match the level files" {
    for (Game.level_cards, 0..) |card, level| {
        const json = try std.fs.cwd().readFileAlloc(std.testing.allocator, Game.levelDataPath(@intCast(level)), 256 * 1024);
        defer std.testing.allocator.free(json);
        var buf: [64]u8 = undefined;
        const name = try std.fmt.bufPrint(&buf, "\"name\": \"{s}\"", .{card.name});
        try std.testing.expect(std.mem.indexOf(u8, json, name) != null);
    }
}

test "a run started at any level is fresh, with every earlier upgrade" {
    for ([_]GameState{ .opening, .playing, .paused, .server_room, .game_over, .credits }) |state| {
        for (0..Game.MAX_LEVELS) |level| {
            var game = testGame();
            game.state = state;
            game.game_complete = true;
            game.player.lives = 0;
            game.player.score = 500;
            game.player.upgrades.add(.force_stomp);
            game.startRun(@intCast(level));
            try std.testing.expectEqual(GameState.playing, game.state);
            try std.testing.expectEqual(level, game.current_level);
            try std.testing.expect(!game.game_complete);
            try std.testing.expectEqual(config.INITIAL_LIVES, game.player.lives);
            try std.testing.expectEqual(@as(i32, 0), game.player.score);
            try std.testing.expectEqual(game.player.maxHealth(), game.player.health);
            // Those before this level's own disk, and no later ones.
            for (std.enums.values(Upgrade)) |upgrade| {
                const earlier = @intFromEnum(upgrade) < @intFromEnum(game.disk.?.upgrade);
                try std.testing.expectEqual(earlier, game.player.upgrades.has(upgrade));
            }
        }
    }
}

test "every level has its own music, and the file is there" {
    for (0..Game.MAX_LEVELS) |level| {
        const path = Game.levelMusicPath(@intCast(level));
        try std.fs.cwd().access(path, .{});
        for (0..level) |other| {
            try std.testing.expect(!std.mem.eql(u8, path, Game.levelMusicPath(@intCast(other))));
        }
    }
}

test "every level shows its own background" {
    var game = testGame();
    for ([_]@TypeOf(game.tilemap.background_theme){ .motherboard, .cooling_bay, .core_chamber, .silicon_ascent, .rollback, .thermal }, 0..) |theme, level| {
        game.loadLevel(@intCast(level));
        try std.testing.expectEqual(theme, game.tilemap.background_theme);
    }
}

test "every level's terminal stands on a platform" {
    var game = testGame();
    for ([_]u8{ 0, 1, 2, 3, 4, 5, 99 }) |level| { // 99 is the hardcoded fallback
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

/// Every tile PM can stand on in a level, found by trying walks and jumps with his real
/// physics. Moving platforms count as solid along their whole path.
const TestReach = struct {
    const dt: f32 = 1.0 / 60.0;
    const Cell = struct { x: u16, y: u16 };
    const Lift = struct { x1: f32, x2: f32, top: f32, bottom: f32, boarded: bool = false };

    tilemap: Tilemap,
    seen: [config.MAX_LEVEL_HEIGHT][config.MAX_LEVEL_WIDTH]bool,
    queue: [8192]Cell,
    count: usize,
    lifts: [tilemap_builder.MAX_MOVING_PLATFORMS]Lift,
    lift_count: usize,

    fn explore(self: *TestReach, level: *const Game, upgrades: []const Upgrade, x: i32, y: i32) void {
        self.tilemap = level.tilemap;
        self.seen = std.mem.zeroes(@TypeOf(self.seen));
        self.count = 0;
        self.lift_count = 0;
        const tile = config.TILE_SIZE;
        for (level.moving_platforms.platforms[0..level.moving_platforms.count]) |p| {
            if (p.vertical) {
                self.lifts[self.lift_count] = .{ .x1 = p.x, .x2 = p.x + p.width, .top = p.min_pos, .bottom = p.max_pos };
                self.lift_count += 1;
                continue;
            }
            var px: i32 = @intFromFloat(p.min_pos / tile);
            while (@as(f32, @floatFromInt(px * tile)) < p.max_pos + p.width) : (px += 1) {
                self.tilemap.setTile(px, @intFromFloat(p.y / tile), .solid);
            }
        }

        self.add(x * tile + tile / 2, y * tile);
        var next: usize = 0;
        while (next < self.count) : (next += 1) {
            for ([_]f32{ -1, 1 }) |direction| {
                for ([_]bool{ false, true }) |run| {
                    self.attempt(self.queue[next], upgrades, direction, run, null, 0, 0);
                    // Straight up from the tile's far edge, then over: the way around an overhang.
                    for ([_]u32{ 12, 20 }) |wait| self.attempt(self.queue[next], upgrades, direction, run, 0, 90, wait);
                    for ([_]u32{ 0, 8, 20 }) |run_up| {
                        for ([_]u32{ 12, 24, 90 }) |steer| self.attempt(self.queue[next], upgrades, direction, run, run_up, steer, 0);
                    }
                }
            }
        }
    }

    fn add(self: *TestReach, px: i32, py: i32) void {
        const x: usize = @intCast(@divFloor(px, config.TILE_SIZE));
        const y: usize = @intCast(@divFloor(py, config.TILE_SIZE));
        if (self.seen[y][x]) return;
        self.seen[y][x] = true;
        self.queue[self.count] = .{ .x = @intCast(x), .y = @intCast(y) };
        self.count += 1;
    }

    /// Coming down anywhere within a lift's travel, PM can land on it if he times it
    /// right, and then ride it to any height.
    fn boardLifts(self: *TestReach, player: *const Player) void {
        if (player.vy < 0) return; // still rising
        for (self.lifts[0..self.lift_count]) |*lift| {
            if (lift.boarded or player.x < lift.x1 or player.x >= lift.x2) continue;
            if (player.y < lift.top or player.y > lift.bottom) continue;
            lift.boarded = true;
            var y = lift.top;
            while (y <= lift.bottom) : (y += config.TILE_SIZE) {
                var x = lift.x1;
                while (x < lift.x2) : (x += config.TILE_SIZE) self.add(@intFromFloat(x), @intFromFloat(y));
            }
        }
    }

    /// Move one way from a cell, jumping on frame `jump_at` and letting go of the
    /// direction `steer` frames later, or first pressing it on frame `wait`. Everywhere PM stands along the way is reachable.
    fn attempt(self: *TestReach, from: Cell, upgrades: []const Upgrade, direction: f32, run: bool, jump_at: ?u32, steer: u32, wait: u32) void {
        var player = Player.init();
        for (upgrades) |upgrade| player.upgrades.add(upgrade);
        player.x = @floatFromInt(@as(i32, from.x) * config.TILE_SIZE + 8);
        if (wait > 0) player.x -= direction * 7;
        player.y = @floatFromInt(@as(i32, from.y) * config.TILE_SIZE);
        player.on_ground = true;
        var frame: u32 = 0;
        while (frame < 120) : (frame += 1) {
            var input = testInput(false);
            const jumped = if (jump_at) |at| frame >= at else false;
            input.move_x = if (frame < wait or (jumped and frame > jump_at.? + steer)) 0 else direction;
            input.run_down = run;
            input.jump_down = jumped;
            input.jump_pressed = jumped and frame == jump_at.?;
            // The mid-air jump comes at the top of the first one.
            if (jumped and !player.on_ground and player.vy > 0 and player.air_jump_ready and player.upgrades.has(.double_jump)) input.jump_pressed = true;
            player.handleInput(input);
            player.update(dt, &self.tilemap);
            if (player.lives < config.INITIAL_LIVES) return; // fell in a pit
            self.boardLifts(&player);
            if (player.on_ground) {
                const x: i32 = @intFromFloat(player.x);
                const y: i32 = @intFromFloat(player.y);
                // Only from cells with a floor under their middle, or a retry from there falls.
                if (self.tilemap.isSolid(@divFloor(x, config.TILE_SIZE), @divFloor(y, config.TILE_SIZE))) self.add(x, y);
                if (jumped and frame > jump_at.? + 2) return;
            }
        }
    }

    fn stands(self: *const TestReach, x: i32, y: i32) bool {
        return self.seen[@intCast(y)][@intCast(x)];
    }
};

// PM can get to everything he has to, and back again.
test "Level 5 can be finished with no upgrades, from right to left" {
    var game = testGame();
    game.loadLevel(4);
    try std.testing.expect(game.player.spawn_tile_x * 10 > game.tilemap.level_width * 9);
    try std.testing.expect(game.terminal_pos.?.x < @divTrunc(game.tilemap.level_width, 10));
    try std.testing.expect(!game.player.facing_right);
    try expectFinishable(&game);
}

test "Level 6 can be finished with no upgrades" {
    var game = testGame();
    game.loadLevel(5);
    try expectFinishable(&game);
}

/// From either end of the level, PM can get to every bug and everything he needs.
fn expectFinishable(game: *const Game) !void {
    const Place = struct { x: i32, y: i32 };
    const terminal = game.terminal_pos.?;
    const start = Place{ .x = game.player.spawn_tile_x, .y = game.player.spawn_tile_y };
    const end = Place{ .x = terminal.x + 1, .y = terminal.y + 2 };
    const reach = try std.testing.allocator.create(TestReach);
    defer std.testing.allocator.destroy(reach);
    for ([_]Place{ start, end }) |from| {
        reach.explore(game, &.{}, from.x, from.y);
        const door = game.server_door_pos.?;
        for ([_]Place{ start, end, .{ .x = door.x, .y = door.y + 2 }, .{ .x = game.disk.?.x, .y = game.disk.?.y + 1 } }) |to| {
            errdefer std.debug.print("from {d},{d}: no way to {d},{d}\n", .{ from.x, from.y, to.x, to.y });
            try std.testing.expect(reach.stands(to.x, to.y));
        }
        for (game.bugs.bugs[0..game.bugs.count]) |bug| {
            const x: i32 = @intFromFloat(bug.x / config.TILE_SIZE);
            const y: i32 = @intFromFloat(bug.y / config.TILE_SIZE);
            errdefer std.debug.print("from {d},{d}: no way to the bug at {d},{d}\n", .{ from.x, from.y, x, y });
            try std.testing.expect(reach.stands(x, y));
        }
    }
}

test "every level fits the engine's limits" {
    for (0..Game.MAX_LEVELS) |level| {
        var tilemap = Tilemap.initDefault();
        const data = try tilemap_builder.loadLevelFromJson(&tilemap, Game.levelDataPath(@intCast(level)));
        try std.testing.expect(data.bug_count < tilemap_builder.MAX_SPAWN_ENTRIES);
        try std.testing.expect(data.spark_count <= SparkManager.MAX_SPAWN_POINTS);
        try std.testing.expect(data.moving_platform_count < tilemap_builder.MAX_MOVING_PLATFORMS);
        try std.testing.expect(data.pop_count < tilemap_builder.MAX_POPS);
        for (data.pops[0..data.pop_count]) |pop| {
            errdefer std.debug.print("level {d}: hot spot at {d},{d}\n", .{ level + 1, pop.tile_x, pop.tile_y });
            try std.testing.expect(!tilemap.isSolid(pop.tile_x, pop.tile_y));
            try std.testing.expect(tilemap.isSolid(pop.tile_x, pop.tile_y + 1));
        }
    }
}

test "only Level 6 is hot, and installing its disk stops the heat" {
    const dt: f32 = 1.0 / 60.0;
    var game = testGame();
    for (0..Game.MAX_LEVELS) |level| {
        game.loadLevel(@intCast(level));
        try std.testing.expectEqual(level == 5, game.hot);
        try std.testing.expectEqual(level == 5, game.hot_spots.count > 0);
    }

    // Waiting around drains the battery, but not while paused or in the Server Room.
    // The one bug left is at the far end, so that nothing else can hurt him.
    game.bugs.bugs[0] = game.bugs.bugs[game.bugs.count - 1];
    game.bugs.count = 1;
    const seconds: usize = @intFromFloat(config.HEAT_FILL_TIME + 1);
    for (0..seconds * 60) |_| game.updatePlaying(dt, testInput(false));
    try std.testing.expectEqual(config.BASE_HEALTH - 1, game.player.health);
    const heat = game.player.heat;
    game.state = .paused;
    for (0..60) |_| game.updatePaused(dt, testInput(false));
    try std.testing.expectEqual(heat, game.player.heat);

    game.state = .playing;
    const door = game.server_door_pos.?;
    game.player.x = @floatFromInt(door.x * config.TILE_SIZE + 8);
    game.player.y = @floatFromInt((door.y + 2) * config.TILE_SIZE);
    game.disk.?.state = .carried;
    game.player.invincible_timer = 5;
    try std.testing.expect(testEnterRoom(&game));
    testUseRoom(&game, TEST_ROOM_KIOSK, 3.0);
    testUseRoom(&game, TEST_ROOM_DOOR, 0.1);
    try std.testing.expect(!game.overheating());
    game.player.invincible_timer = 1000;
    for (0..seconds * 60) |_| game.updatePlaying(dt, testInput(false));
    try std.testing.expectEqual(config.BASE_HEALTH - 1, game.player.health);
    try std.testing.expectEqual(@as(f32, 0), game.player.heat);

    // The upgrade is part of the run, and a new run is hot again.
    game.startRun(5);
    try std.testing.expect(game.overheating());
}

test "the heat can end the game" {
    var game = testGame();
    game.loadLevel(5);
    game.player.lives = 0;
    game.player.health = 1;
    game.player.heat = 0.9999;
    game.updatePlaying(1.0 / 60.0, testInput(false));
    try std.testing.expectEqual(GameState.game_over, game.state);
}

test "Level 6 has a use for the earlier movement upgrades" {
    var game = testGame();
    game.loadLevel(5);
    const reach = try std.testing.allocator.create(TestReach);
    defer std.testing.allocator.destroy(reach);

    // The pit can be crossed without its moving platforms, but only with a double jump.
    game.moving_platforms.reset();
    reach.explore(&game, &.{.high_jump}, 182, 34);
    try std.testing.expect(!reach.stands(203, 34));
    reach.explore(&game, &.{ .high_jump, .double_jump }, 182, 34);
    try std.testing.expect(reach.stands(203, 34));

    // The coffee over the far deck takes a high jump.
    reach.explore(&game, &.{}, 210, 34);
    try std.testing.expect(!reach.stands(209, 27));
    reach.explore(&game, &.{.high_jump}, 210, 34);
    try std.testing.expect(reach.stands(209, 27));
}

test "every level has coffee on ledges PM can get to with the upgrades he could own by then" {
    const reach = try std.testing.allocator.create(TestReach);
    defer std.testing.allocator.destroy(reach);
    var game = testGame();
    for (0..Game.MAX_LEVELS) |level| {
        game.loadLevel(@intCast(level));
        try std.testing.expect(game.coffee_count >= 2);
        // One upgrade per level, in order.
        reach.explore(&game, std.enums.values(Upgrade)[0 .. level + 1], game.player.spawn_tile_x, game.player.spawn_tile_y);
        for (game.coffees[0..game.coffee_count]) |cup| {
            errdefer std.debug.print("level {d}: coffee at {d},{d}\n", .{ level + 1, cup.tile_x, cup.tile_y });
            try std.testing.expect(!game.tilemap.isSolid(cup.tile_x, cup.tile_y));
            try std.testing.expect(game.tilemap.isSolid(cup.tile_x, cup.tile_y + 1));
            try std.testing.expect(reach.stands(cup.tile_x, cup.tile_y + 1));
        }
    }
}

test "coffee refills one hit point, waits while the battery is full, and is gone once drunk" {
    var game = testGame();
    game.loadLevel(0);
    const cups = game.coffee_count;
    game.player.x = @floatFromInt(game.coffees[0].tile_x * config.TILE_SIZE + 8);
    game.player.y = @floatFromInt((game.coffees[0].tile_y + 1) * config.TILE_SIZE);
    game.updateCoffee();
    try std.testing.expectEqual(cups, game.coffee_count);

    game.player.health = 1;
    game.updateCoffee();
    game.updateCoffee();
    try std.testing.expectEqual(@as(i32, 2), game.player.health);
    try std.testing.expectEqual(cups - 1, game.coffee_count);

    game.loadLevel(0);
    try std.testing.expectEqual(cups, game.coffee_count);
    game.loadLevel(99); // the hardcoded fallback has none
    try std.testing.expectEqual(@as(usize, 0), game.coffee_count);
}

test "Level 5 has a use for every movement upgrade" {
    var game = testGame();
    game.loadLevel(4);
    const reach = try std.testing.allocator.create(TestReach);
    defer std.testing.allocator.destroy(reach);

    // With High Jump, the ledges up the arena's left wall are a way out on their own.
    var no_stairs = game;
    for (172..175) |x| no_stairs.tilemap.setTile(@intCast(x), 30, .empty);
    for (175..190) |x| {
        for (27..43) |y| no_stairs.tilemap.setTile(@intCast(x), @intCast(y), .empty);
    }
    reach.explore(&no_stairs, &.{}, 180, 46);
    try std.testing.expect(!reach.stands(172, 39) and !reach.stands(165, 26));
    reach.explore(&no_stairs, &.{.high_jump}, 180, 46);
    try std.testing.expect(reach.stands(172, 39) and reach.stands(165, 26));

    // The pit can be crossed without its moving platform, but only with a double jump.
    game.moving_platforms.reset();
    const over = 144; // on the far side
    reach.explore(&game, &.{.high_jump}, 165, 26);
    try std.testing.expect(!reach.stands(over, 26));
    reach.explore(&game, &.{ .high_jump, .double_jump }, 165, 26);
    try std.testing.expect(reach.stands(over, 26));
}

test "slamming next to a phased heisenbug in the level scores it" {
    var game = testGame();
    game.loadLevel(4);
    game.player.upgrades.add(.force_stomp);
    const bug = game.bugs.bugs[0];
    game.bugs.reset();
    game.bugs.bugs[0] = bug;
    game.bugs.count = 1;
    game.player.x = bug.x + 50;
    game.player.y = bug.y - 80;
    game.player.vy = -10;
    for (0..20) |_| game.bugs.update(1.0 / 60.0, &game.tilemap, Watcher.of(&game.player));
    try std.testing.expect(game.bugs.bugs[0].isPhased());

    var input = testInput(false);
    input.slam_pressed = true;
    game.updatePlaying(1.0 / 60.0, input);
    for (0..40) |_| game.updatePlaying(1.0 / 60.0, testInput(false));
    try std.testing.expectEqual(config.POINTS_PER_HEISENBUG, game.player.score);
    try std.testing.expect(game.all_bugs_defeated);
    try std.testing.expectEqual(config.BASE_HEALTH, game.player.health);
}

test "looking up raises the camera and lets it back down, never losing PM" {
    const dt: f32 = 1.0 / 60.0;
    var game = testGame();
    game.loadLevel(3);
    game.bugs.reset();
    game.player.invincible_timer = 100;
    game.player.x = 32 * config.TILE_SIZE;
    game.player.y = 74 * config.TILE_SIZE;
    for (0..5) |_| game.updatePlaying(dt, testInput(false));
    const before = game.camera.getWorldOffset().y;

    var look = testInput(false);
    look.look_up_down = true;
    for (0..60) |_| game.updatePlaying(dt, look);
    try std.testing.expectApproxEqAbs(before - config.LOOK_UP_DISTANCE, game.camera.getWorldOffset().y, 1);
    for (0..60) |_| game.updatePlaying(dt, testInput(false));
    try std.testing.expectEqual(before, game.camera.getWorldOffset().y);

    // On the floor of every level his feet stay on screen.
    for (0..Game.MAX_LEVELS) |level| {
        game.loadLevel(@intCast(level));
        game.bugs.reset();
        for (0..60) |_| game.updatePlaying(dt, look);
        const top = game.camera.getWorldOffset().y;
        try std.testing.expect(top >= 0);
        try std.testing.expect(game.player.y < top + config.VIEW_HEIGHT);
    }
}

test "PM can crouch through the gap under Level 1's Server Room ledge" {
    const dt: f32 = 1.0 / 60.0;
    for ([_]bool{ false, true }) |crouch| {
        var game = testGame();
        game.loadLevel(0);
        game.bugs.reset();
        game.sparks.spawn_point_count = 0;
        game.player.x = 50 * config.TILE_SIZE;
        game.player.y = 35 * config.TILE_SIZE;
        var input = testInput(false);
        input.move_x = 1;
        input.crouch_down = crouch;
        for (0..40) |_| game.updatePlaying(dt, input);
        try std.testing.expectEqual(crouch, game.player.x > 52 * config.TILE_SIZE);
    }
}
