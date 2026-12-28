//! Player module - Handles Programmer_Man character physics, movement, and rendering

const std = @import("std");
const rl = @import("raylib");
const config = @import("config.zig");
const audio = @import("audio.zig");
const controls = @import("controls.zig");
const Tilemap = @import("tilemap.zig").Tilemap;
const Upgrade = @import("upgrades.zig").Upgrade;
const UpgradeSet = @import("upgrades.zig").UpgradeSet;

const FRAME_W: f32 = 166.0; // 1000px sheet / 6 columns
const FRAME_H: f32 = 200.0; // content height per frame row

// Per-row Y origins in the sprite sheet.
// The sheet has text labels ("FACING RIGHT/LEFT") between rows 0 and 1,
// so we use explicit offsets to skip that band cleanly. Row 4 is the walk
// cycle: the same four side-profile poses as row 3 with the arm swing and
// stride pulled in, generated from row 3 by tools/make_walk_row.py.
const ROW_Y = [5]f32{ 30.0, 286.0, 520.0, 766.0, 1000.0 };
const ROW_RUN: u8 = 3;
const ROW_WALK: u8 = 4;

/// `running` picks between the two side-profile rows: the full sprint poses and
/// the subdued walk poses. Both rows lay their cycle out in columns 2..5, so the
/// column maths is shared.
fn getSpriteRect(state: PlayerState, anim_frame: u8, running: bool) rl.Rectangle {
    const col: f32 = @floatFromInt(switch (state) {
        .walking, .running => anim_frame + 2,
        .jumping, .falling, .stomping => 4, // column 4 = mid-stride airborne pose
        else => anim_frame,
    });
    const row: u8 = switch (state) {
        .idle, .dead => 0,
        .walking => ROW_WALK,
        .running => ROW_RUN,
        // Airborne keeps whichever pose the takeoff was made in, so a standing
        // hop doesn't suddenly throw a sprinter's arm out.
        .jumping, .falling, .stomping => if (running) ROW_RUN else ROW_WALK,
    };
    return rl.Rectangle{
        .x = col * FRAME_W,
        .y = ROW_Y[row],
        .width = FRAME_W,
        .height = FRAME_H,
    };
}

const HealthLine = struct { text: [:0]const u8, color: rl.Color };

/// The HUD health line: one '#' per hit point left and one '-' per hit point
/// lost, for any maximum. ASCII only, since the default font has no check marks.
fn healthLine(buf: []u8, health: i32, max_health: i32) HealthLine {
    const left: usize = @intCast(std.math.clamp(health, 0, max_health));
    const lost = @as(usize, @intCast(max_health)) - left;

    const message: []const u8, const color = if (left == 0)
        .{ "Build failed", rl.Color.red }
    else if (lost == 0)
        .{ "All tests passing", rl.Color.green }
    else if (left == 1)
        .{ "Critical bugs", rl.Color.orange }
    else
        .{ "Some failures", rl.Color.yellow };

    // An empty string padded with '#' or '-' to the wanted width makes the bar.
    const text = std.fmt.bufPrintZ(buf, "git status: [{s:#<[2]}{s:-<[3]}] {[4]s}", .{ "", "", left, lost, message }) catch "git status: ???";
    return .{ .text = text, .color = color };
}

pub const PlayerState = enum {
    idle,
    walking,
    running,
    jumping,
    falling,
    stomping,
    dead,
};

