//! Gesture touch controls for the web / tablet build (iPad, phones, etc.).
//!
//! Instead of fixed on-screen buttons (which ate the bottom third of the
//! screen), the whole play area is the controller:
//!
//!   * Tap anywhere       -> jump
//!   * Hold & swipe left  -> walk left  (for as long as the finger stays left)
//!   * Hold & swipe right -> walk right
//!   * ...push the swipe further out -> run (the modifier the pad puts on X)
//!   * Swipe down in mid-air -> slam (needs the Force Stomp upgrade)
//!   * Swipe down & hold  -> crouch; drag sideways from there to move while crouched
//!   * Swipe up & hold    -> look up
//!   * Tap the highlighted platform  -> hack it (needs the hack upgrade)
//!
//! Movement is a "relative joystick": each finger remembers where it first
//! touched down, and the character runs in the direction the finger has since
//! been dragged. Releasing back toward the start stops the run. Because raylib's
//! web backend reports every finger separately (getTouchPosition by index), one
//! thumb can hold a run while the other taps to jump at the same time — the
//! multitouch that a browser's single synthesized mouse cannot express.
//!
//! Tap vs. swipe is decided per finger: a finger that never travels past the
//! move deadzone and lifts again quickly is a tap (jump); a finger that crosses
//! the deadzone becomes a move and can no longer fire a jump. Because a tap is
//! only known on release, the jump fires on lift — but to keep jumps full
//! height (the player physics use a held-jump flag for variable height,
//! player.zig) the held flag is latched on for a short window after the tap.
//!
//! A hack has a visible target to aim at, so it needs no such wait: it fires the
//! moment the finger lands, and that finger then does nothing else until it lifts.
//!
//! A small pause button is kept top-right; a touch that starts on it pauses
//! rather than moving/jumping. While the pause menu is up the gestures change
//! meaning: the RESUME button (or the pause button again) resumes and a vertical
//! drag scrolls the controls list, so a stray swipe over the menu can neither
//! resume nor jump. Everything here compiles in only on the web target: on
//! native `is_web` is comptime-false and every entry point collapses to a no-op,
//! so desktop is completely untouched.

const std = @import("std");
const builtin = @import("builtin");
const rl = @import("raylib");
const config = @import("config.zig");

const is_web = builtin.target.os.tag == .emscripten;

const GW: f32 = @floatFromInt(config.GAME_WIDTH);
const GH: f32 = @floatFromInt(config.GAME_HEIGHT);

const Vec = rl.Vector2;
const accent = rl.Color{ .r = 74, .g = 214, .b = 196, .a = 255 };

// --- Tuning (all in the 800x600 framebuffer space) --------------------------
const move_deadzone: f32 = 36; // horizontal travel before a finger becomes a "move"
const move_hysteresis: f32 = 12; // |dx| under this (while moving) = standing still
const run_threshold: f32 = 104; // push the thumb out this far to run instead of walk
const run_release: f32 = 84; // ...and back inside this to drop to a walk (hysteresis)
const tap_max_move: f32 = 24; // a tap must not drift more than this
const tap_max_time: f64 = 0.30; // ...nor be held longer than this (seconds)
const jump_hold_window: f32 = 0.35; // how long the jump flag stays latched after a tap

// Small pause button, top-right, clear of the HUD (top-left) and the HTML
// fullscreen button (very top-right corner of the canvas).
const pause_rect = rl.Rectangle{ .x = GW - 64 - 70, .y = 16, .width = 64, .height = 48 };

const hack_padding: f32 = 24; // extra reach around the hack target, on every side

// RESUME button on the pause menu, in the strip the controls list leaves free
// at the bottom (see game.zig's PAUSE_VIEW_BOTTOM).
const resume_rect = rl.Rectangle{ .x = GW / 2 - 90, .y = GH - 62, .width = 180, .height = 46 };

// --- Per-finger tracking ----------------------------------------------------
// `scroll` and `resume_btn` only occur while the pause menu is up.
const Kind = enum { pending, move, pause, hack, down, up, scroll, resume_btn };

