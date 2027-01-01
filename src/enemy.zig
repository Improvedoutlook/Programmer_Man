//! Enemy module - Bug enemies that patrol and can be stomped.
//!
//! Three species share this module:
//!   * `.bug`    — the classic red bug. One stomp, 100 points.
//!   * `.beetle` — the green armored beetle from the title art. Two stomps
//!                 (the first only cracks its shell), 200 points, and a per
//!                 instance behaviour picked in the level JSON: patrol, a
//!                 much higher jump than a red bug, or a charge.
//!   * `.heisenbug` - the purple one-eyed bug. One stomp, 300 points, but only
//!                 while PM isn't looking: facing it makes it phase out.

const std = @import("std");
const rl = @import("raylib");
const config = @import("config.zig");
const Tilemap = @import("tilemap.zig").Tilemap;
const AiType = @import("tilemap.zig").AiType;
const BugKind = @import("tilemap.zig").BugKind;
const Player = @import("player.zig").Player;
const audio = @import("audio.zig");
const bug_sprite = @import("bug_sprite.zig");

const DYING_TIME: f32 = 0.3; // seconds a squashed enemy stays on screen

pub const BugState = enum {
    walking,
    /// Beetle only: flipped onto its back after its armor cracks. It cannot
    /// hurt the player and cannot be stomped again until it rights itself.
    stunned,
    dying,
    /// Hurled off a hacked platform: flies up and away, harmless, then is gone.
    launched,
    dead,
};

/// What enemies know about PM: where his feet are and which way he is looking.
pub const Watcher = struct {
    x: f32,
    y: f32,
    height: f32 = config.PLAYER_HEIGHT,
    facing_right: bool = true,

    /// Far from every level, so nothing reacts to him.
    pub const nowhere = Watcher{ .x = -10000, .y = -10000 };

    pub fn of(player: *const Player) Watcher {
        return .{ .x = player.x, .y = player.y, .height = player.bodyHeight(), .facing_right = player.facing_right };
    }
};

/// Phases of the charger AI. A charger patrols until the player enters its
/// sight line, rears up as a visible warning, dashes, then recovers.
pub const ChargePhase = enum {
    idle,
    telegraph,
    charging,
    cooldown,
};

/// What a single stomp did to an enemy.
pub const StompResult = enum {
    /// Armor absorbed the blow — the enemy is stunned but still alive.
    cracked,
    /// The enemy was destroyed.
    destroyed,
};

