//! Server Room scene — a small single-screen sub-scene the player enters through
//! the in-level door. PM walks left/right (no gravity, no hazards), runs the
//! optimizing script (`optimize.sh`) at the room terminal, installs the level's
//! upgrade disk at the kiosk by the door, and returns to the level exactly where
//! he left it.
//!
//! The scene is deliberately self-contained: fixed-capacity, no allocation, and
//! it never reaches into the Tilemap. Its rack LEDs flicker chaotically while the
//! script has not finished, then settle into an ordered chase the instant it does
//! — the fix made visible inside the room.

const std = @import("std");
const rl = @import("raylib");
const config = @import("config.zig");
const controls = @import("controls.zig");
const pm_sprite = @import("pm_sprite.zig");
const room_sprite = @import("room_sprite.zig");
const touch = @import("touch.zig");
const Upgrade = @import("upgrades.zig").Upgrade;

// --- Room layout (screen-space, no camera; the level's 800x600 framebuffer) ---
const FLOOR_Y: f32 = 500.0; // PM's feet rest on this line
const PM_MIN_X: f32 = 40.0;
const PM_MAX_X: f32 = 740.0;
const DOOR_ZONE_MAX_X: f32 = 90.0; // PM is "at the door" left of this
const TERMINAL_ZONE_MIN_X: f32 = 560.0; // PM is "at the terminal" right of this
const KIOSK_ZONE_MIN_X: f32 = 95.0; // PM is "at the kiosk" between these two
const KIOSK_ZONE_MAX_X: f32 = 190.0;

// Size of PM's stand-in rectangle if his sprite sheet didn't load.
const PM_H: f32 = 72.0;
const PM_W: f32 = 30.0;
const WALK_FRAME_DISTANCE: f32 = 14.0; // pixels PM covers per frame of his walk

/// Terminal-green, matching the HUD / credits body text.
const term_green = rl.Color{ .r = 0, .g = 255, .b = 128, .a = 255 };
const term_dim = rl.Color{ .r = 0, .g = 90, .b = 50, .a = 255 };

pub const ScriptState = enum { idle, running, done };
pub const InstallState = enum { idle, installing, done };

/// What happened in the room this frame. Any combination can be set at once.
pub const RoomEvents = struct {
    script_finished: bool = false,
    upgrade_installed: ?Upgrade = null,
    exit_requested: bool = false,
};

/// The scrolling output of `optimize.sh`, revealed one line at a time.
const script_lines = [_][:0]const u8{
    "$ ./optimize.sh",
    "Scanning system state.......... DEGRADED",
    "Defragmenting memory pages..... OK",
    "Reindexing interrupt table..... OK",
    "Rebalancing thread scheduler... OK",
    "Flushing corrupted caches...... OK",
    "Patching LED bus drivers....... OK",
    "Verifying system integrity..... PASS",
    "OPTIMIZATION COMPLETE",
};

/// Per-variant palette + a signature decor element. Everything else is shared.
const Palette = struct {
    wall: rl.Color,
    floor: rl.Color,
    accent: rl.Color,
};

fn paletteFor(variant: u8) Palette {
    return switch (variant) {
        0 => .{ // Motherboard — dark teal walls, green accents
            .wall = .{ .r = 18, .g = 40, .b = 42, .a = 255 },
            .floor = .{ .r = 12, .g = 26, .b = 28, .a = 255 },
            .accent = .{ .r = 60, .g = 220, .b = 130, .a = 255 },
        },
        1 => .{ // Cooling Bay — steel blue walls, cyan accents
            .wall = .{ .r = 26, .g = 40, .b = 58, .a = 255 },
            .floor = .{ .r = 16, .g = 26, .b = 40, .a = 255 },
            .accent = .{ .r = 90, .g = 210, .b = 230, .a = 255 },
        },
        2 => .{ // Core Chamber — deep maroon walls, orange accents
            .wall = .{ .r = 44, .g = 20, .b = 24, .a = 255 },
            .floor = .{ .r = 28, .g = 12, .b = 16, .a = 255 },
            .accent = .{ .r = 240, .g = 140, .b = 60, .a = 255 },
        },
        3 => .{ // Silicon Ascent — slate/violet walls, ice-blue accents
            .wall = .{ .r = 34, .g = 32, .b = 52, .a = 255 },
            .floor = .{ .r = 20, .g = 18, .b = 34, .a = 255 },
            .accent = .{ .r = 150, .g = 200, .b = 240, .a = 255 },
        },
        4 => .{ // The Rollback - warm brown walls, gold accents
            .wall = .{ .r = 50, .g = 36, .b = 24, .a = 255 },
            .floor = .{ .r = 30, .g = 21, .b = 14, .a = 255 },
            .accent = .{ .r = 240, .g = 190, .b = 90, .a = 255 },
        },
        else => .{ // Thermal Runaway - scorched red walls, ember accents
            .wall = .{ .r = 58, .g = 22, .b = 18, .a = 255 },
            .floor = .{ .r = 34, .g = 13, .b = 11, .a = 255 },
            .accent = .{ .r = 255, .g = 116, .b = 62, .a = 255 },
        },
    };
}

