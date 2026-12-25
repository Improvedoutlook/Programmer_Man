//! PM's origin story: a short slideshow the title screen drifts into when it is
//! left alone. Each panel is a picture (tools/make_origin_story.py) with a few
//! lines of text underneath. Game owns the state changes and the music; this
//! module only knows the panels and which one is showing.

const std = @import("std");
const rl = @import("raylib");
const config = @import("config.zig");

const Panel = struct {
    image: [:0]const u8,
    lines: []const [:0]const u8,
};

const panels = [_]Panel{
    .{
        .image = "assets/images/PM_OriginStory1.png",
        .lines = &.{
            "Before the suit, he was just a programmer.",
            "Night after night, in his office at home, he worked",
            "on a legacy system nobody else would touch.",
        },
    },
    .{
        .image = "assets/images/PM_OriginStory2.png",
        .lines = &.{
            "Bugs to fix. Features to build. A release to ship.",
            "For every bug he squashed, two more crawled out.",
            "\"Just one more build,\" he told himself.",
        },
    },
    .{
        .image = "assets/images/PM_OriginStory3.png",
        .lines = &.{
            "Midnight came and went. The coffee stopped working.",
            "His eyes burned. The errors kept scrolling by.",
            "Still he stared into the glow of the screen.",
        },
    },
    .{
        .image = "assets/images/PM_OriginStory4.png",
        .lines = &.{
            "Until, sometime after three, he had nothing left.",
            "He fell asleep right there at his keyboard...",
            "...and the screen began to glow.",
        },
    },
    .{
        .image = "assets/images/PM_OriginStory5.png",
        .lines = &.{
            "When he woke, his office was gone.",
            "He was inside the computer. He had no idea how.",
            "And the bugs in here were very, very real.",
        },
    },
    .{
        .image = "assets/images/PM_OriginStory6.png",
        .lines = &.{
            "To find his way out, he would have to debug and rebuild",
            "the system from the inside. It was his only chance.",
            "And so PROGRAMMER MAN was born.",
        },
    },
};

/// Length of the whole story in seconds.
pub const duration: f32 = panels.len * config.STORY_PANEL_TIME;

pub const Story = struct {
    textures: [panels.len]?rl.Texture2D = .{null} ** panels.len,
    time: f32 = 0,

    const Self = @This();

    pub fn init() Self {
        var self = Self{};
        for (panels, &self.textures) |panel, *texture| {
            texture.* = rl.loadTexture(panel.image) catch null;
            // Smooth art, not pixel art: blend when scaling it to the window.
            if (texture.*) |tex| rl.setTextureFilter(tex, .bilinear);
        }
        return self;
    }

    pub fn deinit(self: *Self) void {
        for (self.textures) |texture| {
            if (texture) |tex| rl.unloadTexture(tex);
        }
    }

    pub fn restart(self: *Self) void {
        self.time = 0;
    }

    /// Advance the story. Returns true once the last panel has finished.
    pub fn update(self: *Self, dt: f32) bool {
        self.time += dt;
        return self.time >= duration;
    }

    fn panelIndex(self: *const Self) usize {
        const index: usize = @intFromFloat(@max(0, self.time) / config.STORY_PANEL_TIME);
        return @min(index, panels.len - 1);
    }

    /// How visible the current panel is, 0 to 1: it fades in, holds, fades out.
    fn panelFade(self: *const Self) f32 {
        const start = @as(f32, @floatFromInt(self.panelIndex())) * config.STORY_PANEL_TIME;
        const age = self.time - start;
        const left = config.STORY_PANEL_TIME - age;
        return std.math.clamp(@min(age, left) / config.STORY_FADE_TIME, 0, 1);
    }

    /// Music level, 0 to 1: full until it fades out along with the last panel.
    pub fn musicFade(self: *const Self) f32 {
        return std.math.clamp((duration - self.time) / config.STORY_FADE_TIME, 0, 1);
    }

    pub fn render(self: *const Self) void {
        // Paint over main.zig's animated backdrop. clearBackground can't: the
        // backdrop is still queued in raylib's batch and would be drawn after it.
        rl.drawRectangle(0, 0, config.GAME_WIDTH, config.GAME_HEIGHT, rl.Color.black);

        const index = self.panelIndex();
        const alpha: u8 = @intFromFloat(255 * self.panelFade());

        // The panels are 1600x880 and drawn at 800x440, leaving room for text. The
        // spare detail shows when main.zig scales the story up to a big window.
        if (self.textures[index]) |tex| {
            rl.drawTextureEx(tex, .{ .x = 0, .y = 0 }, 0, 0.5, .{ .r = 255, .g = 255, .b = 255, .a = alpha });
        }

        for (panels[index].lines, 0..) |line, i| {
            const x = @divTrunc(config.GAME_WIDTH - rl.measureText(line, 22), 2);
            const y = 454 + @as(i32, @intCast(i)) * 32;
            rl.drawText(line, x, y, 22, .{ .r = 225, .g = 235, .b = 245, .a = alpha });
        }
    }
};

test "the story shows every panel in order, then ends" {
    var story = Story{};
    var seen: usize = 0;
    var frames: usize = 0;
    while (!story.update(1.0 / 60.0)) : (frames += 1) {
        const index = story.panelIndex();
        try std.testing.expect(index == seen or index == seen + 1);
        seen = index;
        try std.testing.expect(frames < 60 * 600);
    }
    try std.testing.expectEqual(panels.len - 1, seen);
    try std.testing.expectEqual(@as(f32, 0), story.musicFade());
    // Still safe to draw on the frame it ends.
    try std.testing.expectEqual(panels.len - 1, story.panelIndex());

    story.restart();
    try std.testing.expectEqual(@as(usize, 0), story.panelIndex());
    try std.testing.expectEqual(@as(f32, 1), story.musicFade());
}