pub const Bug = struct {
    x: f32,
    y: f32,
    vx: f32,
    vy: f32,
    walk_speed: f32,
    state: BugState,
    facing_right: bool,
    anim_frame: u8,
    anim_timer: f32,
    death_timer: f32, // seconds since it was destroyed or launched
    active: bool,
    ai: AiType,
    kind: BugKind,
    jump_timer: f32,
    on_ground: bool,
    /// Remaining stomps needed to destroy this enemy.
    hp: i32,
    /// Beetle whose shell has already been broken: faster, and visibly damaged.
    armor_cracked: bool,
    stun_timer: f32,
    hit_flash_timer: f32,
    charge_phase: ChargePhase,
    charge_timer: f32,
    /// Heisenbug only: 0 is solid, 1 is fully phased out.
    phase: f32,

    const Self = @This();

    pub fn init(tile_x: i32, tile_y: i32, facing_right: bool, walk_speed: f32, ai: AiType, kind: BugKind) Self {
        // Seed jump_timer with a pseudo-random offset based on spawn position
        const seed_val: f32 = @as(f32, @floatFromInt(@mod(tile_x * 7 + tile_y * 13, 100))) / 100.0;
        const interval_min = jumpIntervalMin(kind);
        const interval_max = jumpIntervalMax(kind);
        const initial_jump_timer = interval_min + seed_val * (interval_max - interval_min);
        return Self{
            .x = @as(f32, @floatFromInt(tile_x * config.TILE_SIZE)) + bugWidth(kind) / 2,
            // Feet rest on the bottom edge of the spawn tile regardless of how
            // tall the species is — a beetle is taller than a red bug.
            .y = @as(f32, @floatFromInt((tile_y + 1) * config.TILE_SIZE)),
            .vx = if (facing_right) walk_speed else -walk_speed,
            .vy = 0,
            .walk_speed = walk_speed,
            .state = .walking,
            .facing_right = facing_right,
            .anim_frame = 0,
            .anim_timer = 0,
            .death_timer = 0,
            .active = true,
            .ai = ai,
            .kind = kind,
            .jump_timer = initial_jump_timer,
            .on_ground = true,
            .hp = switch (kind) {
                .bug, .heisenbug => 1,
                .beetle => config.BEETLE_HITS_TO_KILL,
            },
            .armor_cracked = false,
            .stun_timer = 0,
            .hit_flash_timer = 0,
            .charge_phase = .idle,
            .charge_timer = 0,
            .phase = 0,
        };
    }

    // ------------------------------------------------------------------
    // Per-species constants
    // ------------------------------------------------------------------

    fn bugWidth(kind: BugKind) f32 {
        return switch (kind) {
            .bug => config.BUG_WIDTH,
            .beetle => config.BEETLE_WIDTH,
            .heisenbug => config.HEISENBUG_WIDTH,
        };
    }

    fn bugHeight(kind: BugKind) f32 {
        return switch (kind) {
            .bug => config.BUG_HEIGHT,
            .beetle => config.BEETLE_HEIGHT,
            .heisenbug => config.HEISENBUG_HEIGHT,
        };
    }

    fn jumpIntervalMin(kind: BugKind) f32 {
        return switch (kind) {
            .bug, .heisenbug => config.JUMPER_INTERVAL_MIN,
            .beetle => config.BEETLE_JUMP_INTERVAL_MIN,
        };
    }

    fn jumpIntervalMax(kind: BugKind) f32 {
        return switch (kind) {
            .bug, .heisenbug => config.JUMPER_INTERVAL_MAX,
            .beetle => config.BEETLE_JUMP_INTERVAL_MAX,
        };
    }

    fn jumpVelocity(self: *const Self) f32 {
        return switch (self.kind) {
            .bug, .heisenbug => config.JUMPER_JUMP_VELOCITY,
            .beetle => config.BEETLE_JUMP_VELOCITY,
        };
    }

    /// Walking speed before a level's own multiplier.
    pub fn baseSpeed(kind: BugKind) f32 {
        return switch (kind) {
            .bug => config.BUG_WALK_SPEED,
            .beetle => config.BEETLE_WALK_SPEED,
            .heisenbug => config.HEISENBUG_WALK_SPEED,
        };
    }

    pub fn width(self: *const Self) f32 {
        return bugWidth(self.kind);
    }

    pub fn height(self: *const Self) f32 {
        return bugHeight(self.kind);
    }

    /// Score awarded for destroying this enemy (before any power-stomp bonus).
    pub fn pointValue(self: *const Self) i32 {
        return switch (self.kind) {
            .bug => config.POINTS_PER_STOMP,
            .beetle => config.POINTS_PER_BEETLE,
            .heisenbug => config.POINTS_PER_HEISENBUG,
        };
    }

    /// Patrol speed for this frame. A beetle that has already lost its shell
    /// stops lumbering and moves noticeably faster.
    fn patrolSpeed(self: *const Self) f32 {
        if (self.armor_cracked) return self.walk_speed * config.BEETLE_CRACKED_SPEED_MULT;
        return self.walk_speed;
    }

    fn setSpeed(self: *Self, speed: f32) void {
        self.vx = if (self.facing_right) speed else -speed;
    }

    fn turnAround(self: *Self) void {
        self.facing_right = !self.facing_right;
        self.vx = -self.vx;
    }

    // ------------------------------------------------------------------
    // Update
    // ------------------------------------------------------------------

    pub fn update(self: *Self, dt: f32, tilemap: *const Tilemap, watcher: Watcher) void {
        if (!self.active) return;

        if (self.hit_flash_timer > 0) self.hit_flash_timer -= dt;

        switch (self.state) {
            .walking => self.updateWalking(dt, tilemap, watcher),
            .stunned => self.updateStunned(dt, tilemap),
            .dying => self.updateDying(dt),
            .launched => self.updateLaunched(dt),
            .dead => {},
        }

        // Treat bugs that fall out of the level as defeated so they cannot soft-lock progression.
        if (self.active and self.y > tilemap.getLevelPixelHeight() + @as(f32, @floatFromInt(config.TILE_SIZE * 2))) {
            self.state = .dead;
            self.active = false;
            self.vx = 0;
            self.vy = 0;
            return;
        }

        self.updateAnimation(dt);
    }

    /// Gravity, falling, and landing. Shared by the walking and stunned states
    /// so a beetle knocked onto its back mid-air still drops to the floor.
    fn applyGravity(self: *Self, dt: f32, tilemap: *const Tilemap) void {
        self.vy += config.PLAYER_GRAVITY * dt;
        if (self.vy > config.PLAYER_MAX_FALL_SPEED) self.vy = config.PLAYER_MAX_FALL_SPEED;

        const new_y = self.y + self.vy * dt;
        const half_width = self.width() / 2;
        const ground_hit = tilemap.checkCollision(
            self.x - half_width,
            new_y,
            self.width(),
            2,
        );
        if (self.vy >= 0 and ground_hit) {
            // Snap to top of tile
            const tile_y: i32 = @intFromFloat(@floor(new_y / @as(f32, @floatFromInt(config.TILE_SIZE))));
            self.y = @as(f32, @floatFromInt(tile_y * config.TILE_SIZE));
            self.vy = 0;
            self.on_ground = true;
        } else {
            self.y = new_y;
            self.on_ground = false;
        }
    }

    fn updateWalking(self: *Self, dt: f32, tilemap: *const Tilemap, watcher: Watcher) void {
        self.applyGravity(dt, tilemap);

        var stalking = false;
        if (self.kind == .heisenbug) {
            stalking = self.updateHeisenbug(dt, watcher);
        } else switch (self.ai) {
            // Jumper AI: attempt an intermittent jump when on ground
            .jumper => {
                self.setSpeed(self.patrolSpeed());
                self.attemptJump(dt, tilemap);
            },
            // Charger AI owns vx while winding up and dashing.
            .charger => self.updateCharge(dt, watcher.x, watcher.y),
            .walker => self.setSpeed(self.patrolSpeed()),
        }

        // Horizontal movement
        const new_x = self.x + self.vx * dt;
        const half_width = self.width() / 2;

        // Check for wall collision at new position
        const hit_wall = tilemap.checkCollision(
            new_x - half_width,
            self.y - self.height() + 2,
            self.width(),
            self.height() - 4,
        );

        // Check for edge (no ground ahead) - look further ahead. Use the facing
        // direction rather than the sign of vx: a charger stands still while it
        // rears up, and a zero vx must not be read as "looking left".
        const edge_check_dist: f32 = half_width + 4;
        const check_x = if (self.facing_right) new_x + edge_check_dist else new_x - edge_check_dist;
        const has_ground_ahead = tilemap.checkCollision(check_x, self.y + 2, 2, 2);

        // Prevent walking off the level bounds
        const level_pixel_w: f32 = tilemap.getLevelPixelWidth();
        const would_leave_left = (new_x - half_width) < 0.0;
        const would_leave_right = (new_x + half_width) > level_pixel_w;

        // Only check edge if on ground (airborne jumpers should keep moving).
        // A stationary enemy cannot walk into anything, so it never turns.
        const should_turn = self.vx != 0 and
            (hit_wall or (self.on_ground and !has_ground_ahead) or would_leave_left or would_leave_right);

        if (should_turn) {
            // A charge that runs into a wall or a ledge ends there — the beetle
            // slams to a stop and has to wind up again.
            if (self.charge_phase == .charging) self.endCharge();
            // A stalker waits at the edge instead, still facing PM.
            if (stalking) self.vx = 0 else self.turnAround();
        } else {
            // Move to new position
            self.x = new_x;
        }
    }

    /// Beetle on its back: it slides to a halt, then rights itself and resumes
    /// patrolling — faster now that its shell is gone.
    fn updateStunned(self: *Self, dt: f32, tilemap: *const Tilemap) void {
        self.applyGravity(dt, tilemap);
        self.vx = 0;

        self.stun_timer -= dt;
        if (self.stun_timer <= 0) {
            self.state = .walking;
            if (self.ai == .charger) {
                // Give the player a moment to escape before it can wind up again.
                self.charge_phase = .cooldown;
                self.charge_timer = config.CHARGE_COOLDOWN;
            }
            self.setSpeed(self.patrolSpeed());
        }
    }

    fn updateDying(self: *Self, dt: f32) void {
        self.death_timer += dt;
        if (self.death_timer >= DYING_TIME) {
            self.state = .dead;
            self.active = false;
        }
    }

    /// No gravity and no tile collision: nothing stops it on the way out.
    fn updateLaunched(self: *Self, dt: f32) void {
        self.x += self.vx * dt;
        self.y += self.vy * dt;
        self.death_timer += dt;
        if (self.death_timer >= config.HACK_LAUNCH_TIME) {
            self.state = .dead;
            self.active = false;
        }
    }

    // ------------------------------------------------------------------
    // Heisenbug
    // ------------------------------------------------------------------

    /// Phased out: PM and the bug pass right through each other.
    pub fn isPhased(self: *const Self) bool {
        return self.phase >= 0.5;
    }

    fn isObserved(self: *const Self, watcher: Watcher) bool {
        const dx = self.x - watcher.x;
        if (@abs(dx) > config.HEISENBUG_SIGHT_X or @abs(self.y - watcher.y) > config.HEISENBUG_SIGHT_Y) return false;
        return if (watcher.facing_right) dx > 0 else dx < 0;
    }

    fn touches(self: *const Self, watcher: Watcher) bool {
        return @abs(self.x - watcher.x) < (self.width() + config.PLAYER_WIDTH) / 2 and
            self.y - self.height() < watcher.y and watcher.y - watcher.height < self.y;
    }

    /// Phase in or out, and pick a speed. Returns whether it is creeping up on PM.
    fn updateHeisenbug(self: *Self, dt: f32, watcher: Watcher) bool {
        const step = dt / config.HEISENBUG_PHASE_TIME;
        if (self.isObserved(watcher)) {
            self.phase = @min(self.phase + step, 1);
        } else {
            const next = @max(self.phase - step, 0);
            // It can't turn solid inside PM: that would be a hit he had no way to avoid.
            if (!(self.isPhased() and next < 0.5 and self.touches(watcher))) self.phase = next;
        }
        if (self.phase > 0) {
            self.vx = 0;
            return false;
        }

        const dx = watcher.x - self.x;
        if (@abs(dx) > config.HEISENBUG_SIGHT_X or @abs(watcher.y - self.y) > config.HEISENBUG_STALK_VERTICAL) {
            self.setSpeed(self.walk_speed);
            return false;
        }
        // Right under PM it holds still, rather than turning back and forth.
        if (@abs(dx) > 4) self.facing_right = dx > 0;
        self.setSpeed(if (@abs(dx) > 4) self.walk_speed else 0);
        return true;
    }

    // ------------------------------------------------------------------
    // Charger AI
    // ------------------------------------------------------------------

    /// True when the player is close enough, on roughly the same floor, and in
    /// front of this enemy. No wall raycast — the range is short enough that a
    /// false positive through a thin wall reads as the beetle hearing you.
    fn playerInSights(self: *const Self, player_x: f32, player_y: f32) bool {
        const dx = player_x - self.x;
        if (@abs(dx) > config.CHARGE_DETECT_RANGE) return false;
        // Both y values are feet positions, so this keeps the check to enemies
        // and players standing on the same platform.
        if (@abs(player_y - self.y) > config.CHARGE_DETECT_VERTICAL) return false;
        return if (self.facing_right) dx > 0 else dx < 0;
    }

    fn playerBehind(self: *const Self, player_x: f32, player_y: f32) bool {
        const dx = player_x - self.x;
        if (@abs(dx) > config.CHARGE_DETECT_RANGE) return false;
        if (@abs(player_y - self.y) > config.CHARGE_DETECT_VERTICAL) return false;
        return if (self.facing_right) dx < 0 else dx > 0;
    }

    fn updateCharge(self: *Self, dt: f32, player_x: f32, player_y: f32) void {
        switch (self.charge_phase) {
            .idle => {
                self.setSpeed(self.patrolSpeed());
                if (!self.on_ground) return;
                if (self.playerInSights(player_x, player_y)) {
                    // Rear up in place — the player's window to get clear.
                    self.charge_phase = .telegraph;
                    self.charge_timer = config.CHARGE_TELEGRAPH_TIME;
                    self.vx = 0;
                } else if (self.playerBehind(player_x, player_y)) {
                    // Heard something behind it: spin round to look.
                    self.turnAround();
                }
            },
            .telegraph => {
                self.vx = 0;
                self.charge_timer -= dt;
                if (self.charge_timer <= 0) {
                    self.charge_phase = .charging;
                    self.charge_timer = config.CHARGE_DURATION;
                    self.setSpeed(self.patrolSpeed() * config.CHARGE_SPEED_MULT);
                }
            },
            .charging => {
                self.setSpeed(self.patrolSpeed() * config.CHARGE_SPEED_MULT);
                self.charge_timer -= dt;
                if (self.charge_timer <= 0) self.endCharge();
            },
            .cooldown => {
                self.setSpeed(self.patrolSpeed());
                self.charge_timer -= dt;
                if (self.charge_timer <= 0) self.charge_phase = .idle;
            },
        }
    }

    fn endCharge(self: *Self) void {
        self.charge_phase = .cooldown;
        self.charge_timer = config.CHARGE_COOLDOWN;
        self.setSpeed(self.patrolSpeed());
    }

    fn attemptJump(self: *Self, dt: f32, tilemap: *const Tilemap) void {
        self.jump_timer -= dt;
        if (self.on_ground and self.jump_timer <= 0) {
            // Predict landing X using a simple ballistic estimate and disallow jumps
            // that would land outside the level or in a column with no solid tiles.
            const g: f32 = config.PLAYER_GRAVITY;
            const vy0: f32 = self.jumpVelocity(); // negative (upwards)
            const total_air_time: f32 = (-2.0 * vy0) / g; // approximate time in air
            const predicted_x: f32 = self.x + self.vx * total_air_time;

            const tile_x: i32 = @intFromFloat(@floor(predicted_x / @as(f32, @floatFromInt(config.TILE_SIZE))));

            const interval_min = jumpIntervalMin(self.kind);
            const interval_max = jumpIntervalMax(self.kind);

            // If landing column is outside level bounds, abort jump and turn around
            if (tile_x < 0 or tile_x >= tilemap.level_width) {
                self.turnAround();
                self.jump_timer = interval_min;
                return;
            }

            // Check if there's any solid tile in the target column (so we don't jump into a void)
            var has_solid: bool = false;
            var yy: i32 = 0;
            while (yy < tilemap.level_height) : (yy += 1) {
                if (tilemap.isSolid(tile_x, yy)) {
                    has_solid = true;
                    break;
                }
            }

            if (!has_solid) {
                // No landing platform; abort jump and reverse direction to avoid falling off
                self.turnAround();
                self.jump_timer = interval_min;
                return;
            }

            // Safe to jump
            self.vy = vy0;
            self.on_ground = false;

            // Reset timer using a simple deterministic pseudo-random based on position
            const px: i32 = @intFromFloat(self.x);
            const py: i32 = @intFromFloat(self.y);
            const hash: f32 = @as(f32, @floatFromInt(@mod(px * 31 + py * 17, 100))) / 100.0;
            self.jump_timer = interval_min + hash * (interval_max - interval_min);
        }
    }

    fn updateAnimation(self: *Self, dt: f32) void {
        // anim_timer is the fraction of the current tick that has gone by. Walking legs
        // keep step with the ground covered; the rest runs on the clock.
        self.anim_timer += switch (self.state) {
            .walking => if (self.charge_phase == .telegraph)
                dt / 0.05
            else if (self.charge_phase == .charging)
                @abs(self.vx) * dt / config.BUG_CHARGE_FRAME_DISTANCE
            else
                @abs(self.vx) * dt / config.BUG_WALK_FRAME_DISTANCE,
            else => dt / 0.08,
        };
        while (self.anim_timer >= 1) {
            self.anim_timer -= 1;
            self.anim_frame = (self.anim_frame + 1) % bug_sprite.TICKS;
        }
    }

    /// Apply one stomp of damage. `power` marks a high-speed power stomp, which
    /// shatters beetle armor outright instead of merely cracking it, and skips
    /// the normal squish SFX because the caller plays its own stronger POW.
    ///
    /// Returns whether the enemy died or only lost its shell.
    pub fn stomp(self: *Self, power: bool) StompResult {
        // A power stomp always finishes the job, however much armor is left.
        self.hp -= if (power) self.hp else 1;

        if (self.hp > 0) {
            // Shell cracked: the beetle flips onto its back, helpless for a
            // moment, then rights itself and comes back faster.
            self.state = .stunned;
            self.stun_timer = config.BEETLE_STUN_DURATION;
            self.hit_flash_timer = config.BEETLE_HIT_FLASH_TIME;
            self.armor_cracked = true;
            self.charge_phase = .idle;
            self.charge_timer = 0;
            self.vx = 0;
            audio.playSfx(.Stomp, config.SFX_VOLUME);
            return .cracked;
        }

        self.state = .dying;
        self.phase = 0;
        self.death_timer = 0;
        self.vx = 0;
        self.vy = 0;
        if (!power) {
            // Play stomp sound effect (bug squish)
            audio.playSfx(.Stomp, config.SFX_VOLUME);
        }
        return .destroyed;
    }

    /// Hurl this enemy off the screen, whatever armor it has left. `drift` is its
    /// sideways speed.
    pub fn launch(self: *Self, drift: f32) void {
        self.hp = 0;
        self.state = .launched;
        self.phase = 0;
        self.death_timer = 0;
        self.on_ground = false;
        self.vx = drift;
        self.vy = -config.HACK_LAUNCH_SPEED;
    }

    pub fn getRect(self: *const Self) rl.Rectangle {
        return rl.Rectangle{
            .x = self.x - self.width() / 2,
            .y = self.y - self.height(),
            .width = self.width(),
            .height = self.height(),
        };
    }

    fn spritePose(self: *const Self) bug_sprite.Pose {
        const tick = self.anim_frame;
        const cracked = self.armor_cracked;
        return switch (self.kind) {
            .heisenbug => switch (self.state) {
                .dying, .dead => .heisenbug_squashed,
                .launched => .heisenbug_airborne,
                .walking, .stunned => if (self.on_ground) .{ .heisenbug_walk = tick } else .heisenbug_airborne,
            },
            .bug => switch (self.state) {
                .dying, .dead => .bug_squashed,
                .launched => .bug_airborne,
                .walking, .stunned => if (self.on_ground) .{ .bug_walk = tick } else .bug_airborne,
            },
            .beetle => switch (self.state) {
                .dying, .dead => .beetle_squashed,
                .stunned => .{ .beetle_flipped = .{ .tick = tick, .flash = self.hit_flash_timer > 0 } },
                .launched => .{ .beetle_airborne = .{ .cracked = cracked } },
                .walking => switch (self.charge_phase) {
                    .telegraph => .{ .beetle_rearing = .{ .cracked = cracked } },
                    .charging => .{ .beetle_charge = .{ .tick = tick, .cracked = cracked } },
                    .idle, .cooldown => if (self.on_ground)
                        .{ .beetle_walk = .{ .tick = tick, .cracked = cracked } }
                    else
                        .{ .beetle_airborne = .{ .cracked = cracked } },
                },
            },
        };
    }

    /// Without a texture (it failed to load), enemies are plain boxes.
    pub fn render(self: *const Self, texture: ?rl.Texture2D) void {
        if (!self.active) return;
        const tex = texture orelse {
            rl.drawRectangleRec(self.getRect(), switch (self.kind) {
                .bug => config.BUG_COLOR,
                .beetle => config.BEETLE_COLOR,
                .heisenbug => config.HEISENBUG_COLOR,
            });
            return;
        };
        if (self.state == .launched) return self.renderLaunched(tex);
        if (self.charge_phase == .charging) self.renderSpeedStreaks();

        var feet = rl.Vector2{ .x = self.x, .y = self.y };
        // A rearing charger shudders in place, to warn that a dash is coming.
        if (self.charge_phase == .telegraph and self.anim_frame % 2 == 1) feet.x += 1;

        var tint = rl.Color.white;
        if (self.state == .dying) { // fade out over the second half
            const left = std.math.clamp(2.0 * (1.0 - self.death_timer / DYING_TIME), 0.0, 1.0);
            tint.a = @intFromFloat(255.0 * left);
        } else if (self.phase > 0) {
            // Two faint copies drifting apart: it is in both places at once.
            tint.a = @intFromFloat(255.0 + (config.HEISENBUG_GHOST_ALPHA - 255.0) * self.phase);
            const time: f32 = @floatCast(rl.getTime());
            const drift = self.phase * (3.0 + 2.0 * @sin(time * 7.0));
            bug_sprite.draw(tex, self.spritePose(), .{ .x = feet.x - drift, .y = feet.y }, self.facing_right, tint);
            feet.x += drift;
        }
        bug_sprite.draw(tex, self.spritePose(), feet, self.facing_right, tint);
    }

    /// Streaks trailing a dashing beetle.
    fn renderSpeedStreaks(self: *const Self) void {
        const back: f32 = if (self.facing_right) -1 else 1;
        for (0..3) |i| {
            const n: f32 = @floatFromInt(i);
            const near = self.x + back * (18.0 + 3.0 * n);
            const y = self.y - self.height() + 3.0 + n * 5.0;
            rl.drawLineEx(.{ .x = near, .y = y }, .{ .x = near + back * 9.0, .y = y }, 1.4, rl.Color{ .r = 200, .g = 255, .b = 190, .a = 150 });
        }
    }

    /// Tumbling and shrinking into the distance, trailing sparks.
    fn renderLaunched(self: *const Self, texture: rl.Texture2D) void {
        const progress = @min(self.death_timer / config.HACK_LAUNCH_TIME, 1.0);
        const cx = self.x;
        const cy = self.y - self.height() / 2;

        // Sparks strung out along the path it has already flown, fading with distance.
        var i: i32 = 1;
        while (i <= 6) : (i += 1) {
            const n: f32 = @floatFromInt(i);
            const age = n * 0.02;
            if (age > self.death_timer) break;
            const jitter = @sin(self.death_timer * 40.0 + n * 2.3) * 4.0;
            const size = 5.0 - n * 0.6;
            rl.drawRectangleRec(.{
                .x = cx - self.vx * age + jitter - size / 2,
                .y = cy - self.vy * age - size / 2,
                .width = size,
                .height = size,
            }, rl.Color{ .r = 255, .g = 225, .b = 120, .a = @intFromFloat(255.0 - n * 35.0) });
        }

        const spin = std.math.radiansToDegrees(self.death_timer * @as(f32, if (self.vx < 0) -22.0 else 22.0));
        bug_sprite.drawTumbling(texture, self.spritePose(), .{ .x = cx, .y = cy }, self.height(), spin, 1.0 - 0.7 * progress);
    }
};