/// Deterministic pseudo-random 0..1 (mirrors Tilemap.hashFloat so the room's
/// chaos flicker reads the same as the world's, without touching the Tilemap).
fn hashFloat(value: i32) f32 {
    const x = @as(f32, @floatFromInt(@mod(value * 73 + 19, 997)));
    return x / 997.0;
}

/// Intensity 0..1 for light `index` of an element `seed`. Chaos: independent
/// ~90 ms flicker with no pattern. Ordered: a slow synchronized chase.
fn lightSignal(time: f32, seed: i32, index: i32, chaos: bool, speed: f32) f32 {
    if (chaos) {
        const step: i32 = @intFromFloat(@floor(time / 0.09));
        return hashFloat(seed * 31 + index * 57 + step * 101);
    }
    const wave = @sin(time * speed - @as(f32, @floatFromInt(index)) * 0.9);
    return wave * 0.5 + 0.5;
}

pub const ServerRoom = struct {
    variant: u8, // = current level (0..5): selects palette + decor
    pm_x: f32, // PM's x in room space; y is fixed on the floor
    pm_vx: f32,
    facing_right: bool,
    moving: bool, // walking this frame → play the walk cycle
    anim_frame: u8, // walk-cycle frame, or idle tick at rest
    anim_timer: f32,
    script_state: ScriptState,
    script_timer: f32,
    lines_shown: usize,
    heat: f32, // 1 until the script is done, then falls to 0 (shown by variant 5's thermometer)
    disk: ?Upgrade, // the disk PM brought in, or null if he has none
    install_state: InstallState,
    install_timer: f32,
    thumbs_up_left: f32, // seconds of thumbs up PM still owes the player

    const Self = @This();

    /// PM starts just inside the left-edge door, facing into the room. A room that
    /// is `already_optimized` opens with the script finished, so it can't run again.
    pub fn enter(variant: u8, already_optimized: bool, carried: ?Upgrade) Self {
        return .{
            .variant = variant,
            .pm_x = 60.0,
            .pm_vx = 0,
            .facing_right = true,
            .moving = false,
            .anim_frame = 0,
            .anim_timer = 0,
            .script_state = if (already_optimized) .done else .idle,
            .script_timer = 0,
            .lines_shown = if (already_optimized) script_lines.len else 0,
            .heat = if (already_optimized) 0 else 1,
            .disk = carried,
            .install_state = .idle,
            .install_timer = 0,
            .thumbs_up_left = 0,
        };
    }

    fn inDoorZone(self: *const Self) bool {
        return self.pm_x < DOOR_ZONE_MAX_X;
    }

    fn inTerminalZone(self: *const Self) bool {
        return self.pm_x >= TERMINAL_ZONE_MIN_X;
    }

    fn inKioskZone(self: *const Self) bool {
        return self.pm_x >= KIOSK_ZONE_MIN_X and self.pm_x <= KIOSK_ZONE_MAX_X;
    }

    pub fn update(self: *Self, dt: f32, input: controls.FrameInput) RoomEvents {
        var events = RoomEvents{};

        // Walk left/right — no gravity, no jumping, clamped to the room.
        if (input.move_x < 0) self.facing_right = false;
        if (input.move_x > 0) self.facing_right = true;
        self.pm_vx = config.GROUND_MOMENTUM.apply(self.pm_vx, input.move_x * config.ROOM_WALK_SPEED, dt);
        const new_x = self.pm_x + self.pm_vx * dt;
        self.pm_x = std.math.clamp(new_x, PM_MIN_X, PM_MAX_X);
        if (self.pm_x != new_x) self.pm_vx = 0; // walked into a wall

        // Walk in step with the ground covered; breathe at rest.
        const moving = input.move_x != 0 or self.pm_vx != 0;
        if (moving != self.moving) {
            self.moving = moving;
            self.anim_frame = 0;
            self.anim_timer = 0;
        }
        const count: u8 = if (moving) pm_sprite.CYCLE_FRAMES else pm_sprite.IDLE_TICKS;
        self.anim_timer += if (moving) @abs(self.pm_vx) * dt / WALK_FRAME_DISTANCE else dt / config.PLAYER_IDLE_TICK;
        while (self.anim_timer >= 1) {
            self.anim_timer -= 1;
            self.anim_frame = (self.anim_frame + 1) % count;
        }

        // Thumbs up once he is standing still. Walking off cuts it short.
        if (self.thumbs_up_left > 0) {
            if (!moving) {
                self.thumbs_up_left -= dt;
            } else if (self.thumbs_up_left < config.THUMBS_UP_TIME) {
                self.thumbs_up_left = 0;
            }
        }

        // An optimized room cools down gradually.
        if (self.script_state == .done) self.heat = @max(self.heat - dt / config.ROOM_COOL_TIME, 0);

        // Reveal the script one line per interval; finish once past the last.
        if (self.script_state == .running) {
            self.script_timer += dt;
            if (self.script_timer >= config.SCRIPT_LINE_INTERVAL) {
                self.script_timer -= config.SCRIPT_LINE_INTERVAL;
                if (self.lines_shown < script_lines.len) {
                    self.lines_shown += 1;
                } else {
                    self.script_state = .done;
                    events.script_finished = true; // fired exactly once
                }
            }
        }

        // The install keeps going wherever PM is in the room.
        if (self.install_state == .installing) {
            self.install_timer += dt;
            if (self.install_timer >= config.DISK_INSTALL_TIME) {
                self.install_state = .done;
                events.upgrade_installed = self.disk; // fired exactly once
                self.thumbs_up_left = config.THUMBS_UP_TIME;
            }
        }

        // Interactions. The door, kiosk, and terminal zones never overlap.
        if (input.submit_pressed) {
            if (self.inDoorZone()) {
                events.exit_requested = true;
            } else if (self.inKioskZone() and self.disk != null and self.install_state == .idle) {
                self.install_state = .installing;
                self.install_timer = 0;
            } else if (self.inTerminalZone() and self.script_state == .idle) {
                self.script_state = .running;
                self.script_timer = 0;
                self.lines_shown = 1; // "$ ./optimize.sh" shows immediately
            }
        }

        return events;
    }

    pub fn render(self: *const Self, player_texture: ?rl.Texture2D, room_texture: ?rl.Texture2D, time: f32, has_gamepad: bool) void {
        const pal = paletteFor(self.variant);
        const chaos = self.script_state != .done;

        renderShell(room_texture, pal);
        self.renderDecor(room_texture, pal, time, chaos);
        self.renderRacks(room_texture, pal, time, chaos);
        renderDoor(room_texture, pal);
        self.renderKiosk(room_texture, pal, time);
        self.renderTerminal(room_texture, time);
        self.renderPM(player_texture);
        self.renderHints(has_gamepad);
        self.renderResultCard(has_gamepad);
    }

    /// Wall, floor and ceiling, which cover the whole screen.
    fn renderShell(texture: ?rl.Texture2D, pal: Palette) void {
        const floor: i32 = @intFromFloat(FLOOR_Y);
        rl.drawRectangle(0, 0, config.GAME_WIDTH, floor, pal.wall);
        rl.drawRectangle(0, floor, config.GAME_WIDTH, config.GAME_HEIGHT - floor, pal.floor);

        // The art is mid-gray, so its tints are brighter than the colors they come out as.
        room_sprite.tile(texture, .wall, 0, 0, 10, 5, brighten(pal.wall, 1.7));
        room_sprite.tile(texture, .floor, 0, floor, 10, 1, brighten(pal.floor, 2.9));
        // Darker toward the ceiling, so the furniture stands out below.
        rl.drawRectangleGradientV(0, 0, config.GAME_WIDTH, 300, rl.Color{ .r = 0, .g = 0, .b = 0, .a = 120 }, rl.Color.blank);
        rl.drawRectangle(0, floor, config.GAME_WIDTH, 2, pal.accent);
    }

    /// Server racks with rows of lights (chaotic flicker → ordered chase).
    fn renderRacks(self: *const Self, texture: ?rl.Texture2D, pal: Palette, time: f32, chaos: bool) void {
        // Variant 0 gets a third rack; the others get two (their signature decor
        // fills the extra space).
        const rack_count: i32 = if (self.variant == 0) 3 else 2;
        const spacing: i32 = 130;
        const start_x: i32 = 170;

        var r: i32 = 0;
        while (r < rack_count) : (r += 1) {
            const x = start_x + r * spacing;
            room_sprite.draw(texture, .cables, x, 26, rl.Color.white);
            drawRack(texture, x, pal, time, chaos, r * 97 + 13);
        }
        // Over the tops of the cables.
        room_sprite.tile(texture, .ceiling, 0, 0, 10, 1, brighten(pal.wall, 2.2));
        for (0..10) |i| {
            const x: i32 = @as(i32, @intCast(i)) * 80 + 26;
            rl.drawRectangle(x, 19, 22, 3, pal.accent);
            rl.drawRectangleGradientV(x - 6, 22, 34, 60, withAlpha(pal.accent, 40), withAlpha(pal.accent, 0));
        }
    }

    fn drawRack(texture: ?rl.Texture2D, x: i32, pal: Palette, time: f32, chaos: bool, seed: i32) void {
        const top: i32 = 210;
        room_sprite.draw(texture, .rack, x, top, rl.Color.white);

        // Three lights in the sockets of each of its 15 units.
        for (0..15) |row| {
            for (0..3) |col| {
                const lx = x + 10 + @as(i32, @intCast(col)) * 7;
                const ly = top + 14 + @as(i32, @intCast(row)) * 18;
                const on = lightSignal(time, seed, @intCast(row * 3 + col), chaos, 3.0) >= 0.5;
                if (on) rl.drawRectangle(lx - 2, ly - 2, 8, 8, withAlpha(pal.accent, 70));
                rl.drawRectangle(lx, ly, 4, 4, if (on) pal.accent else term_dim);
                if (on) rl.drawRectangle(lx + 1, ly + 1, 2, 2, withAlpha(rl.Color.white, 170));
            }
        }
    }

    /// One signature decor element per variant, everything else shared.
    fn renderDecor(self: *const Self, texture: ?rl.Texture2D, pal: Palette, time: f32, chaos: bool) void {
        switch (self.variant) {
            0 => {}, // Motherboard — a third rack instead
            1 => {
                // Cooling Bay — two wall-mounted spinning fans.
                for ([_]i32{ 430, 560 }) |cx| {
                    room_sprite.draw(texture, .fan, cx - 44, 106, rl.Color.white);
                    room_sprite.drawBlades(texture, @floatFromInt(cx), 150, @mod(time * 230.0, 360.0));
                }
            },
            2 => {
                // Core Chamber — two glowing energy conduits.
                for ([_]i32{ 392, 452 }) |x| {
                    room_sprite.tile(texture, .conduit, x, 0, 1, 5, rl.Color.white);
                    const glow = lightSignal(time, x, 0, chaos, 1.5);
                    // Between the brackets, which are 14 tall and 50 apart.
                    for (0..10) |i| {
                        const y: i32 = @as(i32, @intCast(i)) * 50 + 18;
                        const h = @min(36, @as(i32, @intFromFloat(FLOOR_Y)) - y);
                        rl.drawRectangle(x + 9, y, 22, h, withAlpha(pal.accent, @intFromFloat(60.0 + glow * 110.0)));
                        rl.drawRectangle(x + 15, y, 10, h, withAlpha(pal.accent, @intFromFloat(110.0 + glow * 140.0)));
                        rl.drawRectangle(x + 18, y, 4, h, withAlpha(rl.Color.white, @intFromFloat(60.0 + glow * 150.0)));
                    }
                }
            },
            3 => {
                // Silicon Ascent — a relay mast with a blinking beacon.
                const x: i32 = 418;
                const y: i32 = 88;
                room_sprite.draw(texture, .mast, x, y, rl.Color.white);
                const beacon_on = lightSignal(time, 7, 0, chaos, 2.0) >= 0.5;
                if (beacon_on) {
                    rl.drawCircle(x + 28, y + 8, 20, withAlpha(pal.accent, 50));
                    rl.drawCircle(x + 28, y + 8, 13, withAlpha(pal.accent, 70));
                }
                rl.drawRectangle(x + 24, y + 4, 9, 9, if (beacon_on) pal.accent else term_dim);
            },
            4 => {
                // The Rollback - the commit history on a wall screen: main, and a branch
                // that was merged back in.
                const x: i32 = 408;
                const y: i32 = 96;
                rl.drawRectangle(x, y, 84, 124, .{ .r = 70, .g = 56, .b = 42, .a = 255 });
                rl.drawRectangle(x + 4, y + 4, 76, 116, .{ .r = 14, .g = 12, .b = 12, .a = 255 });
                const branch = rl.Color{ .r = 98, .g = 190, .b = 170, .a = 255 };
                const main_x: f32 = @floatFromInt(x + 28);
                const top: f32 = @floatFromInt(y + 16);
                rl.drawLineEx(.{ .x = main_x, .y = top }, .{ .x = main_x, .y = top + 92 }, 3, withAlpha(pal.accent, 150));
                rl.drawLineEx(.{ .x = main_x, .y = top + 23 }, .{ .x = main_x + 28, .y = top + 46 }, 3, withAlpha(branch, 150));
                rl.drawLineEx(.{ .x = main_x + 28, .y = top + 46 }, .{ .x = main_x, .y = top + 69 }, 3, withAlpha(branch, 150));
                for (0..6) |i| {
                    const merged = i == 5;
                    const cx = main_x + @as(f32, if (merged) 28 else 0);
                    const cy = top + (if (merged) @as(f32, 46) else @as(f32, @floatFromInt(i)) * 23);
                    const lit = lightSignal(time, 11, @intCast(i), chaos, 2.5) >= 0.5;
                    const color = if (merged) branch else pal.accent;
                    if (lit) rl.drawCircleV(.{ .x = cx, .y = cy }, 9, withAlpha(color, 70));
                    rl.drawCircleV(.{ .x = cx, .y = cy }, 5, if (lit) color else withAlpha(color, 110));
                }
            },
            else => {
                // Thermal Runaway - a big thermometer, in the red until the script is
                // done. Then it sinks from red through amber to blue.
                const x: i32 = 424;
                const y: i32 = 78;
                const height: i32 = 148;
                rl.drawRectangle(x, y, 60, height, .{ .r = 72, .g = 48, .b = 44, .a = 255 });
                rl.drawRectangle(x + 4, y + 4, 52, height - 8, .{ .r = 16, .g = 11, .b = 12, .a = 255 });
                const heat = self.heat * self.heat * (3 - 2 * self.heat); // eases in and out
                const hot = rl.Color{ .r = 255, .g = 66, .b = 40, .a = 255 };
                const warm = rl.Color{ .r = 255, .g = 190, .b = 90, .a = 255 };
                const cool = rl.Color{ .r = 110, .g = 215, .b = 235, .a = 255 };
                const color = if (heat > 0.5) rl.colorLerp(warm, hot, heat * 2 - 1) else rl.colorLerp(cool, warm, heat * 2);
                const tube_top = y + 14;
                const bulb_y = y + height - 24;
                const level: f32 = 0.3 + heat * (0.56 + 0.1 * lightSignal(time, 5, 0, true, 1)); // jitters while hot
                const filled: i32 = @intFromFloat(level * @as(f32, @floatFromInt(bulb_y - tube_top)));
                rl.drawRectangle(x + 17, tube_top, 10, bulb_y - tube_top, .{ .r = 52, .g = 44, .b = 48, .a = 255 });
                rl.drawRectangle(x + 17, bulb_y - filled, 10, filled, color);
                rl.drawCircle(x + 22, bulb_y, 16, withAlpha(color, 60));
                rl.drawCircle(x + 22, bulb_y, 12, color);
                for (0..8) |i| {
                    const tick_y = tube_top + 4 + @as(i32, @intCast(i)) * 12;
                    rl.drawRectangle(x + 32, tick_y, if (i % 2 == 0) 14 else 8, 2, if (i < 2) rl.Color{ .r = 255, .g = 90, .b = 60, .a = 255 } else withAlpha(rl.Color.white, 110));
                }
            },
        }
    }

    /// Left-edge doorway PM walks back through to the level.
    fn renderDoor(texture: ?rl.Texture2D, pal: Palette) void {
        const x: i32 = 20;
        const y: i32 = 368;
        room_sprite.draw(texture, .door, x, y, rl.Color.white);
        drawCenteredText("EXIT", x + 32, y + 3, 10, pal.accent);
    }

    /// The upgrade terminal, in the gap between the door and the first rack. Its
    /// screen sits higher than PM's head so he never hides it while using it.
    fn renderKiosk(self: *const Self, texture: ?rl.Texture2D, pal: Palette, time: f32) void {
        const x: i32 = 92;
        const y: i32 = 374;
        const cx = x + 38;
        room_sprite.draw(texture, .kiosk, x, y, rl.Color.white);
        drawCenteredText("UPGRADE", cx, y - 14, 10, pal.accent);

        const disk = self.disk orelse {
            drawCenteredText("NO DISK", cx, y + 17, 10, term_dim);
            return;
        };
        const disk_color = config.upgradeColor(disk);

        switch (self.install_state) {
            .idle => if (@sin(time * 6.0) > 0.0) {
                drawCenteredText("INSERT", cx, y + 11, 10, disk_color);
                drawCenteredText("DISK", cx, y + 23, 10, disk_color);
            },
            .installing => {
                const bar_w: i32 = 52;
                const progress = @min(self.install_timer / config.DISK_INSTALL_TIME, 1.0);
                const fill: i32 = @intFromFloat(progress * @as(f32, @floatFromInt(bar_w - 4)));
                rl.drawRectangleLines(cx - bar_w / 2, y + 16, bar_w, 12, disk_color);
                rl.drawRectangle(cx - bar_w / 2 + 2, y + 18, fill, 8, disk_color);
            },
            .done => drawCenteredText("INSTALLED", cx, y + 17, 10, term_green),
        }

        // The inserted disk's edge, showing in the slot.
        if (self.install_state != .idle) {
            rl.drawRectangle(cx - 11, y + 56, 22, 3, disk_color);
        }
    }

    /// What the new upgrade does, shown while PM is at the kiosk that installed it.
    /// Hack and Force Stomp have controls of their own, so their cards name them.
    fn renderResultCard(self: *const Self, has_gamepad: bool) void {
        const disk = self.disk orelse return;
        if (self.install_state != .done or !self.inKioskZone()) return;

        const w: i32 = 420;
        const has_control = disk == .hack or disk == .force_stomp;
        const h: i32 = if (has_control) 112 else 84;
        const cx: i32 = config.SCREEN_WIDTH / 2;
        const x = cx - w / 2;
        const y: i32 = 110;
        const accent = config.upgradeColor(disk);

        rl.drawRectangle(x, y, w, h, rl.Color{ .r = 8, .g = 12, .b = 16, .a = 235 });
        rl.drawRectangleLines(x, y, w, h, accent);
        drawCenteredText(disk.fileName(), cx, y + 14, 26, accent);
        drawCenteredText(disk.description(), cx, y + 50, 20, rl.Color.white);

        if (disk == .hack) {
            var buf: [96]u8 = undefined;
            const control = if (touch.isActive())
                "Tap a highlighted platform to hack it"
            else
                std.fmt.bufPrintZ(&buf, "Press {s} to hack", .{controls.getActionPrompt(.hack, has_gamepad)}) catch "";
            drawCenteredText(control, cx, y + 80, 20, config.HUD_COLOR);
        } else if (disk == .force_stomp) {
            var buf: [96]u8 = undefined;
            const control = if (touch.isActive())
                "Swipe down in mid-air"
            else
                std.fmt.bufPrintZ(&buf, "Press {s} in mid-air", .{controls.getActionPrompt(.slam, has_gamepad)}) catch "";
            drawCenteredText(control, cx, y + 80, 20, config.HUD_COLOR);
        }
    }

    /// The desk and big monitor at the right side of the room.
    fn renderTerminal(self: *const Self, texture: ?rl.Texture2D, time: f32) void {
        const x: i32 = 506;
        const y: i32 = 230;
        room_sprite.draw(texture, .desk, x, y, rl.Color.white);
        rl.drawRectangle(x + 238, y + 232, 10, 4, if (self.script_state == .done) term_green else rl.Color{ .r = 255, .g = 170, .b = 50, .a = 255 });

        const screen_x = x + 22;
        const screen_y = y + 18;
        const screen_w: i32 = 234;
        if (self.script_state != .idle) { // the glass lights up with the text on it
            rl.drawRectangle(screen_x + 1, screen_y + 1, screen_w - 2, 204, withAlpha(term_green, 14));
        }

        // Scrolling script output. raylib does not wrap, so pick the largest font
        // size at which even the widest line stays inside the bezel — that keeps
        // the longest line ("...DEGRADED") on screen no matter how the script text
        // is edited later.
        const inner_w = screen_w - 20; // 8px left pad + a right margin off the bezel
        var fs: i32 = 11;
        while (fs > 7 and widestScriptLine(fs) > inner_w) : (fs -= 1) {}
        const line_h = fs + 5;

        var ty: i32 = screen_y + 8;
        for (script_lines[0..self.lines_shown]) |line| {
            rl.drawText(line, screen_x + 8, ty, fs, term_green);
            ty += line_h;
        }
        if (self.script_state == .idle) rl.drawText("$", screen_x + 8, ty, fs, term_green);

        // Blinking cursor until the script is done.
        if (self.script_state != .done and @sin(time * 6.0) > 0.0) {
            rl.drawText("_", screen_x + (if (self.script_state == .idle) @as(i32, 18) else 8), ty, fs, term_green);
        }
    }

    fn givingThumbsUp(self: *const Self) bool {
        return self.thumbs_up_left > 0 and !self.moving;
    }

    fn pmPose(self: *const Self) pm_sprite.Pose {
        if (self.moving) return .{ .walk = self.anim_frame };
        if (self.givingThumbsUp()) return .{ .thumbs_up = 1 - self.thumbs_up_left / config.THUMBS_UP_TIME };
        return .{ .idle = self.anim_frame };
    }

    fn renderPM(self: *const Self, player_texture: ?rl.Texture2D) void {
        if (player_texture) |tex| {
            // Whole pixels, so the art stays sharp.
            const feet = rl.Vector2{ .x = @round(self.pm_x), .y = FLOOR_Y };
            // Never mirrored for the thumbs up, where he faces the player.
            const facing_right = self.facing_right or self.givingThumbsUp();
            pm_sprite.draw(tex, self.pmPose(), feet, facing_right, 1, rl.Color.white);
        } else {
            rl.drawRectangleRec(.{ .x = self.pm_x - PM_W / 2.0, .y = FLOOR_Y - PM_H, .width = PM_W, .height = PM_H }, config.PLAYER_COLOR);
        }
    }

    fn renderHints(self: *const Self, has_gamepad: bool) void {
        const prompt = controls.getActionPrompt(.submit, has_gamepad);

        // Don't send PM back to the level while he still has a disk to install.
        if (self.script_state == .done) {
            const disk_pending = self.disk != null and self.install_state != .done;
            drawCenteredHint(if (!disk_pending)
                "System updated! Return to the level"
            else if (self.install_state == .installing)
                "System updated! Wait for the upgrade to install"
            else
                "System updated! Insert your disk at the upgrade terminal", 40);
        }

        if (self.inDoorZone()) {
            var buf: [128]u8 = undefined;
            const hint = if (self.install_state == .installing)
                std.fmt.bufPrintZ(&buf, "Press {s} to exit and cancel the install", .{prompt}) catch "Press to exit"
            else
                std.fmt.bufPrintZ(&buf, "Press {s} to exit", .{prompt}) catch "Press to exit";
            drawCenteredHint(hint, 120);
        } else if (self.inKioskZone() and self.install_state == .idle) {
            if (self.disk) |disk| {
                var buf: [128]u8 = undefined;
                const hint = std.fmt.bufPrintZ(&buf, "Press {s} to insert {s}", .{ prompt, disk.fileName() }) catch "Press to insert the disk";
                drawCenteredHint(hint, 120);
            }
        } else if (self.inTerminalZone() and self.script_state == .idle) {
            var buf: [128]u8 = undefined;
            const hint = std.fmt.bufPrintZ(&buf, "Press {s} to run optimize.sh", .{prompt}) catch "Press to run optimize.sh";
            drawCenteredHint(hint, 120);
        }
    }
};

