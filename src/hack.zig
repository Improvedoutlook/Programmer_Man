//! Hack module - marked platforms PM can hack to hurl the bugs on them off the
//! screen, once he owns the `hack` upgrade (see docs/PRD_DiskUpgrades.md).
//!
//! The tiles underneath stay ordinary solid tiles. A pad only adds the targeting,
//! the charge, the cooldown, and the circuit lines drawn over them. Scoring, the
//! screen shake, and sound belong to the caller.

const std = @import("std");
const rl = @import("raylib");
const config = @import("config.zig");
const Bug = @import("enemy.zig").Bug;
const BugManager = @import("enemy.zig").BugManager;
const tilemap = @import("tilemap.zig");
const HackPadSpawn = tilemap.HackPadSpawn;
const MAX_HACK_PADS = tilemap.MAX_HACK_PADS;

/// How far a grounded bug's feet may be from the platform top and still be on it.
const GROUNDED_TOLERANCE: f32 = 2.0;

pub const HackPad = struct {
    rect: rl.Rectangle, // the platform, in world pixels
    state: enum { ready, charging, cooling } = .ready,
    timer: f32 = 0, // seconds left in the current charge or cooldown
    cooldown: f32 = 0, // full length of the current cooldown

    const Self = @This();

    pub fn init(pad: HackPadSpawn) Self {
        return .{ .rect = .{
            .x = @floatFromInt(pad.x1 * config.TILE_SIZE),
            .y = @floatFromInt(pad.y * config.TILE_SIZE),
            .width = @floatFromInt((pad.x2 - pad.x1) * config.TILE_SIZE),
            .height = @floatFromInt(config.TILE_SIZE),
        } };
    }

    /// Whether firing this pad right now would launch `bug`. Bugs in mid-jump are
    /// caught too, so jumpers can't dodge by luck. That reach is for airborne bugs
    /// only: other platforms sit 64 px above and share some of these columns.
    pub fn catches(self: *const Self, bug: *const Bug) bool {
        if (!bug.active) return false;
        switch (bug.state) {
            .walking, .stunned => {},
            .dying, .dead, .launched => return false,
        }
        if (bug.x < self.rect.x or bug.x >= self.rect.x + self.rect.width) return false;

        const feet_above = self.rect.y - bug.y;
        if (bug.on_ground) return @abs(feet_above) <= GROUNDED_TOLERANCE;
        return feet_above >= 0 and feet_above < config.HACK_CATCH_HEIGHT;
    }

    fn hasBug(self: *const Self, bugs: *const BugManager) bool {
        for (bugs.bugs[0..bugs.count]) |*bug| {
            if (self.catches(bug)) return true;
        }
        return false;
    }

    /// Launch every bug on the pad, fanning them out from its center.
    fn fire(self: *Self, bugs: *BugManager) Result {
        var result = Result{};
        const half_width = self.rect.width / 2;
        const center = self.rect.x + half_width;
        for (bugs.bugs[0..bugs.count]) |*bug| {
            if (!self.catches(bug)) continue;
            bug.launch((bug.x - center) / half_width * config.HACK_LAUNCH_DRIFT);
            result.launched += 1;
            result.points += bug.pointValue();
        }

        self.state = .cooling;
        self.cooldown = if (result.launched > 0) config.HACK_COOLDOWN else config.HACK_MISS_COOLDOWN;
        self.timer = self.cooldown;
        return result;
    }

    fn distanceTo(self: *const Self, point: rl.Vector2) f32 {
        const dx = point.x - std.math.clamp(point.x, self.rect.x, self.rect.x + self.rect.width);
        const dy = point.y - std.math.clamp(point.y, self.rect.y, self.rect.y + self.rect.height);
        return @sqrt(dx * dx + dy * dy);
    }

    fn render(self: *const Self, owned: bool) void {
        const accent = config.upgradeColor(.hack);
        const lit_part: f32 = switch (self.state) {
            .ready, .charging => 1,
            .cooling => 1 - self.timer / self.cooldown, // refills left to right
        };

        self.renderCircuit(1, rl.Color{ .r = accent.r / 2, .g = accent.g / 2, .b = accent.b / 2, .a = 170 });
        if (owned) self.renderCircuit(lit_part, accent);

        if (self.state == .charging) {
            // A bright shuddering copy of the platform that builds up to the launch.
            const progress = 1 - self.timer / config.HACK_CHARGE_TIME;
            const flicker = 0.6 + 0.4 * @sin(self.timer * 70.0);
            var flash = rl.Color{ .r = 235, .g = 215, .b = 255, .a = 0 };
            flash.a = @intFromFloat((60.0 + 160.0 * progress) * flicker);
            var rect = self.rect;
            rect.x += @sin(self.timer * 90.0) * 3.0;
            rect.y += @cos(self.timer * 110.0) * 2.0;
            rl.drawRectangleRec(rect, flash);
        }
    }

    /// Circuit lines over the leftmost `part` (0..1) of the platform.
    fn renderCircuit(self: *const Self, part: f32, color: rl.Color) void {
        const tile: f32 = @floatFromInt(config.TILE_SIZE);
        const right = self.rect.x + self.rect.width * part;

        var x = self.rect.x;
        var high = true;
        while (x < right) : (x += tile) {
            const trace_y = self.rect.y + @as(f32, if (high) 5 else 10);
            const pieces = [_]rl.Rectangle{
                .{ .x = x, .y = trace_y, .width = tile, .height = 2 },
                .{ .x = x + tile / 2 - 2, .y = trace_y - 1, .width = 4, .height = 4 }, // node
                .{ .x = x + tile - 2, .y = self.rect.y + 5, .width = 2, .height = 7 }, // step to the next trace
            };
            for (pieces) |piece| {
                var clipped = piece;
                clipped.width = @min(piece.width, right - piece.x);
                if (clipped.width > 0) rl.drawRectangleRec(clipped, color);
            }
            high = !high;
        }
    }
};

