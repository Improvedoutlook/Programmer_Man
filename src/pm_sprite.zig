//! Programmer Man's sprite sheet: which frame to use, and how to draw it. The sheet is
//! made by tools/make_player_sprite.py, which has to agree with the layout here.

const std = @import("std");
const rl = @import("raylib");

const FRAME: f32 = 80; // frames are square
const FEET_Y: f32 = 77; // the ground line within a frame
const HIP_X: f32 = 38; // his middle within a frame, when facing right

pub const CYCLE_FRAMES = 8; // in both the walk and the run

/// Breathing in and out, with one short blink: a sheet column for each tick.
const idle_columns = [_]u8{ 0, 0, 0, 1, 1, 2, 2, 2, 1, 1, 0, 0, 0, 3, 0, 1, 1, 2, 2, 2, 1, 1, 0, 0 };
pub const IDLE_TICKS = idle_columns.len;

pub const Pose = union(enum) {
    idle: u8, // tick, below IDLE_TICKS
    walk: u8, // frame, below CYCLE_FRAMES
    run: u8, // frame, below CYCLE_FRAMES
    rise,
    apex,
    fall,
    skid,
    crouch: u8, // tick, below IDLE_TICKS
    crouch_walk: u8, // frame, below CYCLE_FRAMES
    look_up: u8, // tick, below IDLE_TICKS
    thumbs_up: f32, // how far through the gesture he is, 0 to 1

    fn cell(self: Pose) struct { column: u8, row: u8 } {
        return switch (self) {
            .idle => |tick| .{ .column = idle_columns[tick], .row = 0 },
            .walk => |frame| .{ .column = frame, .row = 1 },
            .run => |frame| .{ .column = frame, .row = 2 },
            .rise => .{ .column = 0, .row = 3 },
            .apex => .{ .column = 1, .row = 3 },
            .fall => .{ .column = 2, .row = 3 },
            .skid => .{ .column = 3, .row = 3 },
            .crouch_walk => |frame| .{ .column = frame, .row = 4 },
            .crouch => |tick| .{ .column = idle_columns[tick], .row = 5 },
            .look_up => |tick| .{ .column = 4 + idle_columns[tick], .row = 5 },
            .thumbs_up => |progress| .{
                .column = if (progress < 0.1 or progress > 0.92) 4 else if (progress < 0.4) 5 else 6,
                .row = 3,
            },
        };
    }
};

/// Draw PM with his feet at `feet`. `scale` is the size of a sheet pixel; the art is
/// sharpest when that comes out as one pixel of the 800x600 screen.
pub fn draw(texture: rl.Texture2D, pose: Pose, feet: rl.Vector2, facing_right: bool, scale: f32, tint: rl.Color) void {
    const cell = pose.cell();
    const middle = if (facing_right) HIP_X else FRAME - HIP_X;
    rl.drawTexturePro(
        texture,
        .{
            .x = @as(f32, @floatFromInt(cell.column)) * FRAME,
            .y = @as(f32, @floatFromInt(cell.row)) * FRAME,
            .width = if (facing_right) FRAME else -FRAME, // negative mirrors the frame
            .height = FRAME,
        },
        .{ .x = feet.x - middle * scale, .y = feet.y - FEET_Y * scale, .width = FRAME * scale, .height = FRAME * scale },
        .{ .x = 0, .y = 0 },
        0,
        tint,
    );
}

test "every idle tick and cycle frame is on the sheet" {
    for (0..IDLE_TICKS) |tick| {
        const pose = Pose{ .idle = @intCast(tick) };
        try std.testing.expect(pose.cell().column < 4);
    }
    const last = Pose{ .run = CYCLE_FRAMES - 1 };
    try std.testing.expectEqual(@as(u8, 7), last.cell().column);
}