pub const BugManager = struct {
    bugs: [config.MAX_BUGS]Bug,
    count: usize,

    const Self = @This();

    pub fn init() Self {
        return Self{
            .bugs = undefined,
            .count = 0,
        };
    }

    pub fn spawn(self: *Self, tile_x: i32, tile_y: i32, facing_right: bool, walk_speed: f32, ai: AiType, kind: BugKind) void {
        if (self.count >= config.MAX_BUGS) return;

        self.bugs[self.count] = Bug.init(tile_x, tile_y, facing_right, walk_speed, ai, kind);
        self.count += 1;
    }

    pub fn update(self: *Self, dt: f32, tilemap: *const Tilemap, watcher: Watcher) void {
        for (0..self.count) |i| {
            self.bugs[i].update(dt, tilemap, watcher);
        }
    }

    /// The Force Stomp shock wave, spreading along the ground from PM's feet. It hits like
    /// an ordinary stomp, but phasing out is no defense. Returns the points scored.
    pub fn shockwave(self: *Self, x: f32, y: f32) i32 {
        var points: i32 = 0;
        for (self.bugs[0..self.count]) |*bug| {
            if (!bug.active or bug.state != .walking) continue;
            if (@abs(bug.x - x) > config.SHOCKWAVE_RANGE or @abs(bug.y - y) > config.SHOCKWAVE_HEIGHT) continue;
            if (bug.stomp(false) == .destroyed) points += bug.pointValue();
        }
        return points;
    }

    /// Resolve player/bug overlaps for this frame. Returns true if the player
    /// pulled off a *power stomp* (smashing a bug while falling fast, e.g. from a
    /// big jump off a high platform) so the caller can trigger a screen shake.
    /// Invincibility only blocks damage (see takeDamage): PM can still stomp.
    pub fn checkPlayerCollision(self: *Self, player: *Player, dt: f32) bool {
        var power_stomped = false;
        var any_stomp = false;
        var hit_x: ?f32 = null; // where the bug that hurts PM is
        const player_rect = player.getRect();

        // Snapshot the fall velocity and foot position once, before resolving any
        // bug. player.bounce() flips vy upward, so if we read player.vy inside the
        // loop, a second bug clustered at the same spot would see the post-bounce
        // (upward) velocity and misread the stomp as a side hit — squashing one bug
        // but taking damage from its neighbour. Deciding every bug against the
        // start-of-frame descent keeps a multi-bug stomp a clean multi-stomp.
        const fall_vy = player.vy;
        const player_bottom = player_rect.y + player_rect.height;
        // Swept check: at high fall speeds the player can move further than the
        // stomp window in a single frame, tunnelling past the bug's top so a stomp
        // reads as a side hit. Reconstruct the previous foot position and treat it
        // as a stomp if the feet were above the bug before this frame's descent,
        // not only if they land in the window.
        const prev_bottom = player_bottom - fall_vy * dt;

        for (0..self.count) |i| {
            var bug = &self.bugs[i];
            // A stunned beetle is inert: it cannot be re-stomped while on its
            // back and it cannot hurt the player either.
            if (!bug.active or bug.state != .walking or bug.isPhased()) continue;

            const bug_rect = bug.getRect();
            if (!rl.checkCollisionRecs(player_rect, bug_rect)) continue;

            // Check if player is stomping (falling and hitting from above).
            const bug_top = bug_rect.y;
            const is_stomping = fall_vy > 0 and
                (player_bottom <= bug_top + 8 or prev_bottom <= bug_top + 8);

            if (is_stomping) {
                // A power stomp lands at high fall speed — the reward for a
                // well-timed big jump. It plays a stronger POW, awards double
                // points, shatters beetle armor in one blow, and signals the
                // caller to shake the screen.
                const is_power = fall_vy >= config.POWER_STOMP_MIN_FALL_SPEED;

                if (is_power) {
                    audio.playPowStomp(config.POWER_STOMP_VOLUME);
                } else {
                    // Normal stomp: play pounce sound (impact before bounce).
                    audio.playSfx(.Pounce, config.SFX_VOLUME * 0.8);
                }

                switch (bug.stomp(is_power)) {
                    .destroyed => {
                        const points = bug.pointValue() *
                            @as(i32, if (is_power) config.POWER_STOMP_MULTIPLIER else 1);
                        player.addScore(points);
                        if (is_power) power_stomped = true;
                    },
                    // Cracking a shell scores nothing — the points ride on
                    // finishing the beetle off.
                    .cracked => {},
                }
                any_stomp = true;
            } else {
                hit_x = bug.x;
            }
        }

        // Apply the frame's outcome once, after every overlapping bug is resolved.
        // A single bounce covers a multi-bug stomp, and landing on top of any bug
        // this frame shields the player from a same-frame side hit by another bug
        // clustered at the same spot — you get every kill instead of a stray point
        // of damage.
        if (any_stomp) {
            player.bounce();
        } else if (hit_x) |x| {
            player.hitFrom(x);
        }

        return power_stomped;
    }

    pub fn render(self: *const Self, texture: ?rl.Texture2D) void {
        for (0..self.count) |i| {
            self.bugs[i].render(texture);
        }
    }

    pub fn reset(self: *Self) void {
        self.count = 0;
    }

    pub fn getActiveCount(self: *const Self) usize {
        var count: usize = 0;
        for (0..self.count) |i| {
            if (self.bugs[i].active) count += 1;
        }
        return count;
    }
};