/// What a frame's hacking did.
pub const Result = struct {
    launched: u32 = 0,
    points: i32 = 0,
};

pub const HackManager = struct {
    pads: [MAX_HACK_PADS]HackPad = undefined,
    count: usize = 0,
    /// The pad the hack button would fire right now.
    target: ?usize = null,

    const Self = @This();

    pub fn reset(self: *Self) void {
        self.* = .{};
    }

    pub fn addPad(self: *Self, pad: HackPadSpawn) void {
        if (self.count >= MAX_HACK_PADS) return;
        self.pads[self.count] = HackPad.init(pad);
        self.count += 1;
    }

    /// `player` is PM's center and `view` the visible part of the world.
    pub fn update(self: *Self, dt: f32, pressed: bool, owned: bool, player: rl.Vector2, view: rl.Rectangle, bugs: *BugManager) Result {
        var result = Result{};
        for (self.pads[0..self.count]) |*pad| {
            if (pad.state == .ready) continue;
            pad.timer -= dt;
            if (pad.timer > 0) continue;
            switch (pad.state) {
                .charging => {
                    const fired = pad.fire(bugs);
                    result.launched += fired.launched;
                    result.points += fired.points;
                },
                .cooling => pad.state = .ready,
                .ready => unreachable,
            }
        }

        self.target = if (owned) self.findTarget(player, view, bugs) else null;
        if (pressed) {
            if (self.target) |target| {
                self.pads[target].state = .charging;
                self.pads[target].timer = config.HACK_CHARGE_TIME;
                self.target = null;
            }
        }
        return result;
    }

    fn findTarget(self: *const Self, player: rl.Vector2, view: rl.Rectangle, bugs: *const BugManager) ?usize {
        var nearest: ?usize = null;
        var nearest_distance: f32 = config.HACK_RANGE;
        for (self.pads[0..self.count], 0..) |*pad, i| {
            if (pad.state != .ready) continue;
            const distance = pad.distanceTo(player);
            if (distance > nearest_distance) continue;
            if (!rl.checkCollisionRecs(pad.rect, view) or !pad.hasBug(bugs)) continue;
            nearest = i;
            nearest_distance = distance;
        }
        return nearest;
    }

    /// The current target's platform in world pixels, or null if there is none.
    pub fn targetRect(self: *const Self) ?rl.Rectangle {
        return if (self.target) |target| self.pads[target].rect else null;
    }

    pub fn render(self: *const Self, time: f32, owned: bool) void {
        for (self.pads[0..self.count]) |*pad| pad.render(owned);
        if (self.targetRect()) |rect| renderBrackets(rect, time);
    }

    /// Pulsing corner brackets around the target.
    fn renderBrackets(rect: rl.Rectangle, time: f32) void {
        const pulse = 0.5 + 0.5 * @sin(time * 8.0);
        const margin = 4.0 + 3.0 * pulse;
        const arm: f32 = 10;
        const thick: f32 = 2;
        const left = rect.x - margin;
        const right = rect.x + rect.width + margin;
        const top = rect.y - margin;
        const bottom = rect.y + rect.height + margin;
        const color = rl.Color{ .r = 240, .g = 215, .b = 255, .a = @intFromFloat(170.0 + 85.0 * pulse) };

        for ([_]f32{ top, bottom - thick }) |y| {
            rl.drawRectangleRec(.{ .x = left, .y = y, .width = arm, .height = thick }, color);
            rl.drawRectangleRec(.{ .x = right - arm, .y = y, .width = arm, .height = thick }, color);
        }
        for ([_]f32{ left, right - thick }) |x| {
            rl.drawRectangleRec(.{ .x = x, .y = top, .width = thick, .height = arm }, color);
            rl.drawRectangleRec(.{ .x = x, .y = bottom - arm, .width = thick, .height = arm }, color);
        }
    }
};

