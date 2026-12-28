//! Moving platform module — solid platforms that travel along a fixed path
//! (ping-pong along one axis) and are intended to carry the player when ridden.
//!
//! Phase 3: data + movement + rendering only. Player collision / carry is added
//! in Phase 4 via `MovingPlatformManager.resolvePlayer`.

const std = @import("std");
const rl = @import("raylib");
const config = @import("config.zig");
const tilemap = @import("tilemap.zig");
const tile_sprite = @import("tile_sprite.zig");
const Player = @import("player.zig").Player;
const TileType = tilemap.TileType;
const MovingPlatformSpawn = tilemap.MovingPlatformSpawn;
const MAX_MOVING_PLATFORMS = tilemap.MAX_MOVING_PLATFORMS;

pub const MovingPlatform = struct {
    // All in pixels.
    x: f32,
    y: f32,
    width: f32,
    height: f32, // = TILE_SIZE
    tile_type: TileType,
    vertical: bool,
    min_pos: f32, // along travel axis
    max_pos: f32,
    speed: f32, // px/s
    dir: f32, // +1 / -1
    dx: f32, // delta moved this frame (for carrying the player in Phase 4)
    dy: f32,
    active: bool,

    const Self = @This();

    pub fn update(self: *Self, dt: f32) void {
        if (!self.active) return;

        const prev_x = self.x;
        const prev_y = self.y;
        if (self.vertical) {
            self.y += self.speed * self.dir * dt;
            if (self.y < self.min_pos) {
                self.y = self.min_pos;
                self.dir = 1;
            }
            if (self.y > self.max_pos) {
                self.y = self.max_pos;
                self.dir = -1;
            }
        } else {
            self.x += self.speed * self.dir * dt;
            if (self.x < self.min_pos) {
                self.x = self.min_pos;
                self.dir = 1;
            }
            if (self.x > self.max_pos) {
                self.x = self.max_pos;
                self.dir = -1;
            }
        }
        self.dx = self.x - prev_x;
        self.dy = self.y - prev_y;
    }

    pub fn getRect(self: *const Self) rl.Rectangle {
        return rl.Rectangle{
            .x = self.x,
            .y = self.y,
            .width = self.width,
            .height = self.height,
        };
    }

    /// Tint by the visual tile_type, so authors can vary the look while platforms stay
    /// readable as "moving".
    fn tint(self: *const Self) rl.Color {
        return switch (self.tile_type) {
            .chip => rl.Color{ .r = 205, .g = 220, .b = 245, .a = 255 },
            .capacitor => rl.Color{ .r = 215, .g = 200, .b = 255, .a = 255 },
            else => rl.Color.white, // solid (default)
        };
    }

    /// Without a texture (it failed to load), platforms are plain boxes.
    pub fn render(self: *const Self, texture: ?rl.Texture2D) void {
        if (!self.active) return;
        const tex = texture orelse {
            rl.drawRectangleRec(self.getRect(), rl.Color{ .r = 46, .g = 70, .b = 92, .a = 255 });
            return;
        };

        const ts: f32 = @floatFromInt(config.TILE_SIZE);
        const t: f32 = @floatCast(rl.getTime());
        const Piece = tile_sprite.Piece;
        const count: usize = @intFromFloat(self.width / ts);

        for (0..count) |i| {
            const x = self.x + @as(f32, @floatFromInt(i)) * ts;
            const place = tile_sprite.Place.of(i > 0, i + 1 < count);
            // The engines are under the two ends.
            if (place != .middle) tile_sprite.draw(tex, Piece.jet(@mod(t, 0.16) < 0.08), x, self.y, rl.Color.white);
            tile_sprite.draw(tex, Piece.hover(place, @intCast(i)), x, self.y, self.tint());
        }

        // The top edge pulses, and an arrow slides the way it is going: both say "this moves".
        const pulse: u8 = @intFromFloat(70.0 + 70.0 * @sin(t * 5.0));
        rl.drawRectangleRec(.{ .x = self.x, .y = self.y, .width = self.width, .height = 2 }, rl.Color{ .r = 224, .g = 255, .b = 255, .a = pulse });
        const slide = self.dir * @sin(t * 4.0) * 2.0;
        const middle = self.x + (self.width - ts) / 2;
        if (self.vertical) {
            tile_sprite.drawArrow(tex, middle, self.y + 1 + slide * 0.5, self.dir * 90, rl.Color.white);
        } else {
            tile_sprite.drawArrow(tex, middle + slide, self.y + 1, if (self.dir > 0) 0 else 180, rl.Color.white);
        }
    }
};