test "a launched enemy flies off, hurts nobody, and counts until it is gone" {
    var tilemap = Tilemap.initDefault();
    for (0..config.TILES_X) |x| tilemap.setTile(@intCast(x), 5, .solid); // a ceiling in its way
    var bugs = BugManager.init();
    bugs.spawn(10, 20, true, config.BEETLE_WALK_SPEED, .walker, .beetle);
    const beetle = &bugs.bugs[0];
    const start_y = beetle.y;
    beetle.launch(50);

    // PM dropping onto it does nothing to either of them.
    var player = Player.init();
    player.x = beetle.x;
    player.y = beetle.y;
    player.vy = 100;
    const dt: f32 = 1.0 / 60.0;
    try std.testing.expect(!bugs.checkPlayerCollision(&player, dt));
    try std.testing.expectEqual(config.BASE_HEALTH, player.health);
    try std.testing.expectEqual(@as(f32, 100), player.vy);

    var elapsed: f32 = 0;
    while (elapsed < config.HACK_LAUNCH_TIME - 0.1) : (elapsed += dt) bugs.update(dt, &tilemap, Watcher.nowhere);
    try std.testing.expectEqual(@as(usize, 1), bugs.getActiveCount());
    try std.testing.expect(beetle.y < start_y - 900);
    try std.testing.expect(beetle.x > player.x);

    while (elapsed < config.HACK_LAUNCH_TIME + 0.1) : (elapsed += dt) bugs.update(dt, &tilemap, Watcher.nowhere);
    try std.testing.expectEqual(@as(usize, 0), bugs.getActiveCount());
}

