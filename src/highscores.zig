//! The top ten scores: the table itself, where it is kept between sessions, and the keypad
//! a player enters their initials with.
//!
//! Scores stay on the player's own device: a small file in the user's app data folder on
//! desktop, and the browser's localStorage on web. Not being able to read or write them never
//! gets in the way of the game; the table then just lasts until it closes.

const std = @import("std");
const builtin = @import("builtin");
const rl = @import("raylib");
const config = @import("config.zig");
const controls = @import("controls.zig");

const is_web = builtin.target.os.tag == .emscripten;

pub const MAX_SCORES = 10;
pub const INITIALS = 3;

const app_folder = "Programmer_Man";
const file_name = "highscores.txt";
/// "AAA 2147483647," for every row.
const MAX_SAVE_SIZE = MAX_SCORES * (INITIALS + 1 + 10 + 1);

extern fn emscripten_run_script(script: [*:0]const u8) void;
extern fn emscripten_run_script_string(script: [*:0]const u8) ?[*:0]const u8;

const gold = rl.Color{ .r = 255, .g = 205, .b = 60, .a = 255 };
const green = rl.Color{ .r = 0, .g = 255, .b = 128, .a = 255 };
const dim = rl.Color{ .r = 110, .g = 130, .b = 125, .a = 255 };

const Entry = struct { initials: [INITIALS]u8, score: i32 };

pub const HighScores = struct {
    /// Best first; only the first `count` are in use.
    entries: [MAX_SCORES]Entry = undefined,
    count: usize = 0,
    /// The row the last run earned, highlighted until the next run starts.
    latest: ?usize = null,
    /// Off in tests, so they never touch the player's real scores.
    persist: bool = false,

    /// The scores saved on this device, or an empty table.
    pub fn load() HighScores {
        var scores = HighScores{ .persist = true };
        if (is_web) {
            const saved = emscripten_run_script_string(
                "(function(){try{return localStorage.getItem('programmer_man.highscores')||''}catch(e){return ''}})()",
            ) orelse return scores;
            scores.parse(std.mem.span(saved));
        } else {
            var buf: [1024]u8 = undefined;
            scores.parse(readFile(&buf) catch return scores);
        }
        return scores;
    }

    pub fn save(self: *const HighScores) void {
        if (!self.persist) return;
        var buf: [MAX_SAVE_SIZE]u8 = undefined;
        const text = self.format(&buf);
        if (is_web) {
            // Only letters, digits, '_', ' ' and ',' get this far, so it needs no escaping.
            var script: [MAX_SAVE_SIZE + 128]u8 = undefined;
            emscripten_run_script(std.fmt.bufPrintZ(
                &script,
                "try{{localStorage.setItem('programmer_man.highscores','{s}')}}catch(e){{}}",
                .{text},
            ) catch return);
        } else {
            writeFile(text) catch |err| std.log.warn("could not save the high scores: {s}", .{@errorName(err)});
        }
    }

    /// Put a score in the table with its initials still blank. Returns its row, or null if it
    /// didn't make the list. An equal score that was there first stays ahead.
    pub fn add(self: *HighScores, score: i32) ?usize {
        if (score <= 0) return null;
        var row = self.count;
        while (row > 0 and self.entries[row - 1].score < score) row -= 1;
        if (row == MAX_SCORES) return null;

        if (self.count < MAX_SCORES) self.count += 1;
        var i = self.count - 1;
        while (i > row) : (i -= 1) self.entries[i] = self.entries[i - 1];
        self.entries[row] = .{ .initials = [_]u8{'_'} ** INITIALS, .score = score };
        self.latest = row;
        return row;
    }

    /// Anything that isn't a proper "AAA 1234" row is skipped.
    fn parse(self: *HighScores, text: []const u8) void {
        var rows = std.mem.tokenizeAny(u8, text, ",\r\n");
        next_row: while (rows.next()) |row| {
            if (row.len < INITIALS + 2 or row[INITIALS] != ' ') continue;
            for (row[0..INITIALS]) |c| if (!std.ascii.isAlphanumeric(c) and c != '_') continue :next_row;
            const score = std.fmt.parseInt(i32, row[INITIALS + 1 ..], 10) catch continue;
            const at = self.add(score) orelse continue;
            self.entries[at].initials = row[0..INITIALS].*;
        }
        self.latest = null;
    }

    fn format(self: *const HighScores, buf: *[MAX_SAVE_SIZE]u8) []const u8 {
        var stream = std.io.fixedBufferStream(buf);
        for (self.entries[0..self.count]) |entry| {
            stream.writer().print("{s} {d},", .{ entry.initials, entry.score }) catch unreachable; // sized to fit
        }
        return stream.getWritten();
    }

    /// Draw all ten rows, centered, with the first at `y`. Places nobody has earned are dashes.
    /// `blink_slot` is the initial being entered in the latest row, if any.
    pub fn render(self: *const HighScores, y: i32, row_height: i32, size: i32, blink_slot: ?usize) void {
        const center = config.GAME_WIDTH / 2;
        for (0..MAX_SCORES) |i| {
            const row_y = y + @as(i32, @intCast(i)) * row_height;
            const filled = i < self.count;
            const latest = filled and self.latest == i;
            const color = if (latest) gold else if (filled) green else dim;

            var buf: [16]u8 = undefined;
            const rank = std.fmt.bufPrintZ(&buf, "{d}.", .{i + 1}) catch unreachable;
            rl.drawText(rank, center - 110 - rl.measureText(rank, size), row_y, size, color);

            // One cell per letter, since the font isn't monospaced.
            const initials = if (filled) self.entries[i].initials else [_]u8{'-'} ** INITIALS;
            for (initials, 0..) |c, slot| {
                if (latest and blink_slot == slot and @mod(rl.getTime(), 0.6) < 0.25) continue;
                const letter = [_:0]u8{c};
                const cell = center - 64 + @as(i32, @intCast(slot)) * size;
                rl.drawText(&letter, cell - @divTrunc(rl.measureText(&letter, size), 2), row_y, size, color);
            }

            const score = std.fmt.bufPrintZ(&buf, "{d}", .{if (filled) self.entries[i].score else 0}) catch unreachable;
            rl.drawText(score, center + 150 - rl.measureText(score, size), row_y, size, color);
        }
    }
};