pub const Player = struct {
    // Position (center-bottom of player)
    x: f32,
    y: f32,

    // Velocity
    vx: f32,
    vy: f32,
    move_input: f32, // direction held, -1 to 1; update() eases vx toward it
    run_held: bool, // run modifier held with a direction, right now

    // State
    state: PlayerState,
    facing_right: bool,
    on_ground: bool,
    jump_requested: bool,
    jump_held: bool,
    coyote_timer: f32, // NEW: Allows jumping shortly after leaving platform
    jump_buffer_timer: f32, // NEW: Remembers jump press before landing
    running: bool, // run modifier held with a direction, or still slowing down from a run
    jump_impulse: f32, // impulse the current jump left the ground with
    air_jump_ready: bool, // Double Jump: the mid-air jump hasn't been used since landing
    air_jump_burst: rl.Vector2, // where the last mid-air jump happened
    air_jump_burst_timer: f32,
    skidding: bool, // in the middle of a hard turn
    skid_dust: rl.Vector2, // where the last hard turn began
    skid_dust_dir: f32, // the way he was sliding: -1 or 1
    skid_dust_timer: f32,

    // Animation
    anim_frame: u8,
    anim_timer: f32,

    // Stats
    lives: i32,
    score: i32,
    health: i32,
    invincible_timer: f32,
    upgrades: UpgradeSet, // abilities installed this run; kept across deaths and levels

    // Spawn point (tile coordinates) — updated per level so respawn returns here
    spawn_tile_x: i32,
    spawn_tile_y: i32,

    const Self = @This();

    pub fn init() Self {
        return Self{
            // Position player with center at spawn tile X, feet on top of spawn tile Y
            .x = @as(f32, @floatFromInt(config.SPAWN_TILE_X * config.TILE_SIZE)) + config.PLAYER_WIDTH / 2,
            .y = @as(f32, @floatFromInt(config.SPAWN_TILE_Y * config.TILE_SIZE)), // Feet at top of ground tile
            .vx = 0,
            .vy = 0,
            .move_input = 0,
            .run_held = false,
            .state = .idle,
            .facing_right = true,
            .on_ground = false,
            .jump_requested = false,
            .jump_held = false,
            .coyote_timer = 0,
            .jump_buffer_timer = 0,
            .running = false,
            .jump_impulse = config.PLAYER_JUMP_IMPULSE,
            .air_jump_ready = true,
            .air_jump_burst = .{ .x = 0, .y = 0 },
            .air_jump_burst_timer = 0,
            .skidding = false,
            .skid_dust = .{ .x = 0, .y = 0 },
            .skid_dust_dir = 1,
            .skid_dust_timer = 0,
            .anim_frame = 0,
            .anim_timer = 0,
            .lives = config.INITIAL_LIVES,
            .score = 0,
            .health = config.BASE_HEALTH,
            .invincible_timer = 0,
            .upgrades = .{},
            .spawn_tile_x = config.SPAWN_TILE_X,
            .spawn_tile_y = config.SPAWN_TILE_Y,
        };
    }

    pub fn respawn(self: *Self) void {
        // Position player at the level's spawn point (set by loadLevel)
        self.x = @as(f32, @floatFromInt(self.spawn_tile_x * config.TILE_SIZE)) + config.PLAYER_WIDTH / 2;
        self.y = @as(f32, @floatFromInt(self.spawn_tile_y * config.TILE_SIZE));
        self.vx = 0;
        self.vy = 0;
        self.state = .idle;
        self.on_ground = false;
        self.coyote_timer = 0;
        self.jump_buffer_timer = 0;
        self.running = false;
        self.jump_impulse = config.PLAYER_JUMP_IMPULSE;
        self.air_jump_ready = true;
        self.health = self.maxHealth();
        self.invincible_timer = 2.0; // Brief invincibility after respawn
    }

    pub fn handleInput(self: *Self, input: controls.FrameInput) void {
        // Horizontal movement
        const move_input = input.move_x;

        if (move_input < 0) {
            self.facing_right = false;
        }
        if (move_input > 0) {
            self.facing_right = true;
        }

        // The run modifier only counts while a direction is actually held, so
        // holding it while standing still doesn't arm a taller jump. Once
        // airborne the run latches until landing: letting go of the stick at the
        // apex shouldn't snap the sprite out of its sprint pose mid-flight.
        // On the ground it lasts until he has slowed to a walk.
        const wants_run = input.run_down and move_input != 0;
        const still_fast = !self.on_ground or @abs(self.vx) > config.PLAYER_WALK_SPEED;
        self.running = wants_run or (self.running and still_fast);
        self.run_held = wants_run;
        self.move_input = move_input;

        // Jump input - set buffer timer when jump is pressed
        if (input.jump_pressed) {
            self.jump_buffer_timer = 0.15; // Remember jump press for 0.15 seconds
        }
        self.jump_held = input.jump_down;
    }

    /// Ease vx toward the speed the held direction asks for.
    fn applyMomentum(self: *Self, dt: f32) void {
        if (self.on_ground) {
            const speed = if (self.run_held) config.PLAYER_RUN_SPEED else config.PLAYER_WALK_SPEED;
            self.vx = config.GROUND_MOMENTUM.apply(self.vx, self.move_input * speed, dt);
        } else {
            const speed = if (self.running) config.PLAYER_RUN_SPEED else config.PLAYER_WALK_SPEED;
            self.vx = config.AIR_MOMENTUM.apply(self.vx, self.move_input * speed * config.PLAYER_AIR_CONTROL, dt);
        }
    }

    /// Kick up dust, once, as PM starts to reverse out of a run.
    fn updateSkid(self: *Self, dt: f32) void {
        if (self.skid_dust_timer > 0) self.skid_dust_timer -= dt;

        const reversing = self.on_ground and self.vx * self.move_input < 0;
        if (reversing and !self.skidding and @abs(self.vx) >= config.SKID_MIN_SPEED) {
            self.skidding = true;
            self.skid_dust_dir = std.math.sign(self.vx);
            self.skid_dust = .{ .x = self.x, .y = self.y };
            self.skid_dust_timer = config.SKID_DUST_TIME;
            audio.playSkid(config.SFX_VOLUME);
        } else if (!reversing) {
            self.skidding = false;
        }
    }

    /// Movement and collision with the level's tiles. Call updatePose afterwards, once
    /// moving platforms have had their say in whether PM is on the ground.
    pub fn update(self: *Self, dt: f32, tilemap: *const Tilemap) void {
        self.updateSkid(dt); // before the turn starts braking him
        self.applyMomentum(dt);

        // Here rather than on landing, so moving platforms refresh it too.
        if (self.on_ground) self.air_jump_ready = true;
        if (self.air_jump_burst_timer > 0) self.air_jump_burst_timer -= dt;

        // Update invincibility
        if (self.invincible_timer > 0) {
            self.invincible_timer -= dt;
        }

        // Update timers
        if (self.jump_buffer_timer > 0) {
            self.jump_buffer_timer -= dt;
        }
        if (self.coyote_timer > 0) {
            self.coyote_timer -= dt;
        }

        // Handle jump with coyote time and input buffering
        const can_jump = self.on_ground or self.coyote_timer > 0;
        if (self.jump_buffer_timer > 0 and can_jump) {
            // Leaving the ground at a run carries a little extra lift, and the
            // High Jump upgrade multiplies on top of it.
            self.jump_impulse = config.PLAYER_JUMP_IMPULSE *
                @as(f32, if (self.running) config.PLAYER_RUN_JUMP_MULTIPLIER else 1.0) *
                @as(f32, if (self.upgrades.has(.high_jump)) config.HIGH_JUMP_MULTIPLIER else 1.0);
            self.vy = -self.jump_impulse;
            self.on_ground = false;
            self.state = .jumping;
            self.jump_buffer_timer = 0; // Consume the buffered jump
            self.coyote_timer = 0; // Consume coyote time
        } else if (self.jump_buffer_timer > 0 and self.upgrades.has(.double_jump) and self.air_jump_ready) {
            self.jump_impulse = config.PLAYER_JUMP_IMPULSE * config.AIR_JUMP_MULTIPLIER;
            self.vy = -self.jump_impulse;
            self.air_jump_ready = false;
            self.jump_buffer_timer = 0;
            self.air_jump_burst = .{ .x = self.x, .y = self.y };
            self.air_jump_burst_timer = config.AIR_JUMP_BURST_TIME;
        }

        // Variable jump height - cut jump short if button released early.
        // Measured against the impulse this jump actually left with, so a run
        // jump keeps the same half-height floor proportionally.
        if (!self.jump_held and self.vy < -self.jump_impulse * 0.5) {
            self.vy = -self.jump_impulse * 0.5;
        }

        // Apply gravity
        self.vy += config.PLAYER_GRAVITY * dt;

        // Clamp fall speed
        if (self.vy > config.PLAYER_MAX_FALL_SPEED) {
            self.vy = config.PLAYER_MAX_FALL_SPEED;
        }

        // Move and collide
        self.moveAndCollide(dt, tilemap);

        // Check for falling off level bottom (death)
        if (self.y > tilemap.getLevelPixelHeight() + 50) {
            self.health = 0; // Instant death when falling off screen
            self.invincible_timer = 0; // a pit kills even right after a respawn
            self.takeDamage();
        }
    }

    fn moveAndCollide(self: *Self, dt: f32, tilemap: *const Tilemap) void {
        const half_width = config.PLAYER_WIDTH / 2;

        // Substep the movement so a single step never travels more than half a
        // tile. A fast fall (max fall speed is > a tile per frame) or a hitched
        // mobile frame would otherwise move the player several tiles at once,
        // over-penetrate a platform, and let the landing snap below place the
        // feet inside/under the tile — leaving the player embedded and stuck.
        // Capping each step keeps penetration under one tile so the snap math
        // is correct, and prevents tunneling clean through thin platforms.
        const tile_size: f32 = @floatFromInt(config.TILE_SIZE);
        const max_disp = @max(@abs(self.vx), @abs(self.vy)) * dt;
        const max_step = tile_size * 0.5;
        const steps_f = @ceil(max_disp / max_step);
        const steps: usize = if (steps_f >= 1.0) @intFromFloat(steps_f) else 1;
        const sub_dt = dt / @as(f32, @floatFromInt(steps));

        var i: usize = 0;
        while (i < steps) : (i += 1) {
            self.stepCollide(sub_dt, half_width, tilemap);
        }

        // Keep player in bounds horizontally (use level dimensions, not screen)
        if (self.x < half_width) {
            self.x = half_width;
            self.vx = 0;
        }
        const level_pixel_w = tilemap.getLevelPixelWidth();
        if (self.x > level_pixel_w - half_width) {
            self.x = level_pixel_w - half_width;
            self.vx = 0;
        }
    }

    /// Advance the player by a single (sub-stepped) slice of `dt`, resolving
    /// horizontal then vertical tile collisions. Velocity is zeroed on contact
    /// so subsequent substeps in the same frame don't keep pushing into a tile.
    fn stepCollide(self: *Self, dt: f32, half_width: f32, tilemap: *const Tilemap) void {
        // Horizontal movement
        const new_x = self.x + self.vx * dt;
        if (!tilemap.checkCollision(new_x - half_width, self.y - config.PLAYER_HEIGHT, config.PLAYER_WIDTH, config.PLAYER_HEIGHT)) {
            self.x = new_x;
        } else {
            // Slide against wall
            self.vx = 0;
        }

        // Store previous ground state
        const was_on_ground = self.on_ground;

        // Vertical movement
        const new_y = self.y + self.vy * dt;

        // Check vertical collision - check slightly below player to detect ground properly
        const ground_check_y = new_y + 1; // Check 1 pixel below feet
        if (!tilemap.checkCollision(self.x - half_width, ground_check_y - config.PLAYER_HEIGHT, config.PLAYER_WIDTH, config.PLAYER_HEIGHT)) {
            self.y = new_y;
            self.on_ground = false;

            // Start coyote timer when walking off platform
            if (was_on_ground and !self.on_ground and self.vy >= 0) {
                self.coyote_timer = 0.1;
            }
        } else {
            if (self.vy > 0) {
                // Landing on ground - snap to tile grid. Because each substep
                // moves < 1 tile, the feet are guaranteed to be inside the
                // platform's top tile here, so this resolves to its surface.
                const tile_y = @as(i32, @intFromFloat((ground_check_y) / @as(f32, @floatFromInt(config.TILE_SIZE))));
                self.y = @as(f32, @floatFromInt(tile_y * config.TILE_SIZE));
                self.on_ground = true;
            } else if (self.vy < 0) {
                // Hit ceiling
                self.vy = 0;
            }

            if (self.on_ground) {
                self.vy = 0;
            }
        }
    }

    /// Pick the sprite pose and advance its animation. Runs after moving platforms, or
    /// PM would look like he is falling while he rides one.
    pub fn updatePose(self: *Self, dt: f32) void {
        self.updateState();
        self.updateAnimation(dt);
    }

    fn updateState(self: *Self) void {
        if (self.state == .dead) return;

        if (!self.on_ground) {
            if (self.vy < 0) {
                self.state = .jumping;
            } else {
                self.state = .falling;
            }
        } else {
            if (@abs(self.vx) > 10) {
                self.state = if (self.running) .running else .walking;
            } else {
                self.state = .idle;
            }
        }
    }

    fn updateAnimation(self: *Self, dt: f32) void {
        self.anim_timer += dt;

        const frame_duration: f32 = switch (self.state) {
            .walking => config.PLAYER_WALK_FRAME_TIME,
            .running => config.PLAYER_RUN_FRAME_TIME,
            else => 0.2,
        };

        // How many frames does this animation have?
        const frame_count: u32 = switch (self.state) {
            // side-profile frames (cols 2-5, remapped in getSpriteRect)
            .walking, .running => 4,
            else => 1, // idle/jump/fall: single static frame
        };

        // Clamp frame index after a state change (e.g. running→idle)
        if (self.anim_frame >= frame_count) {
            self.anim_frame = 0;
            self.anim_timer = 0;
        }

        if (self.anim_timer >= frame_duration) {
            self.anim_timer = 0;
            self.anim_frame = @intCast((@as(u32, self.anim_frame) + 1) % frame_count);
        }
    }

    pub fn bounce(self: *Self) void {
        // Called when stomping an enemy - gives a small bounce.
        // The bounce is not a jump, so the variable-height cut above goes back to
        // measuring against the base impulse (unchanged from before run existed).
        self.jump_impulse = config.PLAYER_JUMP_IMPULSE;
        self.vy = -config.PLAYER_JUMP_IMPULSE * config.PLAYER_BOUNCE_FACTOR;
        self.on_ground = false;
        self.air_jump_ready = true;
        self.state = .stomping;
    }

    pub fn addScore(self: *Self, points: i32) void {
        self.score += points;
    }

    /// Record a newly installed upgrade. Extra Hit Point also heals to full.
    pub fn installUpgrade(self: *Self, upgrade: Upgrade) void {
        self.upgrades.add(upgrade);
        if (upgrade == .extra_hp) self.health = self.maxHealth();
    }

    /// Hit points at full health with the upgrades currently owned.
    pub fn maxHealth(self: *const Self) i32 {
        return config.BASE_HEALTH + @as(i32, if (self.upgrades.has(.extra_hp)) 1 else 0);
    }

    pub fn takeDamage(self: *Self) void {
        // Take damage only if not invincible
        if (self.invincible_timer > 0) return;

        self.health -= 1;

        if (self.health <= 0) {
            // Out of health, lose a life
            self.lives -= 1;

            if (self.lives > 0) {
                self.respawn();
            } else {
                self.state = .dead;
            }
        } else {
            // Still have health, just give invincibility frames
            self.invincible_timer = 1.5; // 1.5 seconds of invincibility after taking damage
        }
    }

    /// Take a hit from something at `source_x`, and get knocked away from it.
    pub fn hitFrom(self: *Self, source_x: f32) void {
        if (self.invincible_timer > 0) return;

        const lives = self.lives;
        self.takeDamage();
        if (self.lives < lives) return; // respawned elsewhere, or dead

        const away: f32 = if (self.x != source_x)
            std.math.sign(self.x - source_x)
        else if (self.facing_right) -1 else 1;
        self.vx = away * config.KNOCKBACK_SPEED;
        self.vy = @min(self.vy, -config.KNOCKBACK_HOP); // don't cut a jump short
        // The hop mustn't swallow a jump pressed just after the hit.
        if (self.on_ground) self.coyote_timer = 0.1;
        self.on_ground = false;
    }

    // Keep addHealth for power-ups later
    pub fn addHealth(self: *Self) void {
        if (self.health < self.maxHealth()) {
            self.health += 1;
        }
    }

    pub fn getRect(self: *const Self) rl.Rectangle {
        return rl.Rectangle{
            .x = self.x - config.PLAYER_WIDTH / 2,
            .y = self.y - config.PLAYER_HEIGHT,
            .width = config.PLAYER_WIDTH,
            .height = config.PLAYER_HEIGHT,
        };
    }

    pub fn render(self: *const Self, texture: rl.Texture2D) void {
        self.renderAirJumpBurst();
        self.renderSkidDust();

        // Blink when invincible, but never vanish: the player still has to aim.
        var tint = rl.Color.white; // white tint = draw texture as-is
        if (self.invincible_timer > 0) {
            const blink: i32 = @as(i32, @intFromFloat(self.invincible_timer * 10)) & 1;
            if (blink == 0) tint.a = config.INVINCIBLE_BLINK_ALPHA;
        }

        const rect = self.getRect();
        var src = getSpriteRect(self.state, self.anim_frame, self.running);

        // Negative width flips the sprite horizontally — standard Raylib technique
        if (!self.facing_right) {
            src.width = -src.width;
        }

        rl.drawTexturePro(
            texture,
            src, // which part of the sheet to draw
            rect, // where on screen to draw it
            .{ .x = 0, .y = 0 }, // origin point (top-left, no rotation)
            0.0, // rotation
            tint,
        );
    }

    /// A puff of pixels spreading out and down from where PM jumped in mid-air.
    fn renderAirJumpBurst(self: *const Self) void {
        if (self.air_jump_burst_timer <= 0) return;
        const progress = 1.0 - self.air_jump_burst_timer / config.AIR_JUMP_BURST_TIME;
        var color = config.upgradeColor(.double_jump);
        color.a = @intFromFloat(255.0 * (1.0 - progress));

        const count = 7;
        for (0..count) |i| {
            const side = @as(f32, @floatFromInt(i)) / (count - 1) * 2.0 - 1.0; // -1 to 1
            rl.drawRectangleRec(.{
                .x = self.air_jump_burst.x + side * (8.0 + 18.0 * progress) - 2.0,
                .y = self.air_jump_burst.y + (1.0 - @abs(side) * 0.6) * 18.0 * progress - 2.0,
                .width = 4,
                .height = 4,
            }, color);
        }
    }

    /// Dust thrown up ahead of PM's shoes, the way he was sliding.
    fn renderSkidDust(self: *const Self) void {
        if (self.skid_dust_timer <= 0) return;
        const progress = 1.0 - self.skid_dust_timer / config.SKID_DUST_TIME;
        const spread = 1.0 - (1.0 - progress) * (1.0 - progress); // quick at first, then hangs
        const color = rl.Color{ .r = 214, .g = 204, .b = 184, .a = @intFromFloat(230.0 * (1.0 - progress)) };

        const count = 8;
        for (0..count) |i| {
            const along = @as(f32, @floatFromInt(i)) / (count - 1); // 0 to 1
            const height: f32 = if (i % 2 == 0) 14 else 7;
            const size: f32 = (if (i % 2 == 0) @as(f32, 6) else 4) * (1.0 - 0.4 * progress);
            rl.drawRectangleRec(.{
                .x = self.skid_dust.x + self.skid_dust_dir * (6.0 + (10.0 + 34.0 * along) * spread) - size / 2,
                .y = self.skid_dust.y - size - height * (1.0 - 0.5 * along) * spread,
                .width = size,
                .height = size,
            }, color);
        }
    }

    pub fn renderHUD(self: *const Self, has_gamepad: bool, gamepad_name: ?[:0]const u8) void {
        // Score
        var score_buf: [64]u8 = undefined;
        const score_text = std.fmt.bufPrintZ(&score_buf, "SCORE: {d}", .{self.score}) catch "SCORE: ???";
        rl.drawText(score_text, 10, 10, 20, config.HUD_COLOR);

        // Lives
        var lives_buf: [64]u8 = undefined;
        const lives_text = std.fmt.bufPrintZ(&lives_buf, "LIVES: {d}", .{self.lives}) catch "LIVES: ???";
        rl.drawText(lives_text, 10, 35, 20, config.HUD_COLOR);

        // Health bar with git status theme
        var health_buf: [96]u8 = undefined;
        const health = healthLine(&health_buf, self.health, self.maxHealth());
        rl.drawText(health.text, 10, 60, 18, health.color);

        if (gamepad_name) |name| {
            var controller_buf: [128]u8 = undefined;
            const controller_text = std.fmt.bufPrintZ(&controller_buf, "CONTROLLER: {s}", .{name}) catch "CONTROLLER: Connected";
            rl.drawText(controller_text, 10, 82, 16, config.HUD_COLOR);
        } else if (has_gamepad) {
            rl.drawText("CONTROLLER: Connected", 10, 82, 16, config.HUD_COLOR);
        }

        // Game over message
        if (self.state == .dead) {
            var restart_buf: [96]u8 = undefined;
            const restart_prompt = controls.getActionPrompt(.restart, has_gamepad);
            const restart_text = std.fmt.bufPrintZ(&restart_buf, "Press {s} to Restart", .{restart_prompt}) catch "Press R to Restart";
            const restart_text_width = rl.measureText(restart_text, 20);
            const restart_text_x = @divTrunc(config.SCREEN_WIDTH - restart_text_width, 2);

            rl.drawText("GAME OVER", config.SCREEN_WIDTH / 2 - 100, config.SCREEN_HEIGHT / 2 - 20, 40, rl.Color.red);
            rl.drawText(restart_text, restart_text_x, config.SCREEN_HEIGHT / 2 + 30, 20, config.HUD_COLOR);
        }
    }
};