test "PM can stomp while invincible, and touching a bug's side still doesn't hurt him" {
    const dt: f32 = 1.0 / 60.0;
    var bugs = BugManager.init();
    bugs.spawn(10, 20, true, config.BUG_WALK_SPEED, .walker, .bug);
    const bug = &bugs.bugs[0];
    var player = Player.init();
    player.takeDamage();
    const health = player.health;
    try std.testing.expect(player.invincible_timer > 0);

    // Walking into it.
    player.x = bug.x;
    player.y = bug.y;
    player.vy = 0;
    _ = bugs.checkPlayerCollision(&player, dt);
    try std.testing.expectEqual(health, player.health);
    try std.testing.expect(bug.state == .walking);

    // Dropping onto it.
    player.y = bug.getRect().y + 2;
    player.vy = 200;
    _ = bugs.checkPlayerCollision(&player, dt);
    try std.testing.expect(bug.state == .dying);
    try std.testing.expect(player.vy < 0); // bounced
    try std.testing.expectEqual(config.POINTS_PER_STOMP, player.score);
    try std.testing.expectEqual(health, player.health);

    // Once it wears off, the side of a bug hurts again.
    bugs.spawn(20, 20, true, config.BUG_WALK_SPEED, .walker, .bug);
    player.x = bugs.bugs[1].x;
    player.y = bugs.bugs[1].y;
    player.vy = 0;
    player.invincible_timer = 0;
    _ = bugs.checkPlayerCollision(&player, dt);
    try std.testing.expectEqual(health - 1, player.health);
}