/// Width of the widest script line at `fs`, used to size the terminal text.
fn widestScriptLine(fs: i32) i32 {
    var widest: i32 = 0;
    for (script_lines) |line| {
        const w = rl.measureText(line, fs);
        if (w > widest) widest = w;
    }
    return widest;
}

fn withAlpha(color: rl.Color, alpha: u8) rl.Color {
    return .{ .r = color.r, .g = color.g, .b = color.b, .a = alpha };
}

fn brighten(color: rl.Color, amount: f32) rl.Color {
    const scale = struct {
        fn channel(value: u8, by: f32) u8 {
            return @intFromFloat(@min(@as(f32, @floatFromInt(value)) * by, 255.0));
        }
    }.channel;
    return .{ .r = scale(color.r, amount), .g = scale(color.g, amount), .b = scale(color.b, amount), .a = color.a };
}

fn drawCenteredText(text: [:0]const u8, cx: i32, y: i32, size: i32, color: rl.Color) void {
    rl.drawText(text, cx - @divTrunc(rl.measureText(text, size), 2), y, size, color);
}

/// Screen-space hint box (dark rounded background + centered text), matching the
/// in-level hint style.
fn drawCenteredHint(text: [:0]const u8, y: i32) void {
    const fs: i32 = 18;
    const tw = rl.measureText(text, fs);
    const pad: i32 = 10;
    const x = @divTrunc(config.SCREEN_WIDTH - tw, 2);

    var bg = rl.Color.black;
    bg.a = 180;
    rl.drawRectangle(x - pad, y - 5, tw + pad * 2, 30, bg);
    rl.drawText(text, x, y, fs, config.HUD_COLOR);
}