/// Lose hit points one at a time, clearing invincibility between them, until a
/// life is lost. Returns how many hits that took.
fn testHitsPerLife(player: *Player) i32 {
    const lives = player.lives;
    var hits: i32 = 0;
    while (player.lives == lives) : (hits += 1) {
        player.invincible_timer = 0;
        player.takeDamage();
    }
    return hits;
}

test "extra hit point raises the maximum, and respawn restores to it" {
    var player = Player.init();
    try std.testing.expectEqual(@as(i32, 3), player.maxHealth());
    try std.testing.expectEqual(player.maxHealth(), player.health);
    try std.testing.expectEqual(@as(i32, 3), testHitsPerLife(&player));
    try std.testing.expectEqual(@as(i32, 3), player.health);

    player.installUpgrade(.extra_hp);
    try std.testing.expectEqual(@as(i32, 4), player.maxHealth());
    try std.testing.expectEqual(@as(i32, 4), testHitsPerLife(&player));
    try std.testing.expectEqual(@as(i32, 4), player.health);

    player.addHealth(); // already full
    try std.testing.expectEqual(@as(i32, 4), player.health);
    player.health = 3;
    player.addHealth();
    try std.testing.expectEqual(@as(i32, 4), player.health);
}

test "only the extra hit point upgrade heals" {
    for (std.enums.values(Upgrade)) |upgrade| {
        var player = Player.init();
        player.health = 1;
        player.installUpgrade(upgrade);
        try std.testing.expect(player.upgrades.has(upgrade));
        try std.testing.expectEqual(@as(i32, if (upgrade == .extra_hp) 4 else 1), player.health);
    }
}