test "being knocked back never stomps the enemy that did it" {
    const dt: f32 = 1.0 / 60.0;
    for ([_]BugKind{ .bug, .beetle }) |kind| {
        // Whichever way PM is holding, on level ground.
        for ([_]f32{ -1, 0, 1 }) |hold| {
            var tilemap = Tilemap.initDefault();
            for (0..config.TILES_X) |x| tilemap.setTile(@intCast(x), 20, .solid);
            var bugs = BugManager.init();
            bugs.spawn(20, 20, false, config.BUG_WALK_SPEED, .walker, kind);
            const bug = &bugs.bugs[0];
            bug.y = 20 * config.TILE_SIZE;

            var player = Player.init();
            player.x = bug.x - 15;
            player.y = bug.y;
            player.on_ground = true;
            player.move_input = hold;
            var hopped = false;
            for (0..60) |_| {
                player.update(dt, &tilemap);
                bugs.update(dt, &tilemap, Watcher.of(&player));
                _ = bugs.checkPlayerCollision(&player, dt);
                if (player.vy < -50) hopped = true;
                try std.testing.expect(bug.state == .walking);
            }
            try std.testing.expect(hopped);
            try std.testing.expect(player.on_ground);
            try std.testing.expectEqual(config.BASE_HEALTH - 1, player.health);
        }
    }
}