const AT_DOOR: f32 = 60.0;
const AT_KIOSK: f32 = 140.0;
const AT_TERMINAL: f32 = 600.0;

fn testInput(submit: bool) controls.FrameInput {
    return .{
        .move_x = 0,
        .jump_pressed = false,
        .jump_down = false,
        .run_down = false,
        .submit_pressed = submit,
        .pause_pressed = false,
        .restart_pressed = false,
        .hack_pressed = false,
        .slam_pressed = false,
        .has_gamepad = false,
        .gamepad_name = null,
    };
}

/// Press submit at `x`, then let `seconds` pass. Counts the events along the way.
fn testVisit(room: *ServerRoom, x: f32, seconds: f32) struct { scripts: u32, installs: u32, exits: u32 } {
    const dt: f32 = 1.0 / 60.0;
    var scripts: u32 = 0;
    var installs: u32 = 0;
    var exits: u32 = 0;
    var elapsed: f32 = 0;
    room.pm_x = x;
    while (elapsed < seconds) : (elapsed += dt) {
        const events = room.update(dt, testInput(elapsed == 0));
        if (events.script_finished) scripts += 1;
        if (events.upgrade_installed != null) installs += 1;
        if (events.exit_requested) exits += 1;
    }
    return .{ .scripts = scripts, .installs = installs, .exits = exits };
}