fn openFolder() !std.fs.Dir {
    const path = try std.fs.getAppDataDir(std.heap.page_allocator, app_folder);
    defer std.heap.page_allocator.free(path);
    return std.fs.cwd().makeOpenPath(path, .{});
}

fn readFile(buf: []u8) ![]const u8 {
    var folder = try openFolder();
    defer folder.close();
    return folder.readFile(file_name, buf);
}

fn writeFile(text: []const u8) !void {
    var folder = try openFolder();
    defer folder.close();
    try folder.writeFile(.{ .sub_path = file_name, .data = text });
}

// ---------------------------------------------------------------------------
// Keypad
// ---------------------------------------------------------------------------

/// Three rows of letters and digits, with DEL and DONE below. A keyboard can simply type; a
/// controller moves the highlight; a mouse or finger presses the keys.
pub const Keypad = struct {
    initials: [INITIALS]u8 = [_]u8{'_'} ** INITIALS,
    len: usize = 0,
    key: usize = 0, // highlighted: an index into `letters`, or DEL or DONE

    const letters = "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789";
    const COLUMNS = 12;
    const DEL = letters.len;
    const DONE = letters.len + 1;

    /// Returns true once all the initials are in and the player has confirmed them.
    pub fn update(self: *Keypad, input: controls.InitialsInput, pointer: ?rl.Vector2, pointer_pressed: bool) bool {
        for (input.typed) |c| if (c != 0) self.enter(c);
        if (input.erase) self.erase();
        self.move(input.step_x, input.step_y);

        var pick = input.pick;
        if (pointer) |p| {
            for (0..DONE + 1) |key| {
                if (!rl.checkCollisionPointRec(p, keyRect(key))) continue;
                self.key = key;
                if (pointer_pressed) pick = true;
            }
        }
        if (!pick) return false;

        switch (self.key) {
            DEL => self.erase(),
            DONE => return self.len == INITIALS,
            else => self.enter(letters[self.key]),
        }
        return false;
    }

    fn enter(self: *Keypad, letter: u8) void {
        if (self.len == INITIALS) return;
        self.initials[self.len] = letter;
        self.len += 1;
        if (self.len == INITIALS) self.key = DONE;
    }

    fn erase(self: *Keypad) void {
        if (self.len == 0) return;
        self.len -= 1;
        self.initials[self.len] = '_';
    }

    /// Sideways wraps around; up and down stop at the edges.
    fn move(self: *Keypad, step_x: i32, step_y: i32) void {
        if (step_x != 0) {
            if (self.key >= DEL) {
                self.key = if (self.key == DEL) DONE else DEL;
            } else {
                const column: i32 = @intCast(self.key % COLUMNS);
                self.key = self.key - self.key % COLUMNS + @as(usize, @intCast(@mod(column + step_x, COLUMNS)));
            }
        }
        if (step_y < 0) {
            if (self.key >= DEL) {
                self.key = letters.len - COLUMNS + @as(usize, if (self.key == DEL) 4 else 7);
            } else if (self.key >= COLUMNS) self.key -= COLUMNS;
        } else if (step_y > 0 and self.key < DEL) {
            self.key = if (self.key + COLUMNS < letters.len) self.key + COLUMNS else if (self.key % COLUMNS < COLUMNS / 2) DEL else DONE;
        }
    }

    fn keyRect(key: usize) rl.Rectangle {
        const top = 384;
        const pitch_y = 52;
        if (key >= DEL) return .{ .x = if (key == DEL) 232 else 408, .y = top + 3 * pitch_y, .width = 160, .height = 46 };
        return .{
            .x = 64 + 56 * @as(f32, @floatFromInt(key % COLUMNS)) + 3,
            .y = top + pitch_y * @as(f32, @floatFromInt(key / COLUMNS)),
            .width = 50,
            .height = 46,
        };
    }

    pub fn render(self: *const Keypad) void {
        for (0..DONE + 1) |key| {
            const rect = keyRect(key);
            const usable = if (key == DEL) self.len > 0 else (key == DONE) == (self.len == INITIALS);
            const highlighted = key == self.key;
            const color = if (usable) config.HUD_COLOR else dim;
            const dark = rl.Color{ .r = 16, .g = 34, .b = 32, .a = 255 };
            rl.drawRectangleRec(rect, if (highlighted) color else dark);
            rl.drawRectangleLinesEx(rect, 2, color);

            const letter = [_:0]u8{if (key < letters.len) letters[key] else 0};
            const label: [:0]const u8 = if (key == DEL) "DEL" else if (key == DONE) "DONE" else &letter;
            const size = 24;
            const width: f32 = @floatFromInt(rl.measureText(label, size));
            rl.drawText(label, @intFromFloat(rect.x + (rect.width - width) / 2), @intFromFloat(rect.y + (rect.height - size) / 2), size, if (highlighted) dark else color);
        }
    }
};