const Tracked = struct {
    id: i32 = -1,
    active: bool = false,
    kind: Kind = .pending,
    start: Vec = .{ .x = 0, .y = 0 },
    last: Vec = .{ .x = 0, .y = 0 },
    prev: Vec = .{ .x = 0, .y = 0 }, // position last frame (drag deltas)
    start_time: f64 = 0,
    dir: i32 = 0, // -1 left, 0 none, +1 right (only meaningful for .move)
    running: bool = false, // swiped past run_threshold (only meaningful for .move)
};

var tracked: [16]Tracked = [_]Tracked{.{}} ** 16;

// --- Aggregated per-frame state (read by the queries below) ------------------
var seen_touch: bool = false; // ever seen a finger? (controls UI visibility)
var has_interacted: bool = false; // jumped or moved at least once (hides the hint)
var left_held: bool = false;
var right_held: bool = false;
var run_held: bool = false;
var jump_pressed: bool = false; // rising edge: a tap lifted this frame
var jump_hold_timer: f32 = 0; // > 0 => report jump as held (full-height jumps)
var pause_pressed: bool = false; // rising edge: a finger landed on the pause button
var hack_pressed: bool = false; // rising edge: a finger landed on the hack target
var slam_pressed: bool = false; // rising edge: a finger swiped down
var crouch_held: bool = false; // a finger that swiped down is still on the screen
var look_up_held: bool = false; // ...likewise up
var pause_active: bool = false; // a finger is currently on the pause button (for highlight)
var resume_active: bool = false; // ...likewise for the pause menu's RESUME button
var fresh_tap_at: Vec = .{ .x = 0, .y = 0 }; // where the newest finger landed
var fresh_tap: bool = false; // a brand-new finger touched down this frame (menus)
var drag_dy: f32 = 0; // vertical finger travel this frame (pause-menu scrolling)
var paused_ui: bool = false; // pause menu on screen (set by render, read next frame)
var hack_target: ?rl.Rectangle = null; // on-screen hack target (set by Game, read next frame)

/// Tell touch which part of the screen is the hack target, or null for none. Call
/// at the end of every Game update; the next frame's update() reads it.
pub fn setHackTarget(rect: ?rl.Rectangle) void {
    if (is_web) hack_target = rect;
}

/// What a finger landing at `p` is for. Buttons win over a hack target beneath them.
/// On the pause menu a finger presses a button or scrolls, never moves or jumps.
fn kindForNewFinger(p: Vec, paused: bool, target: ?rl.Rectangle) Kind {
    if (rl.checkCollisionPointRec(p, pause_rect)) return .pause;
    if (paused) return if (rl.checkCollisionPointRec(p, resume_rect)) .resume_btn else .scroll;
    if (target) |rect| {
        const padded = rl.Rectangle{
            .x = rect.x - hack_padding,
            .y = rect.y - hack_padding,
            .width = rect.width + hack_padding * 2,
            .height = rect.height + hack_padding * 2,
        };
        if (rl.checkCollisionPointRec(p, padded)) return .hack;
    }
    return .pending;
}

/// Whether a finger that has travelled this far is swiping down rather than sideways.
fn swipesDown(dx: f32, dy: f32) bool {
    return dy > move_deadzone and dy > @abs(dx);
}

fn swipesUp(dx: f32, dy: f32) bool {
    return swipesDown(dx, -dy);
}

fn findTracked(id: i32) ?*Tracked {
    for (&tracked) |*t| {
        if (t.active and t.id == id) return t;
    }
    return null;
}

fn freeSlot() ?*Tracked {
    for (&tracked) |*t| {
        if (!t.active) return t;
    }
    return null;
}

