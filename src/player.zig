//! Player module - Handles Programmer_Man character physics, movement, and rendering

const std = @import("std");
const rl = @import("raylib");
const config = @import("config.zig");
const audio = @import("audio.zig");
const controls = @import("controls.zig");
const pm_sprite = @import("pm_sprite.zig");
const Tilemap = @import("tilemap.zig").Tilemap;
const Upgrade = @import("upgrades.zig").Upgrade;
const UpgradeSet = @import("upgrades.zig").UpgradeSet;

/// Slower than this up or down, PM is at the top of his jump.
const APEX_SPEED: f32 = 130.0;

/// The health meter's color: green when full, then yellow, and red for the last hit point.
fn healthColor(health: i32, max_health: i32) rl.Color {
    if (health >= max_health) return .{ .r = 70, .g = 225, .b = 110, .a = 255 };
    if (health > 1) return .{ .r = 255, .g = 205, .b = 60, .a = 255 };
    return .{ .r = 255, .g = 75, .b = 65, .a = 255 };
}

/// The HUD health meter: a battery with one cell per hit point, for any maximum.
fn drawHealthMeter(x: i32, y: i32, health: i32, max_health: i32) void {
    const cell_w = 22;
    const cell_h = 12;
    const gap = 2;
    const border = 2;
    const w = max_health * (cell_w + gap) + gap + border * 2;
    const h = cell_h + (gap + border) * 2;
    const case = rl.Color{ .r = 215, .g = 225, .b = 235, .a = 255 };

    rl.drawRectangle(x, y, w, h, case);
    rl.drawRectangle(x + w, y + 6, 4, h - 12, case); // the battery's tip
    rl.drawRectangle(x + border, y + border, w - border * 2, h - border * 2, .{ .r = 14, .g = 18, .b = 26, .a = 255 });

    var color = healthColor(health, max_health);
    // The last hit point pulses.
    if (health == 1) color.a = @intFromFloat(175.0 + 80.0 * @sin(rl.getTime() * 8.0));
    var i: i32 = 0;
    while (i < max_health) : (i += 1) {
        const cx = x + border + gap + i * (cell_w + gap);
        const cy = y + border + gap;
        if (i < health) {
            rl.drawRectangle(cx, cy, cell_w, cell_h, color);
            rl.drawRectangle(cx, cy, cell_w, 3, .{ .r = 255, .g = 255, .b = 255, .a = 90 });
        } else {
            rl.drawRectangle(cx, cy, cell_w, cell_h, .{ .r = 44, .g = 50, .b = 62, .a = 255 });
        }
    }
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
    slamming: bool, // Force Stomp: diving straight down until he lands on something
    shockwave: rl.Vector2, // where the last slam landed
    shockwave_timer: f32,
    crouch_held: bool,
    crouching: bool, // also while there is no room to stand up, whatever is held
    look_up_held: bool,
    looking_up: bool,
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
    heat: f32, // 0 is cool; at 1 it costs a hit point (see updateHeat)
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
            .slamming = false,
            .shockwave = .{ .x = 0, .y = 0 },
            .shockwave_timer = 0,
            .crouch_held = false,
            .crouching = false,
            .look_up_held = false,
            .looking_up = false,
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
            .heat = 0,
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
        self.slamming = false;
        self.crouching = false;
        self.looking_up = false;
        self.health = self.maxHealth();
        self.heat = 0;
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
        self.crouch_held = input.crouch_down;
        self.look_up_held = input.look_up_down;

        // Jump input - set buffer timer when jump is pressed
        if (input.jump_pressed) {
            self.jump_buffer_timer = 0.15; // Remember jump press for 0.15 seconds
        }
        self.jump_held = input.jump_down;

        if (input.slam_pressed and !self.on_ground and self.upgrades.has(.force_stomp)) {
            self.slamming = true;
            self.coyote_timer = 0;
        }
    }

    /// End a slam that has reached the ground, throwing up the shock wave. Returns whether
    /// there was one. Call once moving platforms have had their say, like updatePose.
    pub fn finishSlam(self: *Self) bool {
        if (!self.slamming or !self.on_ground) return false;
        self.slamming = false;
        self.startShockwave();
        return true;
    }

    pub fn startShockwave(self: *Self) void {
        self.shockwave = .{ .x = self.x, .y = self.y };
        self.shockwave_timer = config.SHOCKWAVE_TIME;
    }

    /// How tall the box that collides is right now.
    pub fn bodyHeight(self: *const Self) f32 {
        return if (self.crouching) config.PLAYER_CROUCH_HEIGHT else config.PLAYER_HEIGHT;
    }

    /// Whether nothing is in the way of PM's head if he stands up straight.
    fn hasHeadroom(self: *const Self, tilemap: *const Tilemap) bool {
        const extra = config.PLAYER_HEIGHT - config.PLAYER_CROUCH_HEIGHT;
        return !tilemap.checkCollision(self.x - config.PLAYER_WIDTH / 2, self.y - config.PLAYER_HEIGHT, config.PLAYER_WIDTH, extra);
    }

    /// Crouch on the ground while it is held, and stay down for as long as the ceiling is low.
    fn updateCrouch(self: *Self, tilemap: *const Tilemap) void {
        const wants = self.crouch_held and self.on_ground;
        self.crouching = wants or (self.crouching and !self.hasHeadroom(tilemap));
        if (self.crouching) {
            self.running = false;
            self.run_held = false;
        }
    }

    /// Ease vx toward the speed the held direction asks for.
    fn applyMomentum(self: *Self, dt: f32) void {
        if (self.on_ground) {
            const speed = if (self.crouching)
                config.PLAYER_CROUCH_SPEED
            else if (self.run_held) config.PLAYER_RUN_SPEED else config.PLAYER_WALK_SPEED;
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
        self.updateCrouch(tilemap);
        self.updateSkid(dt); // before the turn starts braking him
        self.applyMomentum(dt);

        // Here rather than on landing, so moving platforms refresh it too.
        if (self.on_ground) self.air_jump_ready = true;
        if (self.air_jump_burst_timer > 0) self.air_jump_burst_timer -= dt;
        if (self.shockwave_timer > 0) self.shockwave_timer -= dt;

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
        // Jumping stands him up first, so under a low ceiling he can't.
        const wants_jump = self.jump_buffer_timer > 0 and (!self.crouching or self.hasHeadroom(tilemap));
        if (wants_jump) self.crouching = false;
        const can_jump = self.on_ground or self.coyote_timer > 0;
        if (wants_jump and can_jump) {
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
        } else if (wants_jump and self.upgrades.has(.double_jump) and self.air_jump_ready and !self.slamming) {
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

        // A slam goes straight down at a steady speed.
        if (self.slamming) {
            self.vx = 0;
            self.vy = config.SLAM_SPEED;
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
        if (!tilemap.checkCollision(new_x - half_width, self.y - self.bodyHeight(), config.PLAYER_WIDTH, self.bodyHeight())) {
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
        if (!tilemap.checkCollision(self.x - half_width, ground_check_y - self.bodyHeight(), config.PLAYER_WIDTH, self.bodyHeight())) {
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
        self.looking_up = self.look_up_held and self.state == .idle and !self.crouching and self.move_input == 0;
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
        // anim_timer is the fraction of the current frame that has gone by.
        const count: u8, const advance: f32 = switch (self.state) {
            .walking => .{ pm_sprite.CYCLE_FRAMES, @abs(self.vx) * dt / @as(f32, if (self.crouching) config.PLAYER_CROUCH_FRAME_DISTANCE else config.PLAYER_WALK_FRAME_DISTANCE) },
            .running => .{ pm_sprite.CYCLE_FRAMES, @abs(self.vx) * dt / config.PLAYER_RUN_FRAME_DISTANCE },
            .idle => .{ pm_sprite.IDLE_TICKS, dt / config.PLAYER_IDLE_TICK },
            else => return, // one still pose; the stride picks up where it left off on landing
        };
        // Standing still has more frames than a stride, and a jump can come between them.
        if (self.anim_frame >= count) {
            self.anim_frame = 0;
            self.anim_timer = 0;
        }
        self.anim_timer += advance;
        while (self.anim_timer >= 1) {
            self.anim_timer -= 1;
            self.anim_frame = (self.anim_frame + 1) % count;
        }
    }

    fn spritePose(self: *const Self) pm_sprite.Pose {
        if (self.crouching) return switch (self.state) {
            .idle => .{ .crouch = self.anim_frame },
            .walking, .running => .{ .crouch_walk = self.anim_frame },
            else => .{ .crouch = 0 },
        };
        return switch (self.state) {
            .idle => if (self.looking_up) .{ .look_up = self.anim_frame } else .{ .idle = self.anim_frame },
            .dead => .{ .idle = 0 },
            .walking, .running => if (self.skidding)
                .skid
            else if (self.state == .running)
                .{ .run = self.anim_frame }
            else
                .{ .walk = self.anim_frame },
            .jumping, .falling, .stomping => if (self.vy < -APEX_SPEED)
                .rise
            else if (self.vy < APEX_SPEED)
                .apex
            else
                .fall,
        };
    }

    pub fn bounce(self: *Self) void {
        // Called when stomping an enemy - gives a small bounce.
        // The bounce is not a jump, so the variable-height cut above goes back to
        // measuring against the base impulse (unchanged from before run existed).
        self.jump_impulse = config.PLAYER_JUMP_IMPULSE;
        self.vy = -config.PLAYER_JUMP_IMPULSE * config.PLAYER_BOUNCE_FACTOR;
        self.on_ground = false;
        self.air_jump_ready = true;
        self.slamming = false;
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

        // Still have health, just give invincibility frames
        if (!self.loseHitPoint()) self.invincible_timer = 1.5; // seconds
    }

    /// Returns whether that was the last one, so that PM respawned or died.
    fn loseHitPoint(self: *Self) bool {
        self.health -= 1;

        if (self.health <= 0) {
            // Out of health: use up a spare life, or end the game if there are none left
            if (self.lives > 0) {
                self.lives -= 1;
                self.respawn();
            } else {
                self.state = .dead;
            }
            return true;
        }
        return false;
    }

    /// Heat up in a `hot` level, or cool off. Returns whether the heat just cost a hit
    /// point, which it does even while PM is invincible, and without knocking him back.
    pub fn updateHeat(self: *Self, dt: f32, hot: bool) bool {
        if (!hot or self.upgrades.has(.cooldown)) {
            self.heat = @max(self.heat - dt / config.HEAT_COOL_TIME, 0);
            return false;
        }
        self.heat += dt / config.HEAT_FILL_TIME;
        if (self.heat < 1) return false;
        self.heat = config.HEAT_AFTER_DRAIN;
        _ = self.loseHitPoint();
        return true;
    }

    /// Take a hit from something at `source_x`, and get knocked away from it.
    pub fn hitFrom(self: *Self, source_x: f32) void {
        if (self.invincible_timer > 0) return;

        const lives = self.lives;
        self.takeDamage();
        if (self.lives < lives or self.state == .dead) return; // respawned elsewhere, or dead

        const away: f32 = if (self.x != source_x)
            std.math.sign(self.x - source_x)
        else if (self.facing_right) -1 else 1;
        self.vx = away * config.KNOCKBACK_SPEED;
        self.vy = @min(self.vy, -config.KNOCKBACK_HOP); // don't cut a jump short
        // The hop mustn't swallow a jump pressed just after the hit.
        if (self.on_ground) self.coyote_timer = 0.1;
        self.on_ground = false;
        self.slamming = false;
    }

    /// Refill one hit point, up to the maximum.
    pub fn addHealth(self: *Self) void {
        if (self.health < self.maxHealth()) {
            self.health += 1;
        }
    }

    pub fn getRect(self: *const Self) rl.Rectangle {
        return rl.Rectangle{
            .x = self.x - config.PLAYER_WIDTH / 2,
            .y = self.y - self.bodyHeight(),
            .width = config.PLAYER_WIDTH,
            .height = self.bodyHeight(),
        };
    }

    pub fn render(self: *const Self, texture: rl.Texture2D) void {
        self.renderAirJumpBurst();
        self.renderSlam();
        self.renderSkidDust();

        // Blink when invincible, but never vanish: the player still has to aim.
        var tint = rl.Color.white; // white tint = draw texture as-is
        if (self.invincible_timer > 0) {
            const blink: i32 = @as(i32, @intFromFloat(self.invincible_timer * 10)) & 1;
            if (blink == 0) tint.a = config.INVINCIBLE_BLINK_ALPHA;
        }

        // One sheet pixel to one screen pixel.
        const scale = 1.0 / config.CAMERA_ZOOM;
        const feet = rl.Vector2{ .x = config.snapToPixel(self.x), .y = config.snapToPixel(self.y) };
        pm_sprite.draw(texture, self.spritePose(), feet, self.facing_right, scale, tint);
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

    /// Streaks above PM while he dives, and the wave racing out along the ground after.
    fn renderSlam(self: *const Self) void {
        const accent = config.upgradeColor(.force_stomp);
        if (self.slamming) {
            for ([_]f32{ -9, 0, 9 }, [_]f32{ 22, 34, 22 }) |x, length| {
                const top = self.y - config.PLAYER_HEIGHT - 8.0;
                rl.drawRectangleRec(.{ .x = self.x + x - 1.5, .y = top - length, .width = 3, .height = length }, .{ .r = accent.r, .g = accent.g, .b = accent.b, .a = 170 });
            }
        }

        if (self.shockwave_timer <= 0) return;
        const progress = 1.0 - self.shockwave_timer / config.SHOCKWAVE_TIME;
        const reach = config.SHOCKWAVE_RANGE * (1.0 - (1.0 - progress) * (1.0 - progress));
        const alpha: u8 = @intFromFloat(255.0 * (1.0 - progress));
        for ([_]f32{ -1, 1 }) |side| {
            // A crest of pixels, tallest at its leading edge.
            for (0..5) |i| {
                const behind = @as(f32, @floatFromInt(i)) * 7.0;
                if (behind > reach) break;
                const height = (22.0 - behind * 0.55) * (1.0 - 0.6 * progress);
                rl.drawRectangleRec(.{
                    .x = self.shockwave.x + side * (reach - behind) - 2.5,
                    .y = self.shockwave.y - height,
                    .width = 5,
                    .height = height,
                }, if (i == 0) .{ .r = 225, .g = 235, .b = 255, .a = alpha } else .{ .r = accent.r, .g = accent.g, .b = accent.b, .a = alpha });
            }
        }
        rl.drawRectangleRec(.{ .x = self.shockwave.x - reach, .y = self.shockwave.y - 3, .width = reach * 2, .height = 3 }, .{ .r = accent.r, .g = accent.g, .b = accent.b, .a = alpha });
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

        drawHealthMeter(10, 58, self.health, self.maxHealth());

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
            const restart_text = std.fmt.bufPrintZ(&restart_buf, "Press {s} to Try Again", .{restart_prompt}) catch "Press R to Try Again";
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

test "the health meter is green only when full, and red only on the last hit point" {
    for ([_]i32{ 3, 4 }) |max| {
        const full = healthColor(max, max);
        const low = healthColor(1, max);
        try std.testing.expect(full.g > full.r and low.r > low.g);
        var health: i32 = 2;
        while (health < max) : (health += 1) {
            const some = healthColor(health, max);
            try std.testing.expect(!std.meta.eql(some, full) and !std.meta.eql(some, low));
        }
    }
}

test "the life at 0 is still played, and losing it ends the game" {
    var player = Player.init();
    var expected = config.INITIAL_LIVES;
    while (expected > 0) {
        expected -= 1;
        _ = testHitsPerLife(&player);
        try std.testing.expectEqual(expected, player.lives);
        try std.testing.expect(player.state != .dead);
        try std.testing.expectEqual(player.maxHealth(), player.health);
    }
    for (0..config.BASE_HEALTH) |_| {
        try std.testing.expect(player.state != .dead);
        player.invincible_timer = 0;
        player.hitFrom(player.x + 5);
    }
    try std.testing.expect(player.state == .dead);
    try std.testing.expectEqual(@as(i32, 0), player.lives);
}

test "heat drains the battery bit by bit, and Cooldown stops it for good" {
    const dt: f32 = 1.0 / 60.0;
    var player = Player.init();
    for (0..60 * 60) |_| try std.testing.expect(!player.updateHeat(dt, false)); // not a hot level

    // The first hit point goes after HEAT_FILL_TIME, and the rest come sooner.
    player.invincible_timer = 100; // no help against heat
    var frames: f32 = 0;
    while (!player.updateHeat(dt, true)) frames += 1;
    try std.testing.expectApproxEqAbs(config.HEAT_FILL_TIME, frames * dt, 0.1);
    try std.testing.expectEqual(config.BASE_HEALTH - 1, player.health);
    frames = 0;
    while (!player.updateHeat(dt, true)) frames += 1;
    try std.testing.expectApproxEqAbs(config.HEAT_FILL_TIME * (1 - config.HEAT_AFTER_DRAIN), frames * dt, 0.1);
    try std.testing.expectEqual(config.BASE_HEALTH - 2, player.health);

    // The last one costs a life, and PM starts the next one cool.
    while (!player.updateHeat(dt, true)) {}
    try std.testing.expectEqual(config.INITIAL_LIVES - 1, player.lives);
    try std.testing.expectEqual(player.maxHealth(), player.health);
    try std.testing.expectEqual(@as(f32, 0), player.heat);

    player.heat = 0.9;
    player.installUpgrade(.cooldown);
    for (0..60 * 60) |_| try std.testing.expect(!player.updateHeat(dt, true));
    try std.testing.expectEqual(@as(f32, 0), player.heat);
    try std.testing.expectEqual(player.maxHealth(), player.health);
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

test "a force stomp dives straight down to one shock wave, and needs the upgrade and some air" {
    const dt: f32 = 1.0 / 60.0;
    var tilemap = Tilemap.initDefault();
    for (0..config.TILES_X) |x| tilemap.setTile(@intCast(x), 30, .solid);
    var slam = testMoveInput(1, true);
    slam.slam_pressed = true;

    var player = Player.init();
    testAirborne(&player);
    player.handleInput(slam);
    try std.testing.expect(!player.slamming); // no upgrade

    player.installUpgrade(.force_stomp);
    player.installUpgrade(.double_jump);
    player.on_ground = true;
    player.handleInput(slam);
    try std.testing.expect(!player.slamming); // on the ground

    testAirborne(&player);
    const x = player.x;
    player.handleInput(slam);
    try std.testing.expect(player.slamming);
    try std.testing.expect(!testPressJump(&player, &tilemap)); // committed to it
    var landings: u32 = 0;
    for (0..60) |_| {
        player.handleInput(testMoveInput(0, false));
        player.update(dt, &tilemap);
        if (player.finishSlam()) landings += 1;
    }
    try std.testing.expectEqual(1, landings);
    try std.testing.expectEqual(x, player.x);
    try std.testing.expectEqual(@as(f32, 30 * 16), player.y);
    try std.testing.expect(config.SLAM_SPEED >= config.POWER_STOMP_MIN_FALL_SPEED);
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
        player.handleInput(testMoveInput(move_x, run));
        player.update(dt, &tilemap);
    }
}

fn testMoveInput(move_x: f32, run: bool) controls.FrameInput {
    return .{
        .move_x = move_x,
        .jump_pressed = false,
        .jump_down = false,
        .run_down = run,
        .submit_pressed = false,
        .pause_pressed = false,
        .restart_pressed = false,
        .hack_pressed = false,
        .slam_pressed = false,
        .has_gamepad = false,
        .gamepad_name = null,
    };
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

test "landing in a walk after jumping from a standstill shows a frame that exists" {
    var player = Player.init();
    player.on_ground = true;
    player.state = .idle;
    player.anim_frame = pm_sprite.IDLE_TICKS - 1;

    player.state = .jumping; // as update() does on takeoff
    player.on_ground = false;
    player.vy = -400;
    player.updatePose(0.01);
    try std.testing.expect(player.spritePose() == .rise);

    player.on_ground = true;
    player.vy = 0;
    player.vx = config.PLAYER_WALK_SPEED;
    player.updatePose(0.01);
    try std.testing.expect(player.spritePose().walk < pm_sprite.CYCLE_FRAMES);
}

/// Floor along the bottom of an empty level, with a slab two tiles above it from tile 20 to 30.
fn testLowCeiling() Tilemap {
    var tilemap = Tilemap.initDefault();
    for (0..50) |x| tilemap.setTile(@intCast(x), 35, .solid);
    for (20..30) |x| tilemap.setTile(@intCast(x), 32, .solid);
    return tilemap;
}

fn testCrouchStep(player: *Player, tilemap: *const Tilemap, input: controls.FrameInput, seconds: f32) void {
    const dt: f32 = 1.0 / 60.0;
    var elapsed: f32 = 0;
    while (elapsed < seconds) : (elapsed += dt) {
        player.handleInput(input);
        player.update(dt, tilemap);
        player.updatePose(dt);
    }
}

test "PM crouches under a low platform, and can't stand or jump until he is out" {
    const tile: f32 = config.TILE_SIZE;
    const tilemap = testLowCeiling();
    var player = Player.init();
    player.upgrades.add(.double_jump); // mustn't become a way around the low ceiling
    player.x = 17 * tile;
    player.y = 35 * tile;
    player.on_ground = true;

    // Standing, he is stopped at its edge.
    testCrouchStep(&player, &tilemap, testMoveInput(1, false), 1);
    try std.testing.expect(player.x + config.PLAYER_WIDTH / 2 <= 20 * tile + 1);

    // Crouching, he goes under, slowly, even with run held.
    var crouch = testMoveInput(1, true);
    crouch.crouch_down = true;
    testCrouchStep(&player, &tilemap, crouch, 1);
    try std.testing.expect(player.crouching and player.on_ground);
    try std.testing.expect(player.spritePose() == .crouch_walk);
    try std.testing.expectEqual(config.PLAYER_CROUCH_SPEED, player.vx);
    try std.testing.expect(player.x > 21 * tile and player.x < 29 * tile);

    // Letting go, or jumping, leaves him down there.
    testCrouchStep(&player, &tilemap, testMoveInput(0, false), 0.5);
    try std.testing.expect(player.crouching);
    try std.testing.expect(player.spritePose() == .crouch);
    var jump = testMoveInput(0, false);
    jump.jump_pressed = true;
    jump.jump_down = true;
    testCrouchStep(&player, &tilemap, jump, 0.1);
    try std.testing.expect(player.crouching and player.on_ground and player.air_jump_ready);
    try std.testing.expectEqual(35 * tile, player.y);

    // He can still shuffle out the far side, and stands up there by himself.
    testCrouchStep(&player, &tilemap, testMoveInput(1, false), 2);
    try std.testing.expect(player.x > 31 * tile);
    try std.testing.expect(!player.crouching);
}

test "in the open, PM stands up to jump, and doesn't crouch in mid-air" {
    const tilemap = testLowCeiling();
    var player = Player.init();
    player.x = 100;
    player.y = 35 * config.TILE_SIZE;
    player.on_ground = true;
    var crouch = testMoveInput(0, false);
    crouch.crouch_down = true;
    testCrouchStep(&player, &tilemap, crouch, 0.2);
    try std.testing.expectEqual(config.PLAYER_CROUCH_HEIGHT, player.getRect().height);

    crouch.jump_pressed = true;
    crouch.jump_down = true;
    testCrouchStep(&player, &tilemap, crouch, 0.05);
    try std.testing.expect(!player.on_ground and player.vy < -300);
    try std.testing.expectEqual(config.PLAYER_HEIGHT, player.getRect().height);
    crouch.jump_pressed = false;
    testCrouchStep(&player, &tilemap, crouch, 0.2);
    try std.testing.expect(!player.crouching);
    testCrouchStep(&player, &tilemap, crouch, 1);
    try std.testing.expect(player.crouching and player.on_ground); // down again on landing
}

test "PM only looks up while standing still" {
    const tilemap = testLowCeiling();
    var player = Player.init();
    player.x = 100;
    player.y = 35 * config.TILE_SIZE;
    player.on_ground = true;
    var look = testMoveInput(0, false);
    look.look_up_down = true;
    testCrouchStep(&player, &tilemap, look, 0.2);
    try std.testing.expect(player.looking_up and player.spritePose() == .look_up);
    look.crouch_down = true;
    testCrouchStep(&player, &tilemap, look, 0.1);
    try std.testing.expect(!player.looking_up and player.spritePose() == .crouch);
    look.crouch_down = false;
    look.move_x = 1;
    testCrouchStep(&player, &tilemap, look, 0.1);
    try std.testing.expect(!player.looking_up and player.spritePose() == .walk);
}
