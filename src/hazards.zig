//! Hazard module - Environmental dangers: falling sparks, and hot spots that pop

const std = @import("std");
const rl = @import("raylib");
const config = @import("config.zig");
const Tilemap = @import("tilemap.zig").Tilemap;
const Player = @import("player.zig").Player;
const tile_sprite = @import("tile_sprite.zig");
const PopSpawn = @import("tilemap.zig").PopSpawn;
const MAX_POPS = @import("tilemap.zig").MAX_POPS;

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

/// A spot on a platform that the bugs have worn through. It bursts upward over and over,
/// always at the same beat, so PM can wait for it and go past in between.
pub const HotSpot = struct {
    x: f32, // its middle
    y: f32, // the top of the platform
    timer: f32, // seconds into its cycle

    const Self = @This();
    const BURST_START = config.POP_QUIET_TIME + config.POP_WARNING_TIME;
    pub const PERIOD = BURST_START + config.POP_BURST_TIME;

    pub const Stage = enum { quiet, warning, burst };

    pub fn init(spawn: PopSpawn) Self {
        const tile: f32 = @floatFromInt(config.TILE_SIZE);
        return .{
            .x = (@as(f32, @floatFromInt(spawn.tile_x)) + 0.5) * tile,
            .y = @as(f32, @floatFromInt(spawn.tile_y + 1)) * tile,
            .timer = @mod(spawn.phase, 1.0) * PERIOD,
        };
    }

    pub fn stage(self: *const Self) Stage {
        if (self.timer < config.POP_QUIET_TIME) return .quiet;
        return if (self.timer < BURST_START) .warning else .burst;
    }

    /// Returns whether it burst just now. A calm spot finishes what it started, then stays quiet.
    fn update(self: *Self, dt: f32, calm: bool) bool {
        const before = self.stage();
        if (calm and before == .quiet) return false;
        self.timer = @mod(self.timer + dt, PERIOD);
        return before != .burst and self.stage() == .burst;
    }

    /// The part that hurts, while it is bursting.
    pub fn getRect(self: *const Self) rl.Rectangle {
        return .{
            .x = self.x - config.POP_WIDTH / 2,
            .y = self.y - config.POP_HEIGHT,
            .width = config.POP_WIDTH,
            .height = config.POP_HEIGHT,
        };
    }

    fn box(x: f32, y: f32, width: f32, height: f32, color: rl.Color) void {
        rl.drawRectangleRec(.{ .x = x, .y = y, .width = width, .height = height }, color);
    }

    fn render(self: *const Self, calm: bool) void {
        const x = self.x;
        const y = self.y;
        const cold = calm and self.stage() == .quiet;

        // Scorched platform, with cracks that glow while it still works.
        box(x - 9, y, 18, 4, .{ .r = 24, .g = 16, .b = 16, .a = 255 });
        const ember = if (cold) rl.Color{ .r = 70, .g = 60, .b = 60, .a = 255 } else rl.Color{ .r = 225, .g = 70, .b = 30, .a = 255 };
        box(x - 6, y + 1, 4, 1, ember);
        box(x - 2, y, 3, 2, ember);
        box(x + 2, y + 2, 5, 1, ember);

        switch (self.stage()) {
            .quiet => {},
            .warning => {
                const progress = (self.timer - config.POP_QUIET_TIME) / config.POP_WARNING_TIME;
                const flicker: f32 = if (@mod(self.timer, 0.12) < 0.07) 1 else 0.45;
                for ([_]f32{ 14, 9, 5 }) |radius| {
                    rl.drawCircleV(.{ .x = x, .y = y }, radius * (0.4 + 0.6 * progress), .{ .r = 255, .g = 120, .b = 40, .a = @intFromFloat(80.0 * flicker) });
                }
                box(x - 6, y - 1, 12, 3, .{ .r = 255, .g = 225, .b = 120, .a = @intFromFloat((80.0 + 175.0 * progress) * flicker) });
                // Flecks hopping off it, higher as it builds up.
                for (0..4) |i| {
                    const n: f32 = @floatFromInt(i);
                    const up = @mod(self.timer * 3.0 + n * 0.29, 1.0);
                    const height = (6.0 + 12.0 * progress) * 4.0 * up * (1.0 - up);
                    box(x + (n - 1.5) * 4.0 - 1, y - height - 2, 2, 2, .{ .r = 255, .g = 210, .b = 90, .a = 255 });
                }
            },
            .burst => {
                const progress = (self.timer - BURST_START) / config.POP_BURST_TIME;
                const alpha: f32 = 255.0 * (1.0 - 0.55 * progress);
                rl.drawCircleV(.{ .x = x, .y = y - 12 }, 24, .{ .r = 255, .g = 130, .b = 40, .a = @intFromFloat(alpha * 0.22) });

                // A jagged bolt, redrawn a little differently every few frames.
                const beat: i32 = @intFromFloat(self.timer / 0.05);
                const layers = [_]struct { width: f32, color: rl.Color }{
                    .{ .width = 14, .color = .{ .r = 235, .g = 80, .b = 25, .a = 255 } },
                    .{ .width = 8, .color = .{ .r = 255, .g = 180, .b = 50, .a = 255 } },
                    .{ .width = 3, .color = .{ .r = 255, .g = 250, .b = 215, .a = 255 } },
                };
                const steps = 5;
                const step = config.POP_HEIGHT / steps;
                for (layers) |layer| {
                    for (0..steps) |i| {
                        const n: i32 = @intCast(i);
                        const noise = tile_sprite.varietyAt(beat, n + @as(i32, @intFromFloat(x))) % 5;
                        const lean = if (i == 0) 0 else @as(f32, @floatFromInt(noise)) - 2.0;
                        const width = layer.width * (1.0 - @as(f32, @floatFromInt(i)) * 0.13);
                        box(x + lean - width / 2, y - step * @as(f32, @floatFromInt(i + 1)), width, step, withAlpha(layer.color, alpha));
                    }
                }

                // Sparks thrown out to both sides.
                for (0..8) |i| {
                    const side = @as(f32, @floatFromInt(i)) / 7.0 * 2.0 - 1.0; // -1 to 1
                    const height = 46.0 * progress * (1.35 - progress) * (1.4 - @abs(side));
                    box(x + side * 30.0 * progress - 1.5, y - 10 - height, 3, 3, withAlpha(.{ .r = 255, .g = 215, .b = 95, .a = 255 }, alpha));
                }
            },
        }
    }

    fn withAlpha(color: rl.Color, alpha: f32) rl.Color {
        return .{ .r = color.r, .g = color.g, .b = color.b, .a = @intFromFloat(alpha) };
    }
};

