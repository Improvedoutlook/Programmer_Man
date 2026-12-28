//! The platform and spark sprite sheet: which piece to use, and how to draw it. The sheet
//! is made by tools/make_tile_sprites.py, which has to agree with the layout here.

const std = @import("std");
const rl = @import("raylib");
const config = @import("config.zig");

const CELL_W: f32 = 32;
const CELL_H: f32 = 40;
const TILE_ORIGIN: f32 = 4; // where a cell's 24x24 tile starts, across and down
const SPARK_MIDDLE = rl.Vector2{ .x = 16, .y = 26 };
const SCALE: f32 = 1.0 / config.CAMERA_ZOOM; // one sheet pixel to one screen pixel

pub const SPARK_FRAMES = 4;

/// Where a tile sits in its platform.
pub const Place = enum {
    left,
    right,
    middle,

    /// A platform one tile wide just gets a left end.
    pub fn of(joined_left: bool, joined_right: bool) Place {
        if (!joined_left) return .left;
        return if (joined_right) .middle else .right;
    }
};

pub const Piece = struct {
    column: u8,
    row: u8,

    /// `variety` is any number that stays the same for a tile; it picks among the middles.
    pub fn board(place: Place, variety: u32, lamp_on: bool) Piece {
        const middle = [_]u8{ 2, 3, 4, 2, 5, 6, 3 }; // 6 is a lamp, and 7 the same one lit
        const column = switch (place) {
            .left => 0,
            .right => 1,
            .middle => middle[variety % middle.len],
        };
        return .{ .column = if (column == 6 and lamp_on) 7 else column, .row = 0 };
    }

    pub fn microchip(place: Place, variety: u32) Piece {
        const middle = [_]u8{ 2, 3, 2, 4 };
        return .{ .column = switch (place) {
            .left => 0,
            .right => 1,
            .middle => middle[variety % middle.len],
        }, .row = 1 };
    }

    pub fn capacitor(variety: u32) Piece {
        return .{ .column = @intCast(variety % 2), .row = 2 };
    }

    pub fn trace(variety: u32) Piece {
        return .{ .column = if (variety % 7 == 0) 1 else 0, .row = 3 };
    }

    pub fn hover(place: Place, variety: u32) Piece {
        return .{ .column = switch (place) {
            .left => 0,
            .right => 1,
            .middle => @intCast(2 + variety % 2),
        }, .row = 4 };
    }

    pub const arrow = Piece{ .column = 4, .row = 4 };

    pub fn jet(long: bool) Piece {
        return .{ .column = if (long) 6 else 5, .row = 4 };
    }

    fn spark(frame: u8) Piece {
        return .{ .column = frame % SPARK_FRAMES, .row = 5 };
    }

    pub fn wire(lit: bool) Piece {
        return .{ .column = if (lit) 5 else 4, .row = 5 };
    }

    fn source(self: Piece) rl.Rectangle {
        return .{
            .x = @as(f32, @floatFromInt(self.column)) * CELL_W,
            .y = @as(f32, @floatFromInt(self.row)) * CELL_H,
            .width = CELL_W,
            .height = CELL_H,
        };
    }
};

/// A number that looks random but is always the same for a given tile.
pub fn varietyAt(x: i32, y: i32) u32 {
    var h = @as(u32, @bitCast(x)) *% 0x9E3779B1 ^ @as(u32, @bitCast(y)) *% 0x85EBCA77;
    h ^= h >> 15;
    h *%= 0x2C1B3C6D;
    return h ^ (h >> 13);
}

/// Draw a piece with the top left of its tile at a world position.
pub fn draw(texture: rl.Texture2D, piece: Piece, x: f32, y: f32, tint: rl.Color) void {
    drawAt(texture, piece, x, y, .{ .x = TILE_ORIGIN, .y = TILE_ORIGIN }, SCALE, tint);
}

/// Draw a falling spark around its middle. `size` is 1 for full size.
pub fn drawSpark(texture: rl.Texture2D, frame: u8, x: f32, y: f32, size: f32) void {
    drawAt(texture, Piece.spark(frame), x, y, SPARK_MIDDLE, SCALE * size, rl.Color.white);
}

/// Put the cell's `anchor` pixel at a world position.
fn drawAt(texture: rl.Texture2D, piece: Piece, x: f32, y: f32, anchor: rl.Vector2, scale: f32, tint: rl.Color) void {
    rl.drawTexturePro(texture, piece.source(), .{
        .x = config.snapToPixel(x) - anchor.x * scale,
        .y = config.snapToPixel(y) - anchor.y * scale,
        .width = CELL_W * scale,
        .height = CELL_H * scale,
    }, .{ .x = 0, .y = 0 }, 0, tint);
}

/// Draw the arrow in the middle of the tile at `x`, `y`, turned clockwise from pointing right.
pub fn drawArrow(texture: rl.Texture2D, x: f32, y: f32, degrees: f32, tint: rl.Color) void {
    const half: f32 = @as(f32, config.TILE_SIZE) / 2.0;
    const middle = (TILE_ORIGIN + 12) * SCALE; // of the tile, within the cell
    rl.drawTexturePro(texture, Piece.arrow.source(), .{
        .x = config.snapToPixel(x) + half,
        .y = config.snapToPixel(y) + half,
        .width = CELL_W * SCALE,
        .height = CELL_H * SCALE,
    }, .{ .x = middle, .y = middle }, degrees, tint);
}

test "platform pieces cap both ends and only light lamps" {
    try std.testing.expect(Place.of(false, true) == .left);
    try std.testing.expect(Place.of(true, true) == .middle);
    try std.testing.expect(Place.of(true, false) == .right);
    try std.testing.expect(Place.of(false, false) == .left);
    for (0..50) |i| {
        const variety: u32 = @intCast(i);
        const off = Piece.board(.middle, variety, false).column;
        const on = Piece.board(.middle, variety, true).column;
        try std.testing.expect(off >= 2 and off <= 6);
        try std.testing.expectEqual(if (off == 6) @as(u8, 7) else off, on);
    }
}