test "the table keeps the ten best, best first, and older scores win ties" {
    var scores = HighScores{};
    try std.testing.expectEqual(null, scores.add(0));
    for (1..11) |n| {
        const row = scores.add(@intCast(n * 100)).?;
        try std.testing.expectEqual(0, row); // each beats the last
        scores.entries[row].initials = "OLD".*;
    }
    try std.testing.expectEqual(MAX_SCORES, scores.count);
    try std.testing.expectEqual(null, scores.add(50));
    try std.testing.expectEqual(null, scores.add(100)); // ties with last place

    try std.testing.expectEqual(1, scores.add(900 + 50).?);
    try std.testing.expectEqual(MAX_SCORES, scores.count);
    try std.testing.expectEqual(200, scores.entries[9].score); // 100 fell off
    try std.testing.expectEqual(3, scores.add(900).?);
    try std.testing.expectEqualStrings("OLD", &scores.entries[2].initials);
}

test "scores survive being saved, and damaged rows are skipped" {
    var scores = HighScores{};
    for (0..MAX_SCORES) |i| {
        const row = scores.add(std.math.maxInt(i32) - @as(i32, @intCast(i))).?;
        scores.entries[row].initials = "PM1".*;
    }
    var buf: [MAX_SAVE_SIZE]u8 = undefined;
    var loaded = HighScores{};
    loaded.parse(scores.format(&buf));
    try std.testing.expectEqualSlices(Entry, &scores.entries, &loaded.entries);

    loaded = .{};
    loaded.parse("AAA 100,,BBB,CCC x,D'D 900,EEE -5,FFF 99999999999,junk junk,\r\nGGG 300,");
    try std.testing.expectEqual(2, loaded.count);
    try std.testing.expectEqualStrings("GGG", &loaded.entries[0].initials);
    try std.testing.expectEqualStrings("AAA", &loaded.entries[1].initials);
    try std.testing.expectEqual(null, loaded.latest);
}