/// Height in pixels of a full, held jump in an empty level.
fn testJumpHeight(player: *Player, running: bool) f32 {
    const tilemap = Tilemap.initDefault();
    player.y = 400;
    player.vy = 0;
    player.on_ground = true;
    player.running = running;
    player.jump_buffer_timer = 0.15;
    player.jump_held = true;
    player.update(1.0 / 240.0, &tilemap);
    while (player.vy < 0) player.update(1.0 / 240.0, &tilemap);
    return 400 - player.y;
}

test "high jump raises walking and running jumps but not the stomp bounce" {
    var player = Player.init();
    try std.testing.expectApproxEqAbs(@as(f32, 84), testJumpHeight(&player, false), 2);
    try std.testing.expectApproxEqAbs(@as(f32, 106), testJumpHeight(&player, true), 2);
    player.bounce();
    const bounce_vy = player.vy;

    player.installUpgrade(.high_jump);
    try std.testing.expectApproxEqAbs(@as(f32, 121), testJumpHeight(&player, false), 2);
    try std.testing.expectApproxEqAbs(@as(f32, 152), testJumpHeight(&player, true), 2);
    player.bounce();
    try std.testing.expectEqual(bounce_vy, player.vy);
}

test "health line fits any maximum" {
    const Case = struct { health: i32, max: i32, text: []const u8, color: rl.Color };
    const cases = [_]Case{
        .{ .health = 3, .max = 3, .text = "git status: [###] All tests passing", .color = rl.Color.green },
        .{ .health = 2, .max = 3, .text = "git status: [##-] Some failures", .color = rl.Color.yellow },
        .{ .health = 4, .max = 4, .text = "git status: [####] All tests passing", .color = rl.Color.green },
        .{ .health = 3, .max = 4, .text = "git status: [###-] Some failures", .color = rl.Color.yellow },
        .{ .health = 1, .max = 4, .text = "git status: [#---] Critical bugs", .color = rl.Color.orange },
        .{ .health = 0, .max = 4, .text = "git status: [----] Build failed", .color = rl.Color.red },
        .{ .health = -1, .max = 3, .text = "git status: [---] Build failed", .color = rl.Color.red },
        .{ .health = 9, .max = 10, .text = "git status: [#########-] Some failures", .color = rl.Color.yellow },
    };
    for (cases) |case| {
        var buf: [96]u8 = undefined;
        const line = healthLine(&buf, case.health, case.max);
        try std.testing.expectEqualStrings(case.text, line.text);
        try std.testing.expectEqual(case.color, line.color);
    }
}

