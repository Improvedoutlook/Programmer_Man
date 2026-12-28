//! The Server Room's furniture sheet: where each piece is, and how to draw it. The sheet is
//! made by tools/make_room_sprites.py, whose SPOTS table has to agree with `source`.

const std = @import("std");
const rl = @import("raylib");

pub const Piece = enum {
    wall, // gray, to be tinted
    floor, // gray, to be tinted
    ceiling, // gray, to be tinted
    blades,
    door,
    kiosk,
    fan,
    cables,
    conduit,
    mast,
    rack,
    desk,

    pub fn source(self: Piece) rl.Rectangle {
        return switch (self) {
            .wall => rect(0, 0, 80, 100),
            .floor => rect(80, 0, 80, 100),
            .ceiling => rect(160, 0, 80, 48),
            .blades => rect(160, 48, 64, 64),
            .door => rect(240, 0, 64, 132),
            .kiosk => rect(304, 0, 76, 126),
            .fan => rect(380, 0, 88, 88),
            .cables => rect(468, 0, 72, 184),
            .conduit => rect(540, 0, 40, 100),
            .mast => rect(580, 0, 56, 412),
            .rack => rect(0, 136, 72, 290),
            .desk => rect(80, 180, 290, 270),
        };
    }
};

fn rect(x: f32, y: f32, width: f32, height: f32) rl.Rectangle {
    return .{ .x = x, .y = y, .width = width, .height = height };
}

/// Draw a piece with its top left at `x`, `y` on screen. Without a texture (it failed to
/// load), pieces are plain boxes, and the tinted surfaces behind them are left out.
pub fn draw(texture: ?rl.Texture2D, piece: Piece, x: i32, y: i32, tint: rl.Color) void {
    const source = piece.source();
    const at = rl.Vector2{ .x = @floatFromInt(x), .y = @floatFromInt(y) };
    if (texture) |tex| return rl.drawTextureRec(tex, source, at, tint);
    switch (piece) {
        .wall, .floor, .ceiling, .blades, .cables => {},
        else => rl.drawRectangleRec(rect(at.x, at.y, source.width, source.height), rl.Color{ .r = 30, .g = 34, .b = 40, .a = 255 }),
    }
}

/// Fill a stretch of the screen with copies of a piece.
pub fn tile(texture: ?rl.Texture2D, piece: Piece, x: i32, y: i32, columns: usize, rows: usize, tint: rl.Color) void {
    const source = piece.source();
    const w: i32 = @intFromFloat(source.width);
    const h: i32 = @intFromFloat(source.height);
    for (0..rows) |row| {
        for (0..columns) |column| {
            draw(texture, piece, x + @as(i32, @intCast(column)) * w, y + @as(i32, @intCast(row)) * h, tint);
        }
    }
}

/// Draw the fan blades around their hub.
pub fn drawBlades(texture: ?rl.Texture2D, cx: f32, cy: f32, degrees: f32) void {
    const tex = texture orelse return;
    const source = Piece.blades.source();
    rl.drawTexturePro(
        tex,
        source,
        rect(cx, cy, source.width, source.height),
        .{ .x = source.width / 2, .y = source.height / 2 },
        degrees,
        rl.Color.white,
    );
}

test "no two pieces share a part of the sheet" {
    const pieces = std.enums.values(Piece);
    for (pieces, 0..) |a, i| {
        for (pieces[i + 1 ..]) |b| {
            try std.testing.expect(!rl.checkCollisionRecs(a.source(), b.source()));
        }
    }
}
