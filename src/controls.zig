//! Centralized control bindings for keyboard and gamepad input.

const std = @import("std");
const builtin = @import("builtin");
const rl = @import("raylib");
const config = @import("config.zig");
const touch = @import("touch.zig");

// On the web build raylib reads the browser Gamepad API directly, so its
// gamepad functions (isGamepadAvailable / isGamepadButtonDown / axis movement)
// just work. The raw GLFW joystick fallback below, however, does NOT: emscripten's
// GLFW port leaves glfwJoystickIsGamepad / glfwGetJoystickHats / glfwGetJoystickGUID
// unimplemented, so calling them throws "… not implemented" the instant a pad
// button is pressed. We compile the raw path out on web and rely solely on
// raylib's mapped gamepad API there.
const is_web = builtin.target.os.tag == .emscripten;

pub const Action = enum {
    move_left,
    move_right,
    jump,
    run,
    submit,
    pause,
    restart,
    hack,
    slam,
    crouch,
    look_up,
};

/// Input for menus, kept apart from the gameplay bindings (Up is a jump in play).
pub const MenuInput = struct {
    step: i32 = 0, // -1 up, 1 down: one per press, or per push of the stick
    step_x: i32 = 0, // likewise, -1 left, 1 right
    confirm: bool = false,
    back: bool = false,
    submit: bool = false, // the Confirm binding alone, never a touch gesture
    pointer: ?rl.Vector2 = null, // the mouse, if it moved or clicked, or a new finger
    pointer_pressed: bool = false,
};

/// Input for entering initials, where the letter keys are letters and nothing else.
pub const InitialsInput = struct {
    typed: [3]u8 = .{ 0, 0, 0 }, // capitals and digits typed this frame; 0 for none
    step_x: i32 = 0,
    step_y: i32 = 0, // 1 is down
    pick: bool = false,
    erase: bool = false,
};

pub const FrameInput = struct {
    menu: MenuInput = .{},
    initials: InitialsInput = .{},
    move_x: f32,
    jump_pressed: bool,
    jump_down: bool,
    run_down: bool,
    submit_pressed: bool,
    pause_pressed: bool,
    restart_pressed: bool,
    hack_pressed: bool,
    slam_pressed: bool,
    crouch_down: bool = false,
    look_up_down: bool = false,
    has_gamepad: bool,
    gamepad_name: ?[:0]const u8,
};

const ButtonBinding = struct {
    keys: []const rl.KeyboardKey,
    buttons: []const rl.GamepadButton,
};

const move_left_keys = [_]rl.KeyboardKey{ .a, .left };
const move_right_keys = [_]rl.KeyboardKey{ .d, .right };
const jump_keys = [_]rl.KeyboardKey{ .space, .w, .up };
const run_keys = [_]rl.KeyboardKey{ .left_shift, .right_shift };
const submit_keys = [_]rl.KeyboardKey{ .enter, .kp_enter, .e };
const pause_keys = [_]rl.KeyboardKey{ .escape, .p };
const restart_keys = [_]rl.KeyboardKey{.r};
// Not F: the web page uses it for fullscreen.
const hack_keys = [_]rl.KeyboardKey{ .q, .h };
const slam_keys = [_]rl.KeyboardKey{ .s, .down };
// Shared with the slam, which only happens in mid-air; crouching only on the ground.
const crouch_keys = [_]rl.KeyboardKey{ .s, .down };
const look_up_keys = [_]rl.KeyboardKey{.l}; // Up and W are a jump

const move_left_buttons = [_]rl.GamepadButton{.left_face_left};
const move_right_buttons = [_]rl.GamepadButton{.left_face_right};
const jump_buttons = [_]rl.GamepadButton{.right_face_down};
// The run modifier shares the left face button (X / Square) with submit and
// restart. They never compete: submit is only read while standing in the server
// room door or on the terminal/level-complete screen, restart only on game over,
// and both are edge-triggered — holding X to run fires neither repeatedly.
const run_buttons = [_]rl.GamepadButton{.right_face_left};
const submit_buttons = [_]rl.GamepadButton{.right_face_left};
const pause_buttons = [_]rl.GamepadButton{.middle_right};
const restart_buttons = [_]rl.GamepadButton{.right_face_left};
const hack_buttons = [_]rl.GamepadButton{.right_face_up};
const slam_buttons = [_]rl.GamepadButton{ .right_face_right, .left_face_down };
const crouch_buttons = [_]rl.GamepadButton{.left_face_down};
const look_up_buttons = [_]rl.GamepadButton{.left_face_up};
const supplemental_gamepad_mappings = @embedFile("gamecontrollerdb.txt");

var initialized = false;
var last_gamepad_state: bool = false;
var last_gamepad_index: i32 = -1;