test "falling in a pit costs one life at once, even while invincible" {
    const tilemap = Tilemap.initDefault();
    var player = Player.init();
    player.respawn();
    try std.testing.expect(player.invincible_timer > 0);

    player.y = tilemap.getLevelPixelHeight() + 100;
    player.update(1.0 / 60.0, &tilemap);
    try std.testing.expectEqual(config.INITIAL_LIVES - 1, player.lives);
    try std.testing.expectEqual(player.maxHealth(), player.health);

    // Back at the spawn point with fresh invincibility, not falling again.
    try std.testing.expect(player.invincible_timer > 0);
    player.update(1.0 / 60.0, &tilemap);
    try std.testing.expectEqual(config.INITIAL_LIVES - 1, player.lives);
}

/// Press jump, then let one frame pass. Returns whether that started a jump.
fn testPressJump(player: *Player, tilemap: *const Tilemap) bool {
    const before = player.vy;
    player.jump_buffer_timer = 0.15;
    player.jump_held = true;
    player.update(1.0 / 60.0, tilemap);
    player.jump_buffer_timer = 0; // don't let an unused press fire later
    return player.vy < before - 100;
}

/// PM in mid-air, far from anything, with his coyote time over.
fn testAirborne(player: *Player) void {
    player.y = 300;
    player.vy = 0;
    player.on_ground = false;
    player.coyote_timer = 0;
}

