//! The PR terminal's sprite sheet: which frame to use, and how to draw it. The sheet is
//! made by tools/make_terminal_sprite.py, which has to agree with the layout here.

const std = @import("std");
const rl = @import("raylib");
const config = @import("config.zig");

const FRAME_W: f32 = 64;
const FRAME_H: f32 = 60;
const ORIGIN: f32 = 8; // where the terminal's 2x2 tiles start within a frame, across and down
const SCALE: f32 = 1.0 / config.CAMERA_ZOOM; // one sheet pixel to one screen pixel

/// Locked: a slowly blinking warning light. Unlocked: code typing itself out.
fn frameAt(unlocked: bool, time: f32) u8 {
    if (unlocked) return 2 + @as(u8, @intFromFloat(@mod(time / 0.25, 4)));
    return if (@mod(time, 1.2) < 0.6) 0 else 1;
}

/// Draw the terminal with the top left of its 2x2 tiles at a world position.
pub fn draw(texture: rl.Texture2D, unlocked: bool, time: f32, x: f32, y: f32) void {
    const frame: f32 = @floatFromInt(frameAt(unlocked, time));
    rl.drawTexturePro(
        texture,
        .{ .x = frame * FRAME_W, .y = 0, .width = FRAME_W, .height = FRAME_H },
        .{ .x = x - ORIGIN * SCALE, .y = y - ORIGIN * SCALE, .width = FRAME_W * SCALE, .height = FRAME_H * SCALE },
        .{ .x = 0, .y = 0 },
        0,
        rl.Color.white,
    );
}

test "a locked terminal never shows an unlocked frame" {
    for (0..100) |i| {
        const time = @as(f32, @floatFromInt(i)) * 0.07;
        try std.testing.expect(frameAt(false, time) < 2);
        const frame = frameAt(true, time);
        try std.testing.expect(frame >= 2 and frame < 6);
    }
}