/// Names (case-insensitive substrings) of devices that falsely register as
/// gamepads on some systems (wireless mice, keyboards, etc.).
const skipped_device_names = [_][]const u8{
    "keychron",
};

// GLFW extern declarations - available because raylib statically links GLFW.
extern fn glfwGetJoystickGUID(jid: i32) ?[*:0]const u8;
extern fn glfwJoystickIsGamepad(jid: i32) i32;
extern fn glfwGetJoystickButtons(jid: i32, count: *i32) ?[*]const u8;
extern fn glfwGetJoystickAxes(jid: i32, count: *i32) ?[*]const f32;
extern fn glfwGetJoystickHats(jid: i32, count: *i32) ?[*]const u8;

// Raw joystick state - provides a fallback input path that bypasses SDL mapping.
var raw_btn_cur = [_]u8{0} ** 32;
var raw_btn_prev = [_]u8{0} ** 32;
var raw_hat_cur: u8 = 0;
var raw_hat_prev: u8 = 0;
var raw_axis_lx: f32 = 0.0;
var raw_axis_ly: f32 = 0.0;

// True when the active gamepad has no SDL mapping and needs raw input.
var use_raw_fallback: bool = false;

// Grace period: ignore gamepad input for a few frames after (re)connection
// to prevent phantom button presses from connect/disconnect cycling.
var gamepad_connect_grace: u8 = 0;
const CONNECT_GRACE_FRAMES: u8 = 10;

// XInput / Xbox controller raw button indices (standard layout)
const RAW_A: usize = 0;
const RAW_B: usize = 1;
const RAW_X: usize = 2;
const RAW_Y: usize = 3;
const RAW_START: usize = 7;
const RAW_HAT_LEFT: u8 = 8;
const RAW_HAT_RIGHT: u8 = 2;
const RAW_HAT_DOWN: u8 = 4;
const RAW_HAT_UP: u8 = 1;

var menu_direction: i32 = 0; // which way up/down was held last frame
var initials_direction_x: i32 = 0; // likewise, for entering initials
var initials_direction_y: i32 = 0;

pub fn init() void {
    if (initialized) return;
    initialized = true;

    _ = rl.setGamepadMappings(supplemental_gamepad_mappings);
}

pub fn poll() FrameInput {
    // Sample on-screen touch controls once per frame (web/tablet only; this is a
    // comptime no-op on native). Folded into the FrameInput below.
    touch.update();

    const gamepad = getActiveGamepad();

    // Update raw joystick state each frame (desktop only — the raw GLFW joystick
    // calls are unimplemented on emscripten's GLFW port, see is_web above).
    if (!is_web) {
        if (gamepad) |info| {
            updateRawJoystickState(info.index);
        } else {
            raw_btn_prev = raw_btn_cur;
            @memset(&raw_btn_cur, 0);
            raw_hat_prev = raw_hat_cur;
            raw_hat_cur = 0;
            raw_axis_lx = 0.0;
            raw_axis_ly = 0.0;
        }
    }

    const stick_y = readStickY(gamepad);
    var input = FrameInput{
        .move_x = readMoveAxis(gamepad),
        .jump_pressed = isActionPressed(.jump, gamepad),
        .jump_down = isActionDown(.jump, gamepad),
        .run_down = isActionDown(.run, gamepad),
        .submit_pressed = isActionPressed(.submit, gamepad),
        .pause_pressed = isActionPressed(.pause, gamepad),
        .restart_pressed = isActionPressed(.restart, gamepad),
        .hack_pressed = isActionPressed(.hack, gamepad),
        .slam_pressed = isActionPressed(.slam, gamepad),
        .crouch_down = isActionDown(.crouch, gamepad) or stick_y > config.GAMEPAD_STICK_VERTICAL,
        .look_up_down = isActionDown(.look_up, gamepad) or stick_y < -config.GAMEPAD_STICK_VERTICAL,
        .has_gamepad = gamepad != null,
        .gamepad_name = if (gamepad) |info| info.name else null,
    };

    input.menu = readMenuInput(gamepad, input.submit_pressed);
    input.initials = readInitialsInput(gamepad);
    input.menu.step_x = input.initials.step_x;

    // Merge on-screen touch controls (web only). The JUMP button doubles as
    // "submit" so a touch player can confirm the PR by jumping into the terminal;
    // submit is only consumed there (and on the level-complete screen), so this
    // overload is harmless elsewhere.
    if (is_web) {
        if (touch.isLeftDown()) input.move_x -= 1.0;
        if (touch.isRightDown()) input.move_x += 1.0;
        input.move_x = std.math.clamp(input.move_x, -1.0, 1.0);
        if (touch.isRunDown()) input.run_down = true;
        if (touch.isJumpDown()) input.jump_down = true;
        if (touch.isJumpPressed()) {
            input.jump_pressed = true;
            input.submit_pressed = true;
        }
        if (touch.isPausePressed()) input.pause_pressed = true;
        if (touch.isHackPressed()) input.hack_pressed = true;
        if (touch.isSlamPressed()) input.slam_pressed = true;
        if (touch.isCrouchDown()) input.crouch_down = true;
        if (touch.isLookUpDown()) input.look_up_down = true;
    }

    return input;
}