test "double jump gives one mid-air jump, refreshed by landing or a stomp" {
    const tilemap = Tilemap.initDefault();
    var player = Player.init();
    testAirborne(&player);
    try std.testing.expect(!testPressJump(&player, &tilemap)); // not without the upgrade

    player.installUpgrade(.double_jump);
    testAirborne(&player);
    try std.testing.expect(testPressJump(&player, &tilemap));
    try std.testing.expect(player.air_jump_burst_timer > 0);
    testAirborne(&player);
    try std.testing.expect(!testPressJump(&player, &tilemap)); // already used

    // The jump off the ground isn't the mid-air one.
    player.on_ground = true;
    try std.testing.expect(testPressJump(&player, &tilemap));
    testAirborne(&player);
    try std.testing.expect(testPressJump(&player, &tilemap));
    testAirborne(&player);
    try std.testing.expect(!testPressJump(&player, &tilemap));

    player.bounce();
    testAirborne(&player);
    try std.testing.expect(testPressJump(&player, &tilemap));

    // Nor is a late jump just after walking off a ledge.
    player.bounce();
    testAirborne(&player);
    player.coyote_timer = 0.05;
    try std.testing.expect(testPressJump(&player, &tilemap));
    try std.testing.expect(player.air_jump_ready);
}

test "high jump does not raise the mid-air jump" {
    const tilemap = Tilemap.initDefault();
    var player = Player.init();
    player.installUpgrade(.double_jump);
    player.installUpgrade(.high_jump);
    testAirborne(&player);
    try std.testing.expect(testPressJump(&player, &tilemap));
    try std.testing.expectEqual(config.PLAYER_JUMP_IMPULSE * config.AIR_JUMP_MULTIPLIER, player.jump_impulse);
}