test "an already optimized room never finishes the script again" {
    var room = ServerRoom.enter(0, true, .hack);
    try std.testing.expectEqual(ScriptState.done, room.script_state);
    try std.testing.expectEqual(script_lines.len, room.lines_shown);

    const seen = testVisit(&room, AT_TERMINAL, 10.0);
    try std.testing.expectEqual(@as(u32, 0), seen.scripts);
    try std.testing.expectEqual(ScriptState.done, room.script_state);
}

test "the room cools down gradually once the script is done" {
    var room = ServerRoom.enter(5, false, null);
    while (room.script_state != .done) {
        try std.testing.expectEqual(@as(f32, 1), room.heat);
        _ = testVisit(&room, AT_TERMINAL, 0.01); // a single frame
    }
    try std.testing.expect(room.heat > 0.95);
    _ = testVisit(&room, AT_TERMINAL, config.ROOM_COOL_TIME / 2);
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), room.heat, 0.05);
    _ = testVisit(&room, AT_TERMINAL, config.ROOM_COOL_TIME);
    try std.testing.expectEqual(@as(f32, 0), room.heat);

    // Coming back later, it is already cool.
    try std.testing.expectEqual(@as(f32, 0), ServerRoom.enter(5, true, null).heat);
}

test "a full install is reported exactly once, and the kiosk won't take the disk again" {
    var room = ServerRoom.enter(0, false, .hack);
    try std.testing.expectEqual(@as(u32, 0), testVisit(&room, AT_KIOSK, config.DISK_INSTALL_TIME - 0.1).installs);
    try std.testing.expectEqual(InstallState.installing, room.install_state);

    // Submitting again near the end must not restart it.
    try std.testing.expectEqual(@as(u32, 1), testVisit(&room, AT_KIOSK, 0.2).installs);
    try std.testing.expectEqual(@as(u32, 0), testVisit(&room, AT_KIOSK, 5.0).installs);
    try std.testing.expectEqual(InstallState.done, room.install_state);
}