fn readMenuInput(gamepad: ?GamepadInfo, submit: bool) MenuInput {
    var menu = MenuInput{ .submit = submit };
    menu.confirm = submit or rl.isKeyPressed(.space);
    menu.back = rl.isKeyPressed(.escape) or rl.isKeyPressed(.p) or rl.isKeyPressed(.backspace);

    var axis: f32 = 0;
    if (rl.isKeyDown(.up) or rl.isKeyDown(.w)) axis -= 1;
    if (rl.isKeyDown(.down) or rl.isKeyDown(.s)) axis += 1;

    if (gamepad) |info| {
        if (gamepad_connect_grace == 0) {
            for ([_]rl.GamepadButton{ .right_face_down, .middle_right }) |button| {
                if (rl.isGamepadButtonPressed(info.index, button)) menu.confirm = true;
            }
            if (rl.isGamepadButtonPressed(info.index, .right_face_right)) menu.back = true;
            if (rl.isGamepadButtonDown(info.index, .left_face_up)) axis -= 1;
            if (rl.isGamepadButtonDown(info.index, .left_face_down)) axis += 1;
            axis += rl.getGamepadAxisMovement(info.index, .left_y);
            if (use_raw_fallback) {
                if (raw_hat_cur & RAW_HAT_UP != 0) axis -= 1;
                if (raw_hat_cur & RAW_HAT_DOWN != 0) axis += 1;
                if (isRawActionPressed(.jump)) menu.confirm = true;
                if (raw_btn_cur[RAW_B] != 0 and raw_btn_prev[RAW_B] == 0) menu.back = true;
            }
        }
    }
    menu.step = menuStep(axis, &menu_direction);

    if (touch.isActive()) {
        // Browsers also report a finger as the mouse, so once there is touch, go by that alone.
        menu.pointer = touch.tapPosition();
        menu.pointer_pressed = menu.pointer != null;
    } else {
        const moved = rl.getMouseDelta();
        menu.pointer_pressed = rl.isMouseButtonPressed(.left);
        if (menu.pointer_pressed or moved.x != 0 or moved.y != 0) menu.pointer = mouseInGame();
    }
    return menu;
}

fn readInitialsInput(gamepad: ?GamepadInfo) InitialsInput {
    var initials = InitialsInput{
        .pick = rl.isKeyPressed(.enter) or rl.isKeyPressed(.kp_enter),
        .erase = rl.isKeyPressed(.backspace),
    };

    // A held key repeats its character, so only listen on frames with a new key press.
    const new_key = for (std.enums.values(rl.KeyboardKey)) |key| {
        if (rl.isKeyPressed(key)) break true;
    } else false;
    if (new_key) {
        for (&initials.typed) |*slot| slot.* = while (true) {
            const c = rl.getCharPressed();
            if (c == 0) break 0;
            if (c < 128 and std.ascii.isAlphanumeric(@intCast(c))) break std.ascii.toUpper(@intCast(c));
        };
    }

    var x: f32 = 0;
    var y: f32 = 0;
    if (rl.isKeyDown(.left)) x -= 1;
    if (rl.isKeyDown(.right)) x += 1;
    if (rl.isKeyDown(.up)) y -= 1;
    if (rl.isKeyDown(.down)) y += 1;
    if (gamepad) |info| {
        if (gamepad_connect_grace == 0) {
            const pad = info.index;
            if (rl.isGamepadButtonPressed(pad, .right_face_down) or rl.isGamepadButtonPressed(pad, .right_face_left)) initials.pick = true;
            if (rl.isGamepadButtonPressed(pad, .right_face_right)) initials.erase = true;
            if (rl.isGamepadButtonDown(pad, .left_face_left)) x -= 1;
            if (rl.isGamepadButtonDown(pad, .left_face_right)) x += 1;
            if (rl.isGamepadButtonDown(pad, .left_face_up)) y -= 1;
            if (rl.isGamepadButtonDown(pad, .left_face_down)) y += 1;
            x += rl.getGamepadAxisMovement(pad, .left_x);
            y += rl.getGamepadAxisMovement(pad, .left_y);
            if (use_raw_fallback) {
                if (raw_hat_cur & RAW_HAT_LEFT != 0) x -= 1;
                if (raw_hat_cur & RAW_HAT_RIGHT != 0) x += 1;
                if (raw_hat_cur & RAW_HAT_UP != 0) y -= 1;
                if (raw_hat_cur & RAW_HAT_DOWN != 0) y += 1;
                if (isRawActionPressed(.jump) or isRawActionPressed(.submit)) initials.pick = true;
                if (raw_btn_cur[RAW_B] != 0 and raw_btn_prev[RAW_B] == 0) initials.erase = true;
            }
        }
    }
    initials.step_x = menuStep(x, &initials_direction_x);
    initials.step_y = menuStep(y, &initials_direction_y);
    return initials;
}