pub const MovingPlatformManager = struct {
    platforms: [MAX_MOVING_PLATFORMS]MovingPlatform,
    count: usize,

    const Self = @This();

    pub fn init() Self {
        return Self{
            .platforms = undefined,
            .count = 0,
        };
    }

    pub fn reset(self: *Self) void {
        self.count = 0;
    }

    /// Create a platform from a spawn descriptor (tile coordinates → pixels),
    /// applying the starting phase offset so platforms desync.
    pub fn spawn(self: *Self, sp: MovingPlatformSpawn) void {
        if (self.count >= MAX_MOVING_PLATFORMS) return;

        const ts: f32 = @floatFromInt(config.TILE_SIZE);
        const start_x = @as(f32, @floatFromInt(sp.tile_x)) * ts;
        const start_y = @as(f32, @floatFromInt(sp.tile_y)) * ts;
        const travel = @as(f32, @floatFromInt(sp.distance_tiles)) * ts;
        const phase = std.math.clamp(sp.phase, 0.0, 1.0);

        var p = MovingPlatform{
            .x = start_x,
            .y = start_y,
            .width = @as(f32, @floatFromInt(sp.width_tiles)) * ts,
            .height = ts,
            .tile_type = sp.tile_type,
            .vertical = sp.vertical,
            .min_pos = 0,
            .max_pos = 0,
            .speed = sp.speed_tiles * ts,
            .dir = 1,
            .dx = 0,
            .dy = 0,
            .active = true,
        };

        if (sp.vertical) {
            p.min_pos = start_y;
            p.max_pos = start_y + travel;
            p.y = start_y + phase * travel;
        } else {
            p.min_pos = start_x;
            p.max_pos = start_x + travel;
            p.x = start_x + phase * travel;
        }

        self.platforms[self.count] = p;
        self.count += 1;
    }

    pub fn update(self: *Self, dt: f32) void {
        for (0..self.count) |i| {
            self.platforms[i].update(dt);
        }
    }

    pub fn render(self: *const Self, texture: ?rl.Texture2D) void {
        for (0..self.count) |i| {
            self.platforms[i].render(texture);
        }
    }

    /// Resolve the player against all moving platforms after tile physics have run.
    /// Lands the player on top of any platform they're falling onto and carries them
    /// by that platform's per-frame delta (top-ride one-way collision).
    ///
    /// `player.y` is the feet position (center-bottom); `getRect` returns the
    /// top-left, so `rect.y + rect.height == player.y`.
    pub fn resolvePlayer(self: *Self, player: *Player) void {
        const half_width = config.PLAYER_WIDTH / 2.0;

        var i: usize = 0;
        while (i < self.count) : (i += 1) {
            const p = &self.platforms[i];
            if (!p.active) continue;

            const pr = player.getRect(); // player AABB (top-left + size)
            const feet = pr.y + pr.height; // player's bottom edge (== player.y)
            const plat = p.getRect();

            const horizontally_overlapping =
                pr.x < plat.x + plat.width and pr.x + pr.width > plat.x;

            // Landing/standing tolerance: feet within a small band of the platform
            // top, and the player is moving downward (or resting).
            const landing = horizontally_overlapping and
                player.vy >= 0 and
                feet >= plat.y - 6 and feet <= plat.y + 8;

            if (landing) {
                // Snap feet to platform top (player.y is the feet position).
                player.y = plat.y;
                player.vy = 0;
                player.on_ground = true;
                // Carry: move with the platform this frame.
                player.x += p.dx;
                player.y += p.dy;
            }
        }

        // Re-clamp to the level's left edge in case a horizontal carry pushed the
        // player past it (right edge is handled by the platform travel authoring).
        if (player.x < half_width) {
            player.x = half_width;
        }
    }
};