const test_spawn = HackPadSpawn{ .x1 = 40, .x2 = 48, .y = 27 };
const test_dt: f32 = 1.0 / 60.0;

/// A red bug standing on the middle of the test pad.
fn testBug() Bug {
    return Bug.init(43, 26, true, config.BUG_WALK_SPEED, .walker, .bug);
}

test "a pad catches exactly the bugs on it or jumping just above it" {
    const pad = HackPad.init(test_spawn);

    var bug = testBug();
    try std.testing.expect(pad.catches(&bug));
    bug.state = .stunned;
    try std.testing.expect(pad.catches(&bug));
    bug.state = .dying;
    try std.testing.expect(!pad.catches(&bug));
    bug.state = .launched;
    try std.testing.expect(!pad.catches(&bug));

    bug = testBug();
    bug.active = false;
    try std.testing.expect(!pad.catches(&bug));

    // Airborne: only close above the platform.
    bug = testBug();
    bug.on_ground = false;
    bug.y = pad.rect.y - 59;
    try std.testing.expect(pad.catches(&bug));
    bug.y = pad.rect.y - config.HACK_CATCH_HEIGHT;
    try std.testing.expect(!pad.catches(&bug));
    bug.y = pad.rect.y + 5; // falling past underneath
    try std.testing.expect(!pad.catches(&bug));

    // Grounded on something else: the next platform up, or just a little too high.
    bug.on_ground = true;
    bug.y = pad.rect.y - 64;
    try std.testing.expect(!pad.catches(&bug));
    bug.y = pad.rect.y - 16;
    try std.testing.expect(!pad.catches(&bug));

    // Outside the columns. x2 is exclusive, like the platform's tiles.
    bug = testBug();
    bug.x = pad.rect.x - 1;
    try std.testing.expect(!pad.catches(&bug));
    bug.x = pad.rect.x;
    try std.testing.expect(pad.catches(&bug));
    bug.x = pad.rect.x + pad.rect.width;
    try std.testing.expect(!pad.catches(&bug));
}

/// One pad with two bugs on it, and PM just below.
const TestScene = struct {
    hacks: HackManager = .{},
    bugs: BugManager = BugManager.init(),
    player: rl.Vector2 = .{ .x = 44 * 16, .y = 31 * 16 },
    view: rl.Rectangle = .{ .x = 300, .y = 0, .width = 800, .height = 600 },
    owned: bool = true,

    fn init() TestScene {
        var scene = TestScene{};
        scene.hacks.addPad(test_spawn);
        scene.addBugs();
        return scene;
    }

    fn addBugs(self: *TestScene) void {
        self.bugs.spawn(42, 26, true, config.BUG_WALK_SPEED, .walker, .bug);
        self.bugs.spawn(45, 26, true, config.BEETLE_WALK_SPEED, .walker, .beetle);
    }

    /// Optionally press hack, then let `seconds` pass with the bugs held still.
    fn run(self: *TestScene, press: bool, seconds: f32) Result {
        var total = self.step(press);
        var elapsed = test_dt;
        while (elapsed < seconds) : (elapsed += test_dt) {
            const result = self.step(false);
            total.launched += result.launched;
            total.points += result.points;
        }
        return total;
    }

    fn step(self: *TestScene, press: bool) Result {
        return self.hacks.update(test_dt, press, self.owned, self.player, self.view, &self.bugs);
    }
};