/// One step for each new push in a direction; holding it does not repeat.
fn menuStep(axis: f32, held: *i32) i32 {
    const direction: i32 = if (axis > 0.5) 1 else if (axis < -0.5) -1 else 0;
    defer held.* = direction;
    return if (direction != held.*) direction else 0;
}

/// The mouse in the game's 800x600 space.
fn mouseInGame() rl.Vector2 {
    const mouse = rl.getMousePosition();
    if (is_web) return mouse; // the page scales the canvas, and its mouse with it
    return windowToGame(mouse, @floatFromInt(rl.getScreenWidth()), @floatFromInt(rl.getScreenHeight()));
}

/// Undo the scaling and letterboxing main.zig fits the game into its window with.
fn windowToGame(p: rl.Vector2, window_w: f32, window_h: f32) rl.Vector2 {
    const game_w: f32 = @floatFromInt(config.GAME_WIDTH);
    const game_h: f32 = @floatFromInt(config.GAME_HEIGHT);
    const scale = @min(window_w / game_w, window_h / game_h);
    return .{
        .x = (p.x - (window_w - game_w * scale) / 2) / scale,
        .y = (p.y - (window_h - game_h * scale) / 2) / scale,
    };
}

test "menus step once per push" {
    var held: i32 = 0;
    const axis = [_]f32{ 0, 0.3, 0.9, 1, 0, 1, -1, -1, 0 };
    const steps = [_]i32{ 0, 0, 1, 0, 0, 1, -1, 0, 0 };
    for (axis, steps) |a, step| try std.testing.expectEqual(step, menuStep(a, &held));
}

test "the mouse is found through the letterbox" {
    // 1600x900 fits the game at 1.5x, 1200 wide, with 200 of black on either side.
    const p = windowToGame(.{ .x = 200 + 150, .y = 300 }, 1600, 900);
    try std.testing.expectApproxEqAbs(@as(f32, 100), p.x, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 200), p.y, 0.01);
}

pub fn getConnectedGamepadName() ?[:0]const u8 {
    if (getActiveGamepad()) |gamepad| {
        return gamepad.name;
    }

    return null;
}

pub fn getActionPrompt(action: Action, has_gamepad: bool) [:0]const u8 {
    return switch (action) {
        .jump => if (has_gamepad) "Space, W, Up, or A / Cross" else "Space, W, or Up",
        .run => if (has_gamepad) "Shift or X / Square" else "Shift",
        .submit => if (has_gamepad) "Enter, E, or X / Square" else "Enter or E",
        .pause => if (has_gamepad) "P, ESC, or Start" else "P or ESC",
        .restart => if (has_gamepad) "R or X / Square" else "R",
        .hack => if (has_gamepad) "Q, H, or Y / Triangle" else "Q or H",
        .slam => if (has_gamepad) "S, Down, or B / Circle" else "S or Down",
        .crouch => if (has_gamepad) "S, Down, or d-pad down" else "S or Down",
        .look_up => if (has_gamepad) "L or d-pad up" else "L",
        .move_left, .move_right => if (has_gamepad) "A, D, arrows, d-pad, or left stick" else "A, D, or arrows",
    };
}

// ---------------------------------------------------------------------------
// Controls reference (the pause screen's scrollable list)
// ---------------------------------------------------------------------------

/// One line of the controls reference shown on the pause screen. This is the
/// ONLY place the game advertises its bindings (bar the Server Room kiosk, which
/// introduces the hack control when it is installed). Nothing is drawn during play
/// and the web page carries no legend — so it lives next to the bindings above
/// to keep the two from drifting apart. game.zig owns the pixel layout.
pub const ReferenceEntry = union(enum) {
    /// Heading introducing the rows that follow.
    section: [:0]const u8,
    /// The "KEYBOARD / CONTROLLER" column titles.
    columns: void,
    /// One action; `pad` is empty for rows with no controller equivalent.
    row: struct {
        label: [:0]const u8,
        keyboard: [:0]const u8,
        pad: [:0]const u8,
    },
    /// A dim line of prose.
    note: [:0]const u8,
    /// Vertical spacer, in framebuffer pixels.
    gap: i32,
};