test "script finish, install finish, and exit are all reported on the same frame" {
    var room = ServerRoom.enter(0, false, .extra_hp);
    room.script_state = .running;
    room.lines_shown = script_lines.len;
    room.script_timer = config.SCRIPT_LINE_INTERVAL;
    room.install_state = .installing;
    room.install_timer = config.DISK_INSTALL_TIME;
    room.pm_x = AT_DOOR;

    const events = room.update(0.01, testInput(true));
    try std.testing.expect(events.script_finished);
    try std.testing.expectEqual(@as(?Upgrade, .extra_hp), events.upgrade_installed);
    try std.testing.expect(events.exit_requested);
}

test "script and install run side by side" {
    var room = ServerRoom.enter(0, false, .extra_hp);
    _ = testVisit(&room, AT_KIOSK, 0.5);
    const seen = testVisit(&room, AT_TERMINAL, 10.0);
    try std.testing.expectEqual(@as(u32, 1), seen.installs);
    try std.testing.expectEqual(@as(u32, 1), seen.scripts);
}

test "submit at the kiosk with no disk does nothing" {
    var room = ServerRoom.enter(0, false, null);
    const seen = testVisit(&room, AT_KIOSK, 5.0);
    try std.testing.expectEqual(@as(u32, 0), seen.scripts + seen.installs + seen.exits);
    try std.testing.expectEqual(InstallState.idle, room.install_state);
    try std.testing.expectEqual(ScriptState.idle, room.script_state);
}

