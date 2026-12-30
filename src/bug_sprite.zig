//! The enemies' sprite sheet: which frame to use, and how to draw it. The sheet is made
//! by tools/make_bug_sprites.py, which has to agree with the layout here.

const std = @import("std");
const rl = @import("raylib");
const config = @import("config.zig");

const FRAME_W: f32 = 72;
const FRAME_H: f32 = 56;
const CENTER_X: f32 = 36; // the middle of the hitbox within a frame
const GROUND_Y: f32 = 52; // the ground line within a frame
const SCALE: f32 = 1.0 / config.CAMERA_ZOOM; // one sheet pixel to one screen pixel

const WALK_FRAMES = 6;
const FLAIL_FRAMES = 4;
/// Animation counters run from 0 up to this. Every cycle length divides it, so a counter
/// stays valid, and in step, when an enemy changes pose.
pub const TICKS = 12;

pub const Pose = union(enum) {
    bug_walk: u8, // tick
    bug_airborne,
    bug_squashed,
    beetle_walk: struct { tick: u8, cracked: bool },
    beetle_charge: struct { tick: u8, cracked: bool },
    beetle_airborne: struct { cracked: bool },
    beetle_rearing: struct { cracked: bool },
    beetle_flipped: struct { tick: u8, flash: bool }, // on its back
    beetle_squashed,
    heisenbug_walk: u8, // tick
    heisenbug_airborne,
    heisenbug_squashed,

    fn cell(self: Pose) struct { column: u8, row: u8 } {
        return switch (self) {
            .bug_walk => |tick| .{ .column = tick % WALK_FRAMES, .row = 0 },
            .bug_airborne => .{ .column = 6, .row = 0 },
            .bug_squashed => .{ .column = 7, .row = 0 },
            .beetle_walk => |p| .{ .column = p.tick % WALK_FRAMES, .row = if (p.cracked) 2 else 1 },
            .beetle_airborne => |p| .{ .column = 6, .row = if (p.cracked) 2 else 1 },
            .beetle_rearing => |p| .{ .column = 7, .row = if (p.cracked) 2 else 1 },
            .beetle_charge => |p| .{ .column = p.tick % WALK_FRAMES, .row = if (p.cracked) 4 else 3 },
            .beetle_squashed => .{ .column = 6, .row = 3 },
            .beetle_flipped => |p| .{ .column = p.tick % FLAIL_FRAMES + @as(u8, if (p.flash) FLAIL_FRAMES else 0), .row = 5 },
            .heisenbug_walk => |tick| .{ .column = tick % WALK_FRAMES, .row = 6 },
            .heisenbug_airborne => .{ .column = 6, .row = 6 },
            .heisenbug_squashed => .{ .column = 7, .row = 6 },
        };
    }

    fn source(self: Pose, facing_right: bool) rl.Rectangle {
        const at = self.cell();
        return .{
            .x = @as(f32, @floatFromInt(at.column)) * FRAME_W,
            .y = @as(f32, @floatFromInt(at.row)) * FRAME_H,
            .width = if (facing_right) FRAME_W else -FRAME_W, // negative mirrors the frame
            .height = FRAME_H,
        };
    }
};

/// Draw an enemy standing at `feet`, the bottom middle of its hitbox.
pub fn draw(texture: rl.Texture2D, pose: Pose, feet: rl.Vector2, facing_right: bool, tint: rl.Color) void {
    rl.drawTexturePro(texture, pose.source(facing_right), .{
        .x = config.snapToPixel(feet.x) - CENTER_X * SCALE,
        .y = config.snapToPixel(feet.y) - GROUND_Y * SCALE,
        .width = FRAME_W * SCALE,
        .height = FRAME_H * SCALE,
    }, .{ .x = 0, .y = 0 }, 0, tint);
}

/// Draw an enemy spinning about its middle, `height` being that of its hitbox.
pub fn drawTumbling(texture: rl.Texture2D, pose: Pose, middle: rl.Vector2, height: f32, degrees: f32, size: f32) void {
    const scale = SCALE * size;
    rl.drawTexturePro(texture, pose.source(true), .{
        .x = middle.x,
        .y = middle.y,
        .width = FRAME_W * scale,
        .height = FRAME_H * scale,
    }, .{ .x = CENTER_X * scale, .y = GROUND_Y * scale - height / 2 * size }, degrees, rl.Color.white);
}

test "every tick of every cycle lands on one of its own frames" {
    try std.testing.expectEqual(0, TICKS % WALK_FRAMES);
    try std.testing.expectEqual(0, TICKS % FLAIL_FRAMES);
    for (0..TICKS) |i| {
        const tick: u8 = @intCast(i);
        try std.testing.expect((Pose{ .bug_walk = tick }).cell().column < 6);
        try std.testing.expect((Pose{ .beetle_flipped = .{ .tick = tick, .flash = false } }).cell().column < 4);
        const flash = (Pose{ .beetle_flipped = .{ .tick = tick, .flash = true } }).cell().column;
        try std.testing.expect(flash >= 4 and flash < 8);
    }
}