const shared_reference = [_]ReferenceEntry{
    .{ .columns = {} },
    .{ .row = .{ .label = "Move", .keyboard = "A / D  or  Left / Right", .pad = "D-pad or left stick" } },
    .{ .row = .{ .label = "Jump", .keyboard = "Space / W / Up", .pad = "A / Cross" } },
    .{ .row = .{ .label = "Double Jump", .keyboard = "jump again in mid-air", .pad = "A / Cross again" } },
    .{ .row = .{ .label = "Run", .keyboard = "hold Shift", .pad = "hold X / Square" } },
    .{ .row = .{ .label = "Crouch", .keyboard = "hold S / Down", .pad = "D-pad or stick down" } },
    .{ .row = .{ .label = "Look up", .keyboard = "hold L", .pad = "D-pad or stick up" } },
    .{ .row = .{ .label = "Hack", .keyboard = "Q / H", .pad = "Y / Triangle" } },
    .{ .row = .{ .label = "Force Stomp", .keyboard = "S / Down in mid-air", .pad = "B / Circle or d-pad" } },
    .{ .row = .{ .label = "Confirm", .keyboard = "Enter / E", .pad = "X / Square" } },
    .{ .row = .{ .label = "Pause", .keyboard = "Esc / P", .pad = "Start" } },
    .{ .row = .{ .label = "Level select", .keyboard = "Enter / E while paused", .pad = "X / Square" } },
    .{ .row = .{ .label = "Restart", .keyboard = "R twice while paused", .pad = "RESTART button" } },
    .{ .row = .{ .label = "Try again", .keyboard = "R after a game over", .pad = "X / Square" } },
    .{ .row = .{ .label = "Speed up credits", .keyboard = "hold Space / W / Up", .pad = "hold A / Cross" } },
    .{ .gap = 8 },
    .{ .note = "Hold the run key with a direction to sprint." },
    .{ .note = "Move while crouching to fit under low platforms." },
    .{ .note = "Confirm opens the Server Room door and submits the PR at the terminal." },
    .{ .note = "Hack launches the bugs off a marked platform. Needs the Level 3 upgrade." },
    .{ .note = "Double Jump needs the Level 4 upgrade." },
    .{ .note = "Force Stomp slams down and shakes nearby bugs. Needs the Level 5 upgrade." },
};

const web_reference = [_]ReferenceEntry{
    .{ .gap = 12 },
    .{ .section = "TOUCH" },
    .{ .row = .{ .label = "Jump", .keyboard = "tap anywhere", .pad = "" } },
    .{ .row = .{ .label = "Double Jump", .keyboard = "tap again in mid-air", .pad = "" } },
    .{ .row = .{ .label = "Move", .keyboard = "hold and swipe left or right", .pad = "" } },
    .{ .row = .{ .label = "Run", .keyboard = "swipe further out", .pad = "" } },
    .{ .row = .{ .label = "Crouch", .keyboard = "swipe down and hold", .pad = "" } },
    .{ .row = .{ .label = "Look up", .keyboard = "swipe up and hold", .pad = "" } },
    .{ .row = .{ .label = "Hack", .keyboard = "tap the highlighted platform", .pad = "" } },
    .{ .row = .{ .label = "Force Stomp", .keyboard = "swipe down in mid-air", .pad = "" } },
    .{ .row = .{ .label = "Pause", .keyboard = "tap the top-right button", .pad = "" } },
    .{ .row = .{ .label = "Speed up credits", .keyboard = "hold anywhere", .pad = "" } },
    .{ .gap = 12 },
    .{ .section = "BROWSER" },
    .{ .row = .{ .label = "Fullscreen", .keyboard = "F  or  the corner button", .pad = "" } },
    .{ .gap = 8 },
    .{ .note = "No controller listed? Press one of its buttons first - a browser only" },
    .{ .note = "reports a gamepad after it has sent some input." },
};

/// The full reference list. The web build documents touch and the browser's
/// fullscreen key as well; neither exists on desktop.
pub const reference_entries = shared_reference ++ (if (is_web) web_reference else [_]ReferenceEntry{});