/// Hold `move_x` (and maybe run) for `seconds`. `grounded` pins PM to the ground, or
/// holds him in mid-air, in an empty level.
fn testMove(player: *Player, move_x: f32, run: bool, grounded: bool, seconds: f32) void {
    const dt: f32 = 1.0 / 240.0;
    const tilemap = Tilemap.initDefault();
    var elapsed: f32 = 0;
    while (elapsed < seconds) : (elapsed += dt) {
        player.y = 300;
        player.vy = 0;
        player.on_ground = grounded;
        player.handleInput(.{
            .move_x = move_x,
            .jump_pressed = false,
            .jump_down = false,
            .run_down = run,
            .submit_pressed = false,
            .pause_pressed = false,
            .restart_pressed = false,
            .hack_pressed = false,
            .has_gamepad = false,
            .gamepad_name = null,
        });
        player.update(dt, &tilemap);
    }
}

/// How far PM slides after letting go of a direction held on the ground.
fn testSlide(run: bool) f32 {
    var player = Player.init();
    player.x = 200;
    testMove(&player, 1, run, true, 0.5);
    const from = player.x;
    testMove(&player, 0, false, true, 0.5);
    std.debug.assert(player.vx == 0);
    return player.x - from;
}

test "PM slides to a stop, further from a run than from a walk" {
    try std.testing.expectApproxEqAbs(@as(f32, 14), testSlide(false), 1);
    try std.testing.expectApproxEqAbs(@as(f32, 39), testSlide(true), 1);
}