/// Sample all active touch points and recompute gesture state. Call once per
/// frame, before anything reads the queries below (controls.poll does this).
pub fn update() void {
    if (!is_web) return;

    const now = rl.getTime();
    const dt = rl.getFrameTime();

    // Reset per-frame edges; decay the latched jump-hold window.
    jump_pressed = false;
    pause_pressed = false;
    hack_pressed = false;
    slam_pressed = false;
    fresh_tap = false;
    drag_dy = 0;
    if (jump_hold_timer > 0) jump_hold_timer = @max(0, jump_hold_timer - dt);

    // Mark every tracked finger unseen; we re-confirm the ones still down.
    var seen_this_frame: [16]bool = [_]bool{false} ** 16;

    const count: usize = @intCast(@max(0, rl.getTouchPointCount()));
    if (count > 0) seen_touch = true;

    var i: usize = 0;
    while (i < count) : (i += 1) {
        const idx: i32 = @intCast(i);
        const id = rl.getTouchPointId(idx);
        const p = rl.getTouchPosition(idx);

        if (findTracked(id)) |t| {
            t.prev = t.last;
            t.last = p;
            for (&tracked, 0..) |*tt, k| {
                if (tt == t) seen_this_frame[k] = true;
            }
        } else {
            // New finger down.
            fresh_tap = true;
            fresh_tap_at = p;
            const slot = freeSlot() orelse continue;
            slot.* = .{
                .id = id,
                .active = true,
                .start = p,
                .last = p,
                .prev = p,
                .start_time = now,
                .kind = kindForNewFinger(p, paused_ui, hack_target),
            };
            for (&tracked, 0..) |*tt, k| {
                if (tt == slot) seen_this_frame[k] = true;
            }
            if (slot.kind == .pause or slot.kind == .resume_btn) {
                pause_pressed = true; // fire pause/resume immediately on press
            }
            if (slot.kind == .hack) hack_pressed = true; // likewise
        }
    }

    // Promote pending fingers to moves once they cross the deadzone, and resolve
    // their current direction. Detect releases (tracked but not seen) and turn a
    // quick, near-stationary pending release into a jump.
    left_held = false;
    right_held = false;
    run_held = false;
    crouch_held = false;
    look_up_held = false;
    pause_active = false;
    resume_active = false;

    for (&tracked, 0..) |*t, k| {
        if (!t.active) continue;

        if (!seen_this_frame[k]) {
            // Finger lifted this frame.
            if (t.kind == .pending) {
                const ddx = t.last.x - t.start.x;
                const ddy = t.last.y - t.start.y;
                const dist2 = ddx * ddx + ddy * ddy;
                if ((now - t.start_time) <= tap_max_time and dist2 <= tap_max_move * tap_max_move) {
                    jump_pressed = true;
                    jump_hold_timer = jump_hold_window;
                    has_interacted = true;
                }
            }
            t.* = .{}; // free the slot
            continue;
        }

        const dx = t.last.x - t.start.x;
        const dy = t.last.y - t.start.y;
        if (t.kind == .pending and swipesDown(dx, dy)) {
            t.kind = .down;
            slam_pressed = true;
        }
        if (t.kind == .pending and swipesUp(dx, dy)) t.kind = .up;
        if (t.kind == .down) {
            crouch_held = true;
            if (dx < -move_deadzone) left_held = true;
            if (dx > move_deadzone) right_held = true;
        }
        if (t.kind == .up) look_up_held = true;
        // A swipe up that turns sideways is a move after all.
        const undecided = t.kind == .pending or (t.kind == .up and !swipesUp(dx, dy));
        if (undecided and @abs(dx) > move_deadzone) {
            t.kind = .move;
            has_interacted = true;
        }
        if (t.kind == .move) {
            t.dir = if (dx <= -move_hysteresis) -1 else if (dx >= move_hysteresis) 1 else 0;
            // Latch/unlatch the run at two different distances so a thumb resting
            // near the boundary doesn't flicker between walking and running.
            const reach = @abs(dx);
            if (reach >= run_threshold) {
                t.running = true;
            } else if (reach <= run_release) {
                t.running = false;
            }
            if (t.dir < 0) left_held = true;
            if (t.dir > 0) right_held = true;
            if (t.dir != 0 and t.running) run_held = true;
        }
        if (t.kind == .scroll) drag_dy += t.last.y - t.prev.y;
        if (t.kind == .pause) pause_active = true;
        if (t.kind == .resume_btn) resume_active = true;
    }
}