test "PM gives one thumbs up for a new upgrade, once he is standing still" {
    const dt: f32 = 1.0 / 60.0;
    var walk = testInput(false);
    walk.move_x = 1;

    // Standing at the kiosk: it starts at once and lasts THUMBS_UP_TIME.
    var room = ServerRoom.enter(0, false, .hack);
    _ = testVisit(&room, AT_KIOSK, config.DISK_INSTALL_TIME - 0.1);
    try std.testing.expect(room.pmPose() == .idle);
    _ = testVisit(&room, AT_KIOSK, 0.2);
    try std.testing.expect(room.pmPose() == .thumbs_up);
    _ = testVisit(&room, AT_KIOSK, config.THUMBS_UP_TIME);
    try std.testing.expect(room.pmPose() == .idle);

    // Walking when the install finishes: he waits until he stops.
    room = ServerRoom.enter(0, false, .hack);
    _ = testVisit(&room, AT_KIOSK, config.DISK_INSTALL_TIME - 0.1);
    for (0..30) |_| _ = room.update(dt, walk);
    try std.testing.expectEqual(InstallState.done, room.install_state);
    try std.testing.expect(room.pmPose() == .walk);
    for (0..30) |_| _ = room.update(dt, testInput(false));
    try std.testing.expect(room.pmPose() == .thumbs_up);

    // Walking off partway through ends it for good.
    for (0..5) |_| _ = room.update(dt, walk);
    try std.testing.expect(room.pmPose() == .walk);
    for (0..30) |_| _ = room.update(dt, testInput(false));
    try std.testing.expect(room.pmPose() == .idle);
}