pub const HotSpotManager = struct {
    spots: [MAX_POPS]HotSpot = undefined,
    count: usize = 0,
    calm: bool = false,

    const Self = @This();

    pub fn reset(self: *Self) void {
        self.* = .{};
    }

    pub fn spawn(self: *Self, sp: PopSpawn) void {
        if (self.count >= MAX_POPS) return;
        self.spots[self.count] = HotSpot.init(sp);
        self.count += 1;
    }

    /// Bugs cause the damage, so with `calm` (none left) the spots die down. Returns
    /// whether one burst just now within `view`.
    pub fn update(self: *Self, dt: f32, calm: bool, view: rl.Rectangle) bool {
        self.calm = calm;
        var popped = false;
        for (self.spots[0..self.count]) |*spot| {
            if (spot.update(dt, calm) and rl.checkCollisionPointRec(.{ .x = spot.x, .y = spot.y }, view)) popped = true;
        }
        return popped;
    }

    pub fn checkPlayerCollision(self: *const Self, player: *Player) void {
        for (self.spots[0..self.count]) |*spot| {
            if (player.invincible_timer > 0) return;
            if (spot.stage() == .burst and rl.checkCollisionRecs(player.getRect(), spot.getRect())) player.hitFrom(spot.x);
        }
    }

    pub fn render(self: *const Self) void {
        for (self.spots[0..self.count]) |*spot| spot.render(self.calm);
    }
};

test "a hot spot hurts only while it bursts, on a steady beat, until the bugs are gone" {
    const dt: f32 = 1.0 / 60.0;
    const everywhere = rl.Rectangle{ .x = -10000, .y = -10000, .width = 20000, .height = 20000 };
    var spots = HotSpotManager{};
    spots.spawn(.{ .tile_x = 10, .tile_y = 20, .phase = 0 });
    const spot = &spots.spots[0];

    var player = Player.init();
    player.x = spot.x;
    player.y = spot.y;
    var pops: u32 = 0;
    const cycles = 3;
    const frames: usize = @intFromFloat(@round(cycles * HotSpot.PERIOD / dt));
    for (0..frames) |_| {
        if (spots.update(dt, false, everywhere)) pops += 1;
        player.health = config.BASE_HEALTH;
        player.invincible_timer = 0;
        spots.checkPlayerCollision(&player);
        try std.testing.expectEqual(spot.stage() == .burst, player.health < config.BASE_HEALTH);
    }
    try std.testing.expectEqual(cycles, pops);

    // Jumping over a burst clears it.
    while (spot.stage() != .burst) _ = spots.update(dt, false, everywhere);
    player.health = config.BASE_HEALTH;
    player.y = spot.y - config.POP_HEIGHT - 1;
    spots.checkPlayerCollision(&player);
    try std.testing.expectEqual(config.BASE_HEALTH, player.health);

    // Out of view, it makes no sound.
    try std.testing.expect(!spots.update(HotSpot.PERIOD, false, .{ .x = 0, .y = 0, .width = 1, .height = 1 }));

    // With no bugs left, it ends this burst and never starts another.
    for (0..60) |_| _ = spots.update(dt, true, everywhere);
    for (0..600) |_| {
        try std.testing.expect(!spots.update(dt, true, everywhere));
        try std.testing.expect(spot.stage() == .quiet);
    }
}