/// Pixels the pause screen's controls list should scroll this frame (positive
/// scrolls further down the list). Deliberately separate from the gameplay
/// bindings: menu navigation uses Up/Down, the wheel, the stick, or a finger
/// drag, so scrolling a menu can never double as a jump.
pub fn menuScrollDelta(dt: f32) f32 {
    const key_rate: f32 = 520; // pixels per second while held
    var delta: f32 = 0;

    if (rl.isKeyDown(.down) or rl.isKeyDown(.s)) delta += key_rate * dt;
    if (rl.isKeyDown(.up) or rl.isKeyDown(.w)) delta -= key_rate * dt;
    if (rl.isKeyPressed(.page_down)) delta += 200;
    if (rl.isKeyPressed(.page_up)) delta -= 200;

    // Wheel up (positive) walks back up the list.
    delta -= rl.getMouseWheelMove() * 44;

    // Reuse the gamepad poll() already resolved this frame rather than
    // re-scanning (getActiveGamepad has connect-grace side effects).
    if (last_gamepad_state and last_gamepad_index >= 0 and gamepad_connect_grace == 0) {
        var axis = rl.getGamepadAxisMovement(last_gamepad_index, .left_y);
        if (use_raw_fallback) {
            if (@abs(raw_axis_ly) > @abs(axis)) axis = raw_axis_ly;
            if (raw_hat_cur & RAW_HAT_DOWN != 0) axis = 1;
            if (raw_hat_cur & RAW_HAT_UP != 0) axis = -1;
        }
        if (@abs(axis) < config.GAMEPAD_AXIS_DEADZONE) axis = 0;
        delta += axis * key_rate * dt;
        if (rl.isGamepadButtonDown(last_gamepad_index, .left_face_down)) delta += key_rate * dt;
        if (rl.isGamepadButtonDown(last_gamepad_index, .left_face_up)) delta -= key_rate * dt;
    }

    // Dragging a finger up the screen pulls the list up (native: always 0).
    delta -= touch.dragDeltaY();

    return delta;
}

fn readMoveAxis(gamepad: ?GamepadInfo) f32 {
    var move_input: f32 = 0.0;

    if (isActionDown(.move_left, gamepad)) {
        move_input -= 1.0;
    }
    if (isActionDown(.move_right, gamepad)) {
        move_input += 1.0;
    }

    if (gamepad) |info| {
        if (gamepad_connect_grace == 0) {
            // Mapped gamepad axis (works with XInput / properly mapped controllers)
            var axis_value = rl.getGamepadAxisMovement(info.index, .left_x);
            if (@abs(axis_value) < config.GAMEPAD_AXIS_DEADZONE) axis_value = 0.0;
            if (@abs(axis_value) > @abs(move_input)) move_input = axis_value;

            // Raw joystick left stick X axis (fallback for unmapped controllers)
            if (use_raw_fallback) {
                var raw = raw_axis_lx;
                if (@abs(raw) < config.GAMEPAD_AXIS_DEADZONE) raw = 0.0;
                if (@abs(raw) > @abs(move_input)) move_input = raw;
            }
        }
    }

    if (move_input > 1.0) return 1.0;
    if (move_input < -1.0) return -1.0;
    return move_input;
}

/// How far down the left stick is pushed, -1 to 1.
fn readStickY(gamepad: ?GamepadInfo) f32 {
    const info = gamepad orelse return 0;
    if (gamepad_connect_grace != 0) return 0;
    const axis = rl.getGamepadAxisMovement(info.index, .left_y);
    return if (use_raw_fallback and @abs(raw_axis_ly) > @abs(axis)) raw_axis_ly else axis;
}

fn isActionPressed(action: Action, gamepad: ?GamepadInfo) bool {
    const binding = getBinding(action);

    for (binding.keys) |key| {
        if (rl.isKeyPressed(key)) return true;
    }

    if (gamepad) |info| {
        if (gamepad_connect_grace == 0) {
            for (binding.buttons) |button| {
                if (rl.isGamepadButtonPressed(info.index, button)) return true;
            }
            if (use_raw_fallback and isRawActionPressed(action)) return true;
        }
    }

    return false;
}

fn isActionDown(action: Action, gamepad: ?GamepadInfo) bool {
    const binding = getBinding(action);

    for (binding.keys) |key| {
        if (rl.isKeyDown(key)) return true;
    }

    if (gamepad) |info| {
        if (gamepad_connect_grace == 0) {
            for (binding.buttons) |button| {
                if (rl.isGamepadButtonDown(info.index, button)) return true;
            }
            if (use_raw_fallback and isRawActionDown(action)) return true;
        }
    }

    return false;
}

fn getBinding(action: Action) ButtonBinding {
    return switch (action) {
        .move_left => .{ .keys = move_left_keys[0..], .buttons = move_left_buttons[0..] },
        .move_right => .{ .keys = move_right_keys[0..], .buttons = move_right_buttons[0..] },
        .jump => .{ .keys = jump_keys[0..], .buttons = jump_buttons[0..] },
        .run => .{ .keys = run_keys[0..], .buttons = run_buttons[0..] },
        .submit => .{ .keys = submit_keys[0..], .buttons = submit_buttons[0..] },
        .pause => .{ .keys = pause_keys[0..], .buttons = pause_buttons[0..] },
        .restart => .{ .keys = restart_keys[0..], .buttons = restart_buttons[0..] },
        .hack => .{ .keys = hack_keys[0..], .buttons = hack_buttons[0..] },
        .slam => .{ .keys = slam_keys[0..], .buttons = slam_buttons[0..] },
        .crouch => .{ .keys = crouch_keys[0..], .buttons = crouch_buttons[0..] },
        .look_up => .{ .keys = look_up_keys[0..], .buttons = look_up_buttons[0..] },
    };
}