test "PM reaches full speed, and reversing carries him on before he turns" {
    var player = Player.init();
    player.x = 300;
    testMove(&player, 1, true, true, 0.5);
    try std.testing.expectEqual(config.PLAYER_RUN_SPEED, player.vx);

    testMove(&player, -1, true, true, 0.05);
    try std.testing.expect(player.vx > 0); // still skidding
    try std.testing.expect(!player.facing_right); // but he answers at once
    testMove(&player, -1, true, true, 0.5);
    try std.testing.expectEqual(-config.PLAYER_RUN_SPEED, player.vx);

    // Letting go of run eases down to a walk, and he stops sprinting there.
    testMove(&player, -1, false, true, 0.02);
    try std.testing.expect(player.running);
    testMove(&player, -1, false, true, 0.3);
    try std.testing.expect(!player.running);
    try std.testing.expectEqual(-config.PLAYER_WALK_SPEED, player.vx);
}

test "takeoff speed barely lengthens a jump" {
    for ([_]bool{ false, true }) |run| {
        var player = Player.init();
        player.x = 200;
        testMove(&player, 1, run, true, 0.5);
        const from = player.x;
        testMove(&player, 1, run, false, 0.75);
        const speed = if (run) config.PLAYER_RUN_SPEED else config.PLAYER_WALK_SPEED;
        const extra = player.x - from - speed * config.PLAYER_AIR_CONTROL * 0.75;
        try std.testing.expect(extra >= 0); // never shorter: every old jump still clears
        try std.testing.expect(extra < 11);
    }
}

test "only reversing out of a run on the ground kicks up dust, once per turn" {
    const Case = struct { run: bool, grounded: bool, dust: bool };
    for ([_]Case{
        .{ .run = true, .grounded = true, .dust = true },
        .{ .run = false, .grounded = true, .dust = false },
        .{ .run = true, .grounded = false, .dust = false },
    }) |case| {
        var player = Player.init();
        player.x = 300;
        testMove(&player, 1, case.run, true, 0.5);
        try std.testing.expect(player.skid_dust_timer <= 0); // not for just running
        testMove(&player, -1, case.run, case.grounded, 0.02);
        try std.testing.expectEqual(case.dust, player.skid_dust_timer > 0);
        if (!case.dust) continue;

        try std.testing.expectEqual(@as(f32, 1), player.skid_dust_dir);
        const began = player.skid_dust.x;
        testMove(&player, -1, true, true, 0.5);
        try std.testing.expectEqual(began, player.skid_dust.x);
        try std.testing.expect(player.skid_dust_timer <= 0);

        // Turning back again is a new skid, the other way.
        testMove(&player, 1, true, true, 0.02);
        try std.testing.expect(player.skid_dust_timer > 0);
        try std.testing.expectEqual(@as(f32, -1), player.skid_dust_dir);
    }

    // Letting go slides to a stop without one.
    var player = Player.init();
    player.x = 300;
    testMove(&player, 1, true, true, 0.5);
    testMove(&player, 0, false, true, 0.5);
    try std.testing.expect(player.skid_dust_timer <= 0);
}

test "a hit knocks PM away from its source, but a lost life doesn't" {
    for ([_]f32{ -5, 5 }) |offset| {
        var player = Player.init();
        player.on_ground = true;
        player.hitFrom(player.x + offset);
        try std.testing.expectEqual(config.BASE_HEALTH - 1, player.health);
        try std.testing.expect(player.vx * offset < 0);
        try std.testing.expect(player.vy < 0);

        // Another hit while he is invincible does nothing.
        const vx = player.vx;
        player.hitFrom(player.x - offset);
        try std.testing.expectEqual(vx, player.vx);
        try std.testing.expectEqual(config.BASE_HEALTH - 1, player.health);

        // He can still jump right away.
        const tilemap = Tilemap.initDefault();
        try std.testing.expect(testPressJump(&player, &tilemap));
    }

    var player = Player.init();
    player.health = 1;
    player.hitFrom(player.x + 5);
    try std.testing.expectEqual(config.INITIAL_LIVES - 1, player.lives);
    try std.testing.expectEqual(@as(f32, 0), player.vx);
    try std.testing.expectEqual(@as(f32, 0), player.vy);
}