test "initials can be typed" {
    var pad = Keypad{};
    try std.testing.expect(!pad.update(.{ .typed = .{ 'M', 'X', 0 } }, null, false));
    try std.testing.expect(!pad.update(.{ .erase = true }, null, false));
    try std.testing.expect(!pad.update(.{ .typed = .{ 'J', 'O', 'Z' } }, null, false)); // one too many
    try std.testing.expectEqualStrings("MJO", &pad.initials);
    try std.testing.expect(pad.update(.{ .pick = true }, null, false));
}

test "initials can be picked with a controller, and need all three" {
    var pad = Keypad{};
    _ = pad.update(.{ .step_x = -1 }, null, false); // wraps from A to L
    _ = pad.update(.{ .step_y = 1, .pick = true }, null, false);
    try std.testing.expectEqualStrings("X__", &pad.initials);
    _ = pad.update(.{ .step_y = 1 }, null, false);
    _ = pad.update(.{ .step_y = 1 }, null, false);
    try std.testing.expectEqual(Keypad.DONE, pad.key);
    try std.testing.expect(!pad.update(.{ .pick = true }, null, false));
    _ = pad.update(.{ .step_y = -1, .pick = true }, null, false);
    _ = pad.update(.{ .pick = true }, null, false);
    try std.testing.expectEqualStrings("X55", &pad.initials);
    try std.testing.expect(pad.update(.{ .pick = true }, null, false));
}

test "every key can be pressed, is on screen, and overlaps no other" {
    for (0..Keypad.DONE + 1) |key| {
        const rect = Keypad.keyRect(key);
        try std.testing.expect(rect.x >= 0 and rect.x + rect.width <= config.GAME_WIDTH);
        try std.testing.expect(rect.y + rect.height <= config.GAME_HEIGHT);
        for (0..key) |other| try std.testing.expect(!rl.checkCollisionRecs(rect, Keypad.keyRect(other)));

        const middle = rl.Vector2{ .x = rect.x + rect.width / 2, .y = rect.y + rect.height / 2 };
        var pad = Keypad{};
        _ = pad.update(.{}, middle, false);
        try std.testing.expectEqual(0, pad.len); // only pointing
        _ = pad.update(.{}, middle, true);
        if (key < Keypad.letters.len) try std.testing.expectEqual(Keypad.letters[key], pad.initials[0]);
    }
}