// --- Queries (folded into FrameInput / used by menu handlers) ---------------

pub fn isLeftDown() bool {
    return is_web and left_held;
}
pub fn isRightDown() bool {
    return is_web and right_held;
}
/// True while a moving finger has been dragged past `run_threshold` — the touch
/// stand-in for holding the run button.
pub fn isRunDown() bool {
    return is_web and run_held;
}
/// Held while a tap-jump is still within its latch window, so the variable
/// jump-height physics (player.zig) produce a full jump from a quick tap.
pub fn isJumpDown() bool {
    return is_web and jump_hold_timer > 0;
}
pub fn isJumpPressed() bool {
    return is_web and jump_pressed;
}
pub fn isPausePressed() bool {
    return is_web and pause_pressed;
}
/// True on the frame a finger lands on the hack target.
pub fn isHackPressed() bool {
    return is_web and hack_pressed;
}

/// True on the frame a finger's swipe turns out to be a downward one.
pub fn isSlamPressed() bool {
    return is_web and slam_pressed;
}

/// True while a finger that swiped down stays on the screen.
pub fn isCrouchDown() bool {
    return is_web and crouch_held;
}

/// True while a finger that swiped up stays on the screen.
pub fn isLookUpDown() bool {
    return is_web and look_up_held;
}

/// Pixels a finger dragged vertically this frame while the pause menu is up
/// (positive = downward). Feeds controls.menuScrollDelta; always 0 elsewhere.
pub fn dragDeltaY() f32 {
    if (!is_web) return 0;
    return drag_dy;
}

/// True on the frame a new finger touches down anywhere. Menu screens
/// (opening / paused / game over / victory / credits) treat this as
/// "confirm / continue" so the whole screen is one big button.
pub fn anyTapPressed() bool {
    return is_web and fresh_tap;
}

/// Where a new finger touched down this frame, or null. For menus with things to aim at.
pub fn tapPosition() ?Vec {
    return if (anyTapPressed()) fresh_tap_at else null;
}

/// True while any finger is on the screen. The credits roll faster meanwhile.
pub fn isAnyDown() bool {
    return is_web and rl.getTouchPointCount() > 0;
}

/// True once any touch has been seen this session. Used to decide whether to
/// draw the on-screen controls at all, so desktop (mouse/keyboard) users never
/// see them.
pub fn isActive() bool {
    return is_web and seen_touch;
}

// --- Rendering --------------------------------------------------------------

const GameState = @import("game.zig").GameState;

/// Draw the (minimal) touch UI for the current screen. No-op on native, and on
/// web until the first touch is detected.
pub fn render(state: GameState) void {
    if (!is_web) return;

    // Latch the pause-menu gesture mode for next frame's update(): a finger on
    // the menu scrolls or presses RESUME instead of moving/jumping.
    paused_ui = state == .paused;

    if (!seen_touch) return;

    switch (state) {
        .playing => {
            drawPauseButton(false);
            if (!has_interacted) drawHint();
        },
        .paused => {
            drawPauseButton(true);
            drawButton(resume_rect, "RESUME", resume_active);
        },
        .game_over => drawCenterButton("TRY AGAIN"),
        .victory => drawCenterButton("TAP TO CONTINUE"),
        else => {},
    }
}

fn fillFor(held: bool) rl.Color {
    return rl.Color{ .r = accent.r, .g = accent.g, .b = accent.b, .a = if (held) 150 else 60 };
}

/// Faint one-time hint shown until the player first jumps or moves.
fn drawHint() void {
    const label = "Tap to Jump  -  Swipe to Move  -  Swipe Further to Run";
    const fs = 20;
    const w = rl.measureText(label, fs);
    const x = @divTrunc(config.GAME_WIDTH, 2) - @divTrunc(w, 2);
    const y = config.GAME_HEIGHT - 46;
    rl.drawText(label, x, y, fs, rl.Color{ .r = accent.r, .g = accent.g, .b = accent.b, .a = 150 });
}