test "each beetle warning has its own look" {
    var beetle = Bug.init(10, 20, true, config.BEETLE_WALK_SPEED, .charger, .beetle);
    try std.testing.expect(!beetle.spritePose().beetle_walk.cracked);
    beetle.charge_phase = .telegraph;
    try std.testing.expect(beetle.spritePose() == .beetle_rearing);
    beetle.charge_phase = .charging;
    try std.testing.expect(beetle.spritePose() == .beetle_charge);

    _ = beetle.stomp(false);
    try std.testing.expect(beetle.spritePose().beetle_flipped.flash);
    beetle.state = .walking;
    try std.testing.expect(beetle.spritePose().beetle_walk.cracked);
    _ = beetle.stomp(false);
    try std.testing.expect(beetle.spritePose() == .beetle_squashed);
}

/// A heisenbug on a long floor, and PM standing `offset` pixels to its right.
const HeisenScene = struct {
    tilemap: Tilemap,
    bugs: BugManager,
    player: Player,

    const dt: f32 = 1.0 / 60.0;

    fn init(offset: f32) HeisenScene {
        var scene = HeisenScene{ .tilemap = Tilemap.initDefault(), .bugs = BugManager.init(), .player = Player.init() };
        for (0..config.TILES_X) |x| scene.tilemap.setTile(@intCast(x), 21, .solid);
        scene.bugs.spawn(20, 20, true, config.HEISENBUG_WALK_SPEED, .walker, .heisenbug);
        scene.player.x = scene.bugs.bugs[0].x + offset;
        scene.player.y = 21 * config.TILE_SIZE;
        return scene;
    }

    fn wait(self: *HeisenScene, seconds: f32) void {
        var elapsed: f32 = 0;
        while (elapsed < seconds) : (elapsed += dt) {
            self.bugs.update(dt, &self.tilemap, Watcher.of(&self.player));
            _ = self.bugs.checkPlayerCollision(&self.player, dt);
        }
    }
};