// ---------------------------------------------------------------------------
// Raw joystick input (bypasses SDL mapping for controllers with unknown GUIDs)
// ---------------------------------------------------------------------------

fn updateRawJoystickState(index: i32) void {
    raw_btn_prev = raw_btn_cur;
    raw_hat_prev = raw_hat_cur;

    var btn_count: i32 = 0;
    if (glfwGetJoystickButtons(index, &btn_count)) |buttons| {
        const n: usize = @intCast(@min(btn_count, 32));
        for (0..n) |i| raw_btn_cur[i] = buttons[i];
    } else {
        @memset(&raw_btn_cur, 0);
    }

    var hat_count: i32 = 0;
    if (glfwGetJoystickHats(index, &hat_count)) |hats| {
        if (hat_count > 0) raw_hat_cur = hats[0];
    }

    var axis_count: i32 = 0;
    if (glfwGetJoystickAxes(index, &axis_count)) |axes| {
        if (axis_count > 0) raw_axis_lx = axes[0];
        if (axis_count > 1) raw_axis_ly = axes[1];
    }
}

fn isRawActionPressed(action: Action) bool {
    if (getRawButton(action)) |btn| {
        if (raw_btn_cur[btn] != 0 and raw_btn_prev[btn] == 0) return true;
    }
    if (getRawHat(action)) |hat_bit| {
        if ((raw_hat_cur & hat_bit != 0) and (raw_hat_prev & hat_bit == 0)) return true;
    }
    return false;
}

fn isRawActionDown(action: Action) bool {
    if (getRawButton(action)) |btn| {
        if (raw_btn_cur[btn] != 0) return true;
    }
    if (getRawHat(action)) |hat_bit| {
        if (raw_hat_cur & hat_bit != 0) return true;
    }
    return false;
}

fn getRawButton(action: Action) ?usize {
    return switch (action) {
        .jump => RAW_A,
        .run, .submit, .restart => RAW_X,
        .pause => RAW_START,
        .hack => RAW_Y,
        .slam => RAW_B,
        .move_left, .move_right, .crouch, .look_up => null,
    };
}

fn getRawHat(action: Action) ?u8 {
    return switch (action) {
        .move_left => RAW_HAT_LEFT,
        .move_right => RAW_HAT_RIGHT,
        .slam, .crouch => RAW_HAT_DOWN,
        .look_up => RAW_HAT_UP,
        else => null,
    };
}

// ---------------------------------------------------------------------------
// Gamepad detection
// ---------------------------------------------------------------------------

const GamepadInfo = struct {
    index: i32,
    name: [:0]const u8,
};

fn getActiveGamepad() ?GamepadInfo {
    var gamepad_index: i32 = 0;
    while (gamepad_index < config.MAX_GAMEPADS) : (gamepad_index += 1) {
        if (rl.isGamepadAvailable(gamepad_index)) {
            const name = rl.getGamepadName(gamepad_index);
            if (isSkippedDevice(name)) continue;

            if (!last_gamepad_state or last_gamepad_index != gamepad_index) {
                // Determine if this controller has a working SDL mapping. On web
                // we always take the mapped path: emscripten's GLFW lacks
                // glfwJoystickIsGamepad (calling it throws), and raylib's browser
                // Gamepad API backend already provides a standard mapping.
                const has_mapping = if (is_web) true else glfwJoystickIsGamepad(gamepad_index) != 0;
                use_raw_fallback = !has_mapping;

                // Record connection state; avoid debug output in normal runs.
                last_gamepad_state = true;
                last_gamepad_index = gamepad_index;
                gamepad_connect_grace = CONNECT_GRACE_FRAMES;
            }
            // Count down grace period
            if (gamepad_connect_grace > 0) gamepad_connect_grace -= 1;
            return .{
                .index = gamepad_index,
                .name = name,
            };
        }
    }

    if (last_gamepad_state) {
        last_gamepad_state = false;
        last_gamepad_index = -1;
    }

    return null;
}

fn isSkippedDevice(name: [:0]const u8) bool {
    for (skipped_device_names) |skip| {
        if (containsIgnoreCase(name, skip)) return true;
    }
    return false;
}

fn containsIgnoreCase(haystack: [:0]const u8, needle: []const u8) bool {
    if (needle.len == 0) return true;
    if (haystack.len < needle.len) return false;
    const end = haystack.len - needle.len + 1;
    for (0..end) |i| {
        var match = true;
        for (0..needle.len) |j| {
            const h = std.ascii.toLower(haystack[i + j]);
            const n = std.ascii.toLower(needle[j]);
            if (h != n) {
                match = false;
                break;
            }
        }
        if (match) return true;
    }
    return false;
}