test "a hack charges, then launches every bug on the pad and scores each once" {
    var scene = TestScene.init();
    try std.testing.expectEqual(@as(u32, 0), scene.run(true, config.HACK_CHARGE_TIME - 0.05).launched);

    const result = scene.run(false, 0.1);
    try std.testing.expectEqual(@as(u32, 2), result.launched);
    try std.testing.expectEqual(config.POINTS_PER_STOMP + config.POINTS_PER_BEETLE, result.points);
    for (scene.bugs.bugs[0..scene.bugs.count]) |bug| try std.testing.expect(bug.state == .launched);

    try std.testing.expectEqual(@as(u32, 0), scene.run(true, 2.0).launched);
}

test "a pad cools down before it can be hacked again, briefly after a miss" {
    var scene = TestScene.init();
    _ = scene.run(true, config.HACK_CHARGE_TIME + 0.05);
    scene.addBugs(); // fresh bugs, but the pad isn't ready
    try std.testing.expectEqual(@as(u32, 0), scene.run(true, config.HACK_COOLDOWN - 0.2).launched);
    try std.testing.expect(scene.hacks.targetRect() == null);
    _ = scene.run(false, 0.4);
    try std.testing.expect(scene.hacks.targetRect() != null);

    // Everything leaves during the charge, so it catches nothing.
    _ = scene.run(true, 0.1);
    scene.bugs.reset();
    try std.testing.expectEqual(@as(u32, 0), scene.run(false, config.HACK_CHARGE_TIME).launched);
    scene.addBugs();
    try std.testing.expect(scene.hacks.targetRect() == null);
    _ = scene.run(false, config.HACK_MISS_COOLDOWN + 0.1);
    try std.testing.expect(scene.hacks.targetRect() != null);
}

test "no target without the upgrade, a bug, range, or a visible pad" {
    var scene = TestScene.init();
    scene.owned = false;
    try std.testing.expectEqual(@as(u32, 0), scene.run(true, 1.0).launched);
    try std.testing.expect(scene.hacks.targetRect() == null);
    scene.owned = true;
    _ = scene.step(false);
    try std.testing.expect(scene.hacks.targetRect() != null);

    // Range is measured to the closest point of the platform.
    const right = scene.hacks.pads[0].rect.x + scene.hacks.pads[0].rect.width;
    scene.player = .{ .x = right + config.HACK_RANGE - 1, .y = scene.hacks.pads[0].rect.y };
    _ = scene.step(false);
    try std.testing.expect(scene.hacks.targetRect() != null);
    scene.player.x += 2;
    try std.testing.expectEqual(@as(u32, 0), scene.run(true, 1.0).launched);

    scene = TestScene.init();
    scene.view.x = 2000;
    try std.testing.expectEqual(@as(u32, 0), scene.run(true, 1.0).launched);

    scene = TestScene.init();
    scene.bugs.reset();
    _ = scene.step(true);
    try std.testing.expect(scene.hacks.pads[0].state == .ready);
}

test "the nearest pad with a bug on it is the target" {
    var scene = TestScene.init();
    scene.hacks.addPad(.{ .x1 = 40, .x2 = 48, .y = 33 }); // closer to PM, but empty
    _ = scene.step(false);
    try std.testing.expectEqual(@as(?usize, 0), scene.hacks.target);
    scene.bugs.spawn(43, 32, true, config.BUG_WALK_SPEED, .walker, .bug);
    _ = scene.step(false);
    try std.testing.expectEqual(@as(?usize, 1), scene.hacks.target);
}

test "every hackable platform still has a bug on it once the jumpers have wandered" {
    for ([_][]const u8{ "assets/data/level3.json", "assets/data/level4.json" }) |path| {
        var map = tilemap.Tilemap.initDefault();
        const level = try tilemap.loadLevelFromJson(&map, path);
        var bugs = BugManager.init();
        for (level.bug_spawns[0..level.bug_count]) |bug| {
            const base_speed = switch (bug.kind) {
                .bug => config.BUG_WALK_SPEED,
                .beetle => config.BEETLE_WALK_SPEED,
            };
            bugs.spawn(bug.tile_x, bug.tile_y, bug.facing_right, base_speed * bug.speed, bug.ai, bug.kind);
        }

        // Two minutes with PM nowhere near.
        for (0..120 * 60) |_| bugs.update(test_dt, &map, -10000, -10000);
        for (level.hack_pads[0..level.hack_pad_count]) |spawn| {
            try std.testing.expect(HackPad.init(spawn).hasBug(&bugs));
        }
    }
}