test "a heisenbug freezes and phases out while PM faces it, and stalks him when he doesn't" {
    var scene = HeisenScene.init(120);
    const bug = &scene.bugs.bugs[0];

    scene.player.facing_right = false;
    scene.wait(0.5);
    const frozen_at = bug.x;
    try std.testing.expect(bug.isPhased());
    scene.wait(1);
    try std.testing.expectEqual(frozen_at, bug.x);

    // Dropping onto it does nothing while it is phased out.
    scene.player.x = bug.x + 1;
    scene.player.y = bug.getRect().y + 2;
    scene.player.vy = 200;
    _ = scene.bugs.checkPlayerCollision(&scene.player, HeisenScene.dt);
    try std.testing.expect(bug.state == .walking);

    // Back turned, it creeps up and bites.
    scene = HeisenScene.init(120);
    scene.player.facing_right = true;
    scene.wait(1);
    try std.testing.expect(!bug.isPhased());
    try std.testing.expect(bug.x > frozen_at + 40);
    scene.wait(2);
    try std.testing.expectEqual(config.BASE_HEALTH - 1, scene.player.health);
}

test "a heisenbug can be stomped by a PM who looks away, and never turns solid inside him" {
    var scene = HeisenScene.init(5);
    const bug = &scene.bugs.bugs[0];
    bug.phase = 1;
    scene.player.facing_right = false;
    scene.wait(0.5);
    scene.player.facing_right = true; // turns around while standing in it
    scene.wait(2);
    try std.testing.expect(bug.isPhased());
    try std.testing.expectEqual(config.BASE_HEALTH, scene.player.health);

    scene.player.x = bug.x + 60; // steps clear, back still turned
    scene.wait(0.3);
    try std.testing.expect(!bug.isPhased());
    scene.player.x = bug.x + 8;
    scene.player.y = bug.getRect().y + 2;
    scene.player.vy = 200;
    _ = scene.bugs.checkPlayerCollision(&scene.player, HeisenScene.dt);
    try std.testing.expect(bug.state == .dying);
    try std.testing.expectEqual(config.POINTS_PER_HEISENBUG, scene.player.score);
}

test "a stalking heisenbug stops at a ledge" {
    var scene = HeisenScene.init(200);
    for (26..config.TILES_X) |x| scene.tilemap.setTile(@intCast(x), 21, .empty);
    scene.wait(6);
    const bug = &scene.bugs.bugs[0];
    try std.testing.expect(bug.on_ground);
    try std.testing.expect(bug.facing_right);
    try std.testing.expect(bug.x > 24 * config.TILE_SIZE and bug.x < 26 * config.TILE_SIZE);
}

test "a shock wave hits every kind of bug on the same floor and nothing else" {
    var bugs = BugManager.init();
    bugs.spawn(18, 20, true, 0, .walker, .bug);
    bugs.spawn(22, 20, true, 0, .walker, .heisenbug);
    bugs.spawn(23, 20, true, 0, .walker, .beetle);
    bugs.spawn(20, 17, true, 0, .walker, .bug); // a platform above
    bugs.spawn(30, 20, true, 0, .walker, .bug); // out of range
    bugs.bugs[1].phase = 1; // no defense

    const points = config.POINTS_PER_STOMP + config.POINTS_PER_HEISENBUG;
    try std.testing.expectEqual(points, bugs.shockwave(20 * 16, 21 * 16));
    try std.testing.expect(bugs.bugs[2].state == .stunned);
    try std.testing.expect(bugs.bugs[3].state == .walking);
    try std.testing.expect(bugs.bugs[4].state == .walking);

    bugs.bugs[2].state = .walking; // back up, with its shell cracked
    try std.testing.expectEqual(config.POINTS_PER_BEETLE, bugs.shockwave(20 * 16, 21 * 16));
}