test "submit prompt includes controller guidance when available" {
    try std.testing.expectEqualStrings("Enter or E", getActionPrompt(.submit, false));
    try std.testing.expectEqualStrings("Enter, E, or X / Square", getActionPrompt(.submit, true));
}

test "hack is on its own controller button and never on the fullscreen key" {
    try std.testing.expectEqualStrings("Q or H", getActionPrompt(.hack, false));
    try std.testing.expectEqualStrings("Q, H, or Y / Triangle", getActionPrompt(.hack, true));
    for (getBinding(.hack).keys) |key| try std.testing.expect(key != .f);
    try std.testing.expectEqual(@as(?usize, 3), getRawButton(.hack));
    for (std.enums.values(Action)) |action| {
        if (action == .hack) continue;
        try std.testing.expect(getRawButton(action) != getRawButton(.hack));
        for (getBinding(action).buttons) |button| try std.testing.expect(button != hack_buttons[0]);
    }
}

test "pause prompt stays keyboard friendly without controller" {
    try std.testing.expectEqualStrings("P or ESC", getActionPrompt(.pause, false));
}

test "controls reference documents every gameplay action, with no blank cells" {
    var seen_move = false;
    var seen_jump = false;
    var seen_double_jump = false;
    var seen_run = false;
    var seen_confirm = false;
    var seen_pause = false;
    var seen_restart = false;
    var seen_hack = false;
    var seen_slam = false;

    for (reference_entries) |entry| {
        switch (entry) {
            .row => |row| {
                // A blank label or keyboard cell would draw as a hole in the table.
                try std.testing.expect(row.label.len > 0);
                try std.testing.expect(row.keyboard.len > 0);
                if (std.mem.eql(u8, row.label, "Move")) seen_move = true;
                if (std.mem.eql(u8, row.label, "Jump")) seen_jump = true;
                if (std.mem.eql(u8, row.label, "Double Jump")) seen_double_jump = true;
                if (std.mem.eql(u8, row.label, "Run")) seen_run = true;
                if (std.mem.eql(u8, row.label, "Confirm")) seen_confirm = true;
                if (std.mem.eql(u8, row.label, "Pause")) seen_pause = true;
                if (std.mem.eql(u8, row.label, "Restart")) seen_restart = true;
                if (std.mem.eql(u8, row.label, "Hack")) seen_hack = true;
                if (std.mem.eql(u8, row.label, "Force Stomp")) seen_slam = true;
            },
            .section => |label| try std.testing.expect(label.len > 0),
            .note => |note| try std.testing.expect(note.len > 0),
            .gap => |px| try std.testing.expect(px > 0),
            .columns => {},
        }
    }

    try std.testing.expect(seen_move);
    try std.testing.expect(seen_jump);
    try std.testing.expect(seen_double_jump);
    try std.testing.expect(seen_run);
    try std.testing.expect(seen_confirm);
    try std.testing.expect(seen_pause);
    try std.testing.expect(seen_restart);
    try std.testing.expect(seen_hack);
    try std.testing.expect(seen_slam);
}

test "run prompt names the shared left face button on a controller" {
    try std.testing.expectEqualStrings("Shift", getActionPrompt(.run, false));
    try std.testing.expectEqualStrings("Shift or X / Square", getActionPrompt(.run, true));
}

/// True if any keyboard key or gamepad button was pressed this frame.
/// Used by "press any button to continue" screens (e.g. credits).
pub fn isAnyInputPressed() bool {
    // getKeyPressed() returns KeyboardKey.null (0) when the queue is empty.
    if (@intFromEnum(rl.getKeyPressed()) != 0) return true;
    return isAnyGamepadButtonPressed();
}

/// True if the user produced any input this frame that a browser accepts as a
/// gesture to unlock its WebAudio context (mouse button, keyboard key, or
/// gamepad button). Used to skip the origin story and by the web audio-unlock gate
/// (PM_BrowserGameplay.md Phase 4). A mouse click is the most likely first
/// gesture on a web page, so it is checked explicitly here in addition to the
/// key/gamepad coverage from isAnyInputPressed().
pub fn isUserGesture() bool {
    if (rl.isMouseButtonPressed(.left) or rl.isMouseButtonPressed(.right)) return true;
    if (touch.anyTapPressed()) return true;
    return isAnyInputPressed();
}

pub fn isAnyGamepadButtonPressed() bool {
    var gamepad_index: i32 = 0;
    while (gamepad_index < config.MAX_GAMEPADS) : (gamepad_index += 1) {
        if (rl.isGamepadAvailable(gamepad_index)) {
            var button: i32 = 0;
            while (button < 15) : (button += 1) {
                if (rl.isGamepadButtonPressed(gamepad_index, @enumFromInt(button))) {
                    return true;
                }
            }
        }
    }
    return false;
}