fn drawPauseButton(is_paused: bool) void {
    rl.drawRectangleRounded(pause_rect, 0.3, 6, fillFor(pause_active));
    rl.drawRectangleRoundedLinesEx(pause_rect, 0.3, 6, 1.5, accent);

    const cx = pause_rect.x + pause_rect.width / 2;
    const cy = pause_rect.y + pause_rect.height / 2;
    if (is_paused) {
        // Play triangle (resume).
        rl.drawTriangle(
            .{ .x = cx - 7, .y = cy - 10 },
            .{ .x = cx - 7, .y = cy + 10 },
            .{ .x = cx + 11, .y = cy },
            rl.Color.white,
        );
    } else {
        // Two pause bars.
        rl.drawRectangle(@intFromFloat(cx - 9), @intFromFloat(cy - 10), 6, 20, rl.Color.white);
        rl.drawRectangle(@intFromFloat(cx + 3), @intFromFloat(cy - 10), 6, 20, rl.Color.white);
    }
}

/// A wide pill near the bottom of the screen used as the touch affordance on
/// menu screens that accept a tap anywhere (anyTapPressed), so it is purely a
/// visual cue showing where to press.
fn drawCenterButton(label: [:0]const u8) void {
    const fs = 28;
    const w: f32 = @floatFromInt(rl.measureText(label, fs));
    const pad: f32 = 28;
    drawButton(.{
        .x = GW / 2 - (w / 2 + pad),
        .y = GH - 110,
        .width = w + pad * 2,
        .height = 56,
    }, label, false);
}

/// A pill with its label centred inside the given rect. Unlike drawCenterButton
/// the rect is fixed, so update() can hit-test it (the pause menu's RESUME).
fn drawButton(rect: rl.Rectangle, label: [:0]const u8, held: bool) void {
    const fs = 28;
    const w: f32 = @floatFromInt(rl.measureText(label, fs));
    rl.drawRectangleRounded(rect, 0.5, 8, fillFor(held));
    rl.drawRectangleRoundedLinesEx(rect, 0.5, 8, 2, accent);
    rl.drawText(
        label,
        @as(i32, @intFromFloat(rect.x + (rect.width - w) / 2)),
        @as(i32, @intFromFloat(rect.y + (rect.height - @as(f32, fs)) / 2)),
        fs,
        rl.Color.white,
    );
}

test "a new finger hacks only on the target, and buttons come first" {
    const target = rl.Rectangle{ .x = 300, .y = 300, .width = 128, .height = 16 };
    try std.testing.expectEqual(Kind.hack, kindForNewFinger(.{ .x = 350, .y = 305 }, false, target));
    try std.testing.expectEqual(Kind.hack, kindForNewFinger(.{ .x = 280, .y = 280 }, false, target)); // padding
    try std.testing.expectEqual(Kind.pending, kindForNewFinger(.{ .x = 270, .y = 305 }, false, target));
    try std.testing.expectEqual(Kind.pending, kindForNewFinger(.{ .x = 350, .y = 305 }, false, null));

    // A target underneath the pause button.
    const on_pause = Vec{ .x = pause_rect.x + 10, .y = pause_rect.y + 10 };
    try std.testing.expectEqual(Kind.pause, kindForNewFinger(on_pause, false, pause_rect));

    // The pause menu ignores a stale target.
    try std.testing.expectEqual(Kind.scroll, kindForNewFinger(.{ .x = 350, .y = 305 }, true, target));
    const on_resume = Vec{ .x = resume_rect.x + 10, .y = resume_rect.y + 10 };
    try std.testing.expectEqual(Kind.resume_btn, kindForNewFinger(on_resume, true, resume_rect));
}

test "only a mostly downward swipe slams" {
    try std.testing.expect(swipesDown(10, 50));
    try std.testing.expect(!swipesDown(60, 50)); // walking, with a sloping thumb
    try std.testing.expect(!swipesDown(0, 20)); // a shaky tap
    try std.testing.expect(!swipesDown(0, -80));
}
