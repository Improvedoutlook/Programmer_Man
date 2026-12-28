//! Hazard module - Environmental dangers like falling sparks

const std = @import("std");
const rl = @import("raylib");
const config = @import("config.zig");
const Tilemap = @import("tilemap.zig").Tilemap;
const Player = @import("player.zig").Player;
const tile_sprite = @import("tile_sprite.zig");

const WIRE_WARNING: f32 = 0.35; // seconds a broken wire crackles before it drops a spark

pub const Spark = struct {
    x: f32,
    y: f32,
    vy: f32, // Vertical velocity (falling speed)
    active: bool,
    age: f32, // seconds since it fell, for the animation

    const Self = @This();
    const FALL_SPEED: f32 = 200.0; // Pixels per second
    const WIDTH: f32 = 4.0;
    const HEIGHT: f32 = 8.0;

    pub fn init(x: f32, y: f32) Self {
        return Self{
            .x = x,
            .y = y,
            .vy = FALL_SPEED,
            .active = true,
            .age = 0,
        };
    }

    pub fn update(self: *Self, dt: f32, level_pixel_height: f32) void {
        if (!self.active) return;

        // Fall downward
        self.y += self.vy * dt;

        self.age += dt;

        // Deactivate if below level bounds
        if (self.y > level_pixel_height) {
            self.active = false;
        }
    }

    pub fn getRect(self: *const Self) rl.Rectangle {
        return rl.Rectangle{
            .x = self.x - WIDTH / 2,
            .y = self.y - HEIGHT / 2,
            .width = WIDTH,
            .height = HEIGHT,
        };
    }

    /// Without a texture (it failed to load), sparks are plain boxes.
    pub fn render(self: *const Self, texture: ?rl.Texture2D) void {
        if (!self.active) return;

        const tex = texture orelse {
            rl.drawRectangleRec(self.getRect(), rl.Color{ .r = 255, .g = 180, .b = 0, .a = 255 });
            return;
        };
        const frame: u8 = @intFromFloat(@mod(self.age / 0.06, tile_sprite.SPARK_FRAMES));
        // It swells as it leaves the wire, or its tail would be drawn over the platform.
        const size = @min(0.3 + self.age / 0.12, 1.0);
        tile_sprite.drawSpark(tex, frame, self.x, self.y, size);
    }
};

pub const SparkManager = struct {
    pub const MAX_SPAWN_POINTS: usize = 32;

    pub const SpawnPoint = struct {
        x: f32,
        y: f32,
    };

    const Self = @This();

    sparks: [config.MAX_SPARKS]Spark,
    count: usize,
    spawn_timer: f32,
    spawn_interval: f32,
    spawn_cycle: usize, // Track which platform to spawn from next
    spawn_positions: [MAX_SPAWN_POINTS]SpawnPoint,
    spawn_point_count: usize,
    level_pixel_height: f32, // World height in pixels — used for spark deactivation

    pub fn init() Self {
        return Self{
            .sparks = undefined,
            .count = 0,
            .spawn_timer = 0,
            .spawn_interval = 0.5,
            .spawn_cycle = 0,
            .spawn_positions = undefined,
            .spawn_point_count = 0,
            .level_pixel_height = @floatFromInt(config.SCREEN_HEIGHT),
        };
    }

    /// Register a world-pixel position where sparks should rain from.
    pub fn addSpawnPoint(self: *Self, x: f32, y: f32) void {
        if (self.spawn_point_count < MAX_SPAWN_POINTS) {
            self.spawn_positions[self.spawn_point_count] = .{ .x = x, .y = y };
            self.spawn_point_count += 1;
        }
    }

    pub fn update(self: *Self, dt: f32) void {
        // Update existing sparks
        for (0..self.count) |i| {
            self.sparks[i].update(dt, self.level_pixel_height);
        }

        // Spawn new sparks periodically
        self.spawn_timer += dt;
        if (self.spawn_timer >= self.spawn_interval) {
            self.spawn_timer = 0;

            self.spawnNextSpark();
        }
    }

    fn spawnNextSpark(self: *Self) void {
        if (self.spawn_point_count == 0) return; // No spawn points configured

        if (self.count >= config.MAX_SPARKS) {
            // Reuse inactive spark slot
            for (0..self.count) |i| {
                if (!self.sparks[i].active) {
                    const spawn_point = self.spawn_positions[self.spawn_cycle];
                    self.sparks[i] = Spark.init(spawn_point.x, spawn_point.y);
                    self.spawn_cycle = (self.spawn_cycle + 1) % self.spawn_point_count;
                    return;
                }
            }
            return; // All slots full and active
        }

        const spawn_point = self.spawn_positions[self.spawn_cycle];
        self.sparks[self.count] = Spark.init(spawn_point.x, spawn_point.y);
        self.count += 1;
        self.spawn_cycle = (self.spawn_cycle + 1) % self.spawn_point_count;
    }

    pub fn checkPlayerCollision(self: *const Self, player: *Player) void {
        if (player.invincible_timer > 0) return;

        const player_rect = player.getRect();

        for (0..self.count) |i| {
            const spark = &self.sparks[i];
            if (!spark.active) continue;

            const spark_rect = spark.getRect();

            if (rl.checkCollisionRecs(player_rect, spark_rect)) {
                // Player hit by spark - takes damage
                player.hitFrom(spark_rect.x + spark_rect.width / 2);
                // We don't deactivate the spark - it continues falling
            }
        }
    }

    pub fn render(self: *const Self, texture: ?rl.Texture2D) void {
        if (texture) |tex| self.renderWires(tex);
        for (self.sparks[0..self.count]) |*spark| spark.render(texture);
    }

    /// The broken wires sparks fall from. The next one to drop a spark lights up first.
    fn renderWires(self: *const Self, texture: rl.Texture2D) void {
        const tile: f32 = @floatFromInt(config.TILE_SIZE);
        for (self.spawn_positions[0..self.spawn_point_count], 0..) |point, i| {
            const lit = i == self.spawn_cycle and self.spawn_timer > self.spawn_interval - WIRE_WARNING and
                @mod(self.spawn_timer, 0.1) < 0.07;
            // The wire hangs from the platform tile that the spawn point is under.
            const platform_y = (@floor(point.y / tile) - 1) * tile;
            tile_sprite.draw(texture, tile_sprite.Piece.wire(lit), point.x - tile / 2, platform_y, rl.Color.white);
        }
    }

    pub fn reset(self: *Self) void {
        self.count = 0;
        self.spawn_timer = 0;
        self.spawn_cycle = 0;
        self.spawn_point_count = 0;
        self.level_pixel_height = @floatFromInt(config.SCREEN_HEIGHT);
    }
};
