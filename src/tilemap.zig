//! Tilemap module - Handles level data, collision tiles, and rendering

const std = @import("std");
const rl = @import("raylib");
const config = @import("config.zig");
const upgrades = @import("upgrades.zig");
const tile_sprite = @import("tile_sprite.zig");

pub const TileType = enum(u8) {
    empty = 0,
    solid = 1, // Platform/ground
    chip = 2, // Decorative chip (solid)
    trace = 3, // PCB trace (decorative, non-solid)
    capacitor = 4, // Decorative capacitor (solid)
    spawn = 5, // Player spawn point
    bug_spawn = 6, // Bug spawn point
    casing = 7, // Solid mass that walls and thick floors are made of
};

pub const BackgroundTheme = enum {
    motherboard,
    cooling_bay,
    core_chamber,
    silicon_ascent, // Level 4 — vertical hardware climb
    rollback, // Level 5 - back through the commit history, right to left
    thermal, // Level 6 - the overheating part of the machine
};

pub const Tilemap = struct {
    tiles: [config.MAX_LEVEL_HEIGHT][config.MAX_LEVEL_WIDTH]TileType,
    level_width: i32, // Runtime level width in tiles
    level_height: i32, // Runtime level height in tiles
    background_theme: BackgroundTheme,
    background_time: f32,
    /// System state: false = badly bugged (chaotic light flicker),
    /// true = optimized (ordered sequential chase). Set once the player runs
    /// the optimizing script; every level rebuilds the tilemap and starts false.
    system_optimized: bool,

    const Self = @This();

    /// Create a tilemap with the given dimensions (in tiles).
    /// Dimensions are clamped to compile-time maximums.
    pub fn init(level_width: i32, level_height: i32) Self {
        const w = @min(level_width, config.MAX_LEVEL_WIDTH);
        const h = @min(level_height, config.MAX_LEVEL_HEIGHT);
        var tilemap = Self{
            .tiles = undefined,
            .level_width = w,
            .level_height = h,
            .background_theme = .motherboard,
            .background_time = 0.0,
            .system_optimized = false,
        };
        // Initialize all tiles within level bounds to empty
        for (0..@intCast(h)) |y| {
            for (0..@intCast(w)) |x| {
                tilemap.tiles[y][x] = .empty;
            }
        }
        return tilemap;
    }

    /// Create a tilemap using the default dimensions from config.
    pub fn initDefault() Self {
        return init(config.DEFAULT_LEVEL_WIDTH, config.DEFAULT_LEVEL_HEIGHT);
    }

    pub fn setBackgroundTheme(self: *Self, theme: BackgroundTheme) void {
        self.background_theme = theme;
        self.background_time = 0.0;
    }

    pub fn updateBackground(self: *Self, dt: f32) void {
        self.background_time += dt;
    }

    /// Level width in pixels.
    pub fn getLevelPixelWidth(self: *const Self) f32 {
        return @floatFromInt(self.level_width * config.TILE_SIZE);
    }

    /// Level height in pixels.
    pub fn getLevelPixelHeight(self: *const Self) f32 {
        return @floatFromInt(self.level_height * config.TILE_SIZE);
    }

    pub fn setTile(self: *Self, x: i32, y: i32, tile_type: TileType) void {
        if (x >= 0 and x < self.level_width and y >= 0 and y < self.level_height) {
            self.tiles[@intCast(y)][@intCast(x)] = tile_type;
        }
    }

    pub fn getTile(self: *const Self, x: i32, y: i32) TileType {
        if (x >= 0 and x < self.level_width and y >= 0 and y < self.level_height) {
            return self.tiles[@intCast(y)][@intCast(x)];
        }
        return .empty;
    }

    pub fn isSolid(self: *const Self, x: i32, y: i32) bool {
        const tile = self.getTile(x, y);
        return switch (tile) {
            .solid, .chip, .capacitor, .casing => true,
            else => false,
        };
    }

    pub fn checkCollision(self: *const Self, px: f32, py: f32, width: f32, height: f32) bool {
        // Check all tiles that the rectangle overlaps
        const left: i32 = @intFromFloat(@floor(px / @as(f32, @floatFromInt(config.TILE_SIZE))));
        const right: i32 = @intFromFloat(@floor((px + width - 1) / @as(f32, @floatFromInt(config.TILE_SIZE))));
        const top: i32 = @intFromFloat(@floor(py / @as(f32, @floatFromInt(config.TILE_SIZE))));
        const bottom: i32 = @intFromFloat(@floor((py + height - 1) / @as(f32, @floatFromInt(config.TILE_SIZE))));

        var y = top;
        while (y <= bottom) : (y += 1) {
            var x = left;
            while (x <= right) : (x += 1) {
                if (self.isSolid(x, y)) {
                    return true;
                }
            }
        }
        return false;
    }

    /// Render visible tiles, culling to the camera viewport.
    /// `cam_x` / `cam_y` are the top-left world-pixel coordinates of the viewport.
    /// Without a texture (it failed to load), tiles are plain boxes.
    pub fn render(self: *const Self, texture: ?rl.Texture2D, cam_x: f32, cam_y: f32) void {
        const ts: f32 = @floatFromInt(config.TILE_SIZE);
        const vw = config.VIEW_WIDTH;
        const vh = config.VIEW_HEIGHT;

        // Visible tile range with 1-tile padding for partially visible edges
        const col0 = @max(@as(i32, 0), @as(i32, @intFromFloat(@floor(cam_x / ts))) - 1);
        const col1 = @min(self.level_width, @as(i32, @intFromFloat(@ceil((cam_x + vw) / ts))) + 1);
        const row0 = @max(@as(i32, 0), @as(i32, @intFromFloat(@floor(cam_y / ts))) - 1);
        const row1 = @min(self.level_height, @as(i32, @intFromFloat(@ceil((cam_y + vh) / ts))) + 1);

        // If the camera is entirely outside the level (e.g. a stale camera on
        // the first frame after a level transition), the visible range can be
        // empty or inverted (col0 > col1). Bail out rather than letting the
        // `start..end` ranges below underflow into an integer-overflow panic.
        if (col1 <= col0 or row1 <= row0) return;

        const start_col: usize = @intCast(col0);
        const end_col: usize = @intCast(col1);
        const start_row: usize = @intCast(row0);
        const end_row: usize = @intCast(row1);

        for (start_row..end_row) |y| {
            for (start_col..end_col) |x| {
                self.renderTile(texture, @intCast(x), @intCast(y));
            }
        }
    }

    fn renderTile(self: *const Self, texture: ?rl.Texture2D, x: i32, y: i32) void {
        const tile = self.getTile(x, y);
        const px = x * config.TILE_SIZE;
        const py = y * config.TILE_SIZE;
        if (tile == .casing) return self.renderCasing(x, y);
        const tex = texture orelse {
            switch (tile) {
                .solid => rl.drawRectangle(px, py, config.TILE_SIZE, config.TILE_SIZE, config.PLATFORM_COLOR),
                .chip, .capacitor => rl.drawRectangle(px, py, config.TILE_SIZE, config.TILE_SIZE, config.CHIP_COLOR),
                .trace => rl.drawRectangle(px, py + 6, config.TILE_SIZE, 4, config.TRACE_COLOR),
                else => {},
            }
            return;
        };

        const place = tile_sprite.Place.of(self.getTile(x - 1, y) == tile, self.getTile(x + 1, y) == tile);
        const variety = tile_sprite.varietyAt(x, y);
        const Piece = tile_sprite.Piece;
        const piece = switch (tile) {
            .solid => blk: {
                // Each lamp blinks slowly, at its own time.
                const offset: f32 = @floatFromInt(variety % 60);
                break :blk Piece.board(place, variety, @sin(self.background_time * 2.2 + offset) > -0.2);
            },
            .chip => Piece.microchip(place, variety),
            .capacitor => Piece.capacitor(@intCast(x)),
            .trace => Piece.trace(variety),
            else => return,
        };
        tile_sprite.draw(tex, piece, @floatFromInt(px), @floatFromInt(py), rl.Color.white);
    }

    /// Dark plating, with a lit edge wherever PM could stand on it or touch it.
    fn renderCasing(self: *const Self, x: i32, y: i32) void {
        const size = config.TILE_SIZE;
        const px = x * size;
        const py = y * size;
        const edge = rl.Color{ .r = 104, .g = 112, .b = 138, .a = 255 };
        rl.drawRectangle(px, py, size, size, .{ .r = 38, .g = 42, .b = 56, .a = 255 });

        // Panels four tiles square, with a seam between them and the odd vent or rivet.
        const seam = rl.Color{ .r = 26, .g = 29, .b = 40, .a = 255 };
        if (@mod(x, 4) == 0) rl.drawRectangle(px, py, 2, size, seam);
        if (@mod(y, 4) == 0) rl.drawRectangle(px, py, size, 2, seam);
        const variety = tile_sprite.varietyAt(@divFloor(x, 4), @divFloor(y, 4));
        if (variety % 3 == 0 and @mod(x, 4) != 0 and @mod(y, 4) != 0) {
            for ([_]i32{ 4, 10 }) |slot| rl.drawRectangle(px, py + slot, size, 2, seam);
        } else if (@mod(x, 4) == 0 and @mod(y, 4) == 0) {
            rl.drawRectangle(px + 5, py + 5, 3, 3, .{ .r = 70, .g = 76, .b = 96, .a = 255 });
        }

        if (!self.isSolid(x - 1, y)) rl.drawRectangle(px, py, 2, size, edge);
        if (!self.isSolid(x + 1, y)) rl.drawRectangle(px + size - 2, py, 2, size, edge);
        if (!self.isSolid(x, y + 1)) rl.drawRectangle(px, py + size - 2, size, 2, edge);
        if (!self.isSolid(x, y - 1)) { // a floor: gold, like the boards' traces
            rl.drawRectangle(px, py, size, 5, .{ .r = 84, .g = 70, .b = 40, .a = 255 });
            rl.drawRectangle(px, py, size, 3, .{ .r = 226, .g = 178, .b = 84, .a = 255 });
        }
    }

    pub fn renderBackground(self: *const Self) void {
        const lw = self.level_width * config.TILE_SIZE;
        const lh = self.level_height * config.TILE_SIZE;

        switch (self.background_theme) {
            .motherboard => self.renderMotherboardBackground(lw, lh),
            .cooling_bay => self.renderCoolingBayBackground(lw, lh),
            .core_chamber => self.renderCoreChamberBackground(lw, lh),
            .silicon_ascent => self.renderSiliconAscentBackground(lw, lh),
            .rollback => self.renderRollbackBackground(lw, lh),
            .thermal => self.renderThermalBackground(lw, lh),
        }
    }

    fn renderMotherboardBackground(self: *const Self, lw: i32, lh: i32) void {
        const base_color = rl.Color{ .r = 15, .g = 32, .b = 36, .a = 255 };
        const trace_color = rl.Color{ .r = 32, .g = 68, .b = 72, .a = 255 };
        const node_color = rl.Color{ .r = 78, .g = 162, .b = 148, .a = 150 };
        const module_color = rl.Color{ .r = 28, .g = 46, .b = 54, .a = 190 };
        const accent_color = rl.Color{ .r = 92, .g = 212, .b = 170, .a = 220 };

        rl.drawRectangle(0, 0, lw, lh, base_color);
        self.drawCircuitMesh(lw, lh, 72, 112, trace_color, node_color);

        var bus_y: i32 = 68;
        while (bus_y < lh - 24) : (bus_y += 92) {
            self.drawDataBus(0, bus_y, lw, 8, 0.35 + @as(f32, @floatFromInt(bus_y)) * 0.013, rl.Color{ .r = 34, .g = 88, .b = 82, .a = 180 }, accent_color);
        }

        var module_x: i32 = 90;
        var module_index: i32 = 0;
        while (module_x < lw) : (module_x += 320) {
            const module_y = 88 + @mod(module_index, @as(i32, 3)) * 104;
            self.drawBoardModule(
                module_x,
                module_y,
                96,
                48,
                if (@mod(module_index, @as(i32, 2)) == 0) "I/O" else "RAM",
                module_color,
                accent_color,
                @as(f32, @floatFromInt(module_index)) * 0.8,
            );
            self.drawCoolingFan(
                module_x + 156,
                module_y + 24,
                27,
                5,
                2.8 + @as(f32, @floatFromInt(module_index)) * 0.4,
                rl.Color{ .r = 38, .g = 64, .b = 72, .a = 170 },
                rl.Color{ .r = 116, .g = 188, .b = 198, .a = 120 },
            );
            module_index += 1;
        }

        var chipset_x: i32 = 220;
        while (chipset_x < lw) : (chipset_x += 460) {
            self.drawProcessorSocket(
                chipset_x,
                228,
                140,
                88,
                "CHIPSET",
                rl.Color{ .r = 28, .g = 52, .b = 58, .a = 210 },
                rl.Color{ .r = 52, .g = 96, .b = 104, .a = 255 },
                rl.Color{ .r = 102, .g = 230, .b = 178, .a = 255 },
                0.5 + @as(f32, @floatFromInt(chipset_x)) * 0.01,
            );
        }
    }

    fn renderCoolingBayBackground(self: *const Self, lw: i32, lh: i32) void {
        const base_color = rl.Color{ .r = 14, .g = 24, .b = 36, .a = 255 };
        const vent_color = rl.Color{ .r = 34, .g = 52, .b = 72, .a = 200 };
        const slat_color = rl.Color{ .r = 74, .g = 110, .b = 146, .a = 120 };
        const light_off = rl.Color{ .r = 42, .g = 64, .b = 84, .a = 180 };
        const light_on = rl.Color{ .r = 88, .g = 216, .b = 255, .a = 240 };
        const gpu_body = rl.Color{ .r = 26, .g = 36, .b = 52, .a = 210 };

        rl.drawRectangle(0, 0, lw, lh, base_color);
        self.drawCircuitMesh(lw, lh, 104, 160, rl.Color{ .r = 24, .g = 38, .b = 54, .a = 255 }, rl.Color{ .r = 76, .g = 126, .b = 170, .a = 90 });

        var bay_x: i32 = 56;
        var bay_index: i32 = 0;
        while (bay_x < lw) : (bay_x += 256) {
            self.drawVentColumn(bay_x, 56, 98, lh - 112, vent_color, slat_color);
            self.drawCoolingFan(
                bay_x + 49,
                142,
                34,
                6,
                -4.2 - @as(f32, @floatFromInt(bay_index)) * 0.35,
                rl.Color{ .r = 42, .g = 66, .b = 88, .a = 190 },
                rl.Color{ .r = 138, .g = 190, .b = 228, .a = 140 },
            );
            self.drawCoolingFan(
                bay_x + 49,
                318,
                30,
                5,
                3.4 + @as(f32, @floatFromInt(bay_index)) * 0.25,
                rl.Color{ .r = 40, .g = 58, .b = 80, .a = 180 },
                rl.Color{ .r = 112, .g = 170, .b = 210, .a = 120 },
            );

            self.drawBoardModule(
                bay_x + 118,
                108 + @mod(bay_index, @as(i32, 2)) * 132,
                122,
                38,
                "GPU",
                gpu_body,
                light_on,
                1.1 + @as(f32, @floatFromInt(bay_index)) * 0.7,
            );
            self.drawLightStrip(bay_x + 126, 158 + @mod(bay_index, @as(i32, 2)) * 132, 8, 12, light_off, light_on, 0.5 + @as(f32, @floatFromInt(bay_index)));
            rl.drawRectangle(bay_x + 118, 176 + @mod(bay_index, @as(i32, 2)) * 132, 136, 4, rl.Color{ .r = 84, .g = 128, .b = 170, .a = 120 });
            rl.drawRectangle(bay_x + 118, 186 + @mod(bay_index, @as(i32, 2)) * 132, 148, 3, rl.Color{ .r = 64, .g = 102, .b = 146, .a = 100 });
            self.drawDataBus(bay_x + 106, 86, 150, 6, 0.25 + @as(f32, @floatFromInt(bay_index)) * 0.5, rl.Color{ .r = 36, .g = 74, .b = 104, .a = 160 }, light_on);
            self.drawDataBus(bay_x + 102, 388, 164, 6, 0.85 + @as(f32, @floatFromInt(bay_index)) * 0.45, rl.Color{ .r = 28, .g = 62, .b = 90, .a = 160 }, light_on);
            bay_index += 1;
        }
    }

    fn renderCoreChamberBackground(self: *const Self, lw: i32, lh: i32) void {
        const base_color = rl.Color{ .r = 22, .g = 14, .b = 24, .a = 255 };
        const trace_color = rl.Color{ .r = 70, .g = 34, .b = 56, .a = 220 };
        const node_color = rl.Color{ .r = 255, .g = 148, .b = 88, .a = 110 };
        const cpu_energy = rl.Color{ .r = 255, .g = 120, .b = 92, .a = 255 };
        const gpu_energy = rl.Color{ .r = 98, .g = 214, .b = 255, .a = 255 };

        rl.drawRectangle(0, 0, lw, lh, base_color);
        self.drawCircuitMesh(lw, lh, 88, 144, trace_color, node_color);

        var beam_x: i32 = 52;
        while (beam_x < lw) : (beam_x += 172) {
            // Chaos: beams strobe erratically; optimized: slow synchronized breathing.
            const beam_alpha: u8 = @intFromFloat(30.0 + self.lightSignal(beam_x * 13, 0, 2.0, 0.0) * 44.0);
            rl.drawRectangle(beam_x, 0, 10, lh, rl.Color{ .r = 78, .g = 34, .b = 64, .a = beam_alpha });
            rl.drawRectangle(beam_x + 3, 0, 4, lh, rl.Color{ .r = 255, .g = 136, .b = 102, .a = beam_alpha + 20 });
        }

        var core_x: i32 = 64;
        var core_index: i32 = 0;
        while (core_x < lw) : (core_x += 332) {
            const upper_y = 74 + @mod(core_index, @as(i32, 2)) * 24;
            const lower_y = 276 - @mod(core_index, @as(i32, 2)) * 18;

            self.drawProcessorSocket(
                core_x,
                upper_y,
                132,
                84,
                "CPU",
                rl.Color{ .r = 46, .g = 24, .b = 34, .a = 220 },
                rl.Color{ .r = 88, .g = 34, .b = 52, .a = 255 },
                cpu_energy,
                0.4 + @as(f32, @floatFromInt(core_index)) * 0.7,
            );
            self.drawProcessorSocket(
                core_x + 148,
                lower_y,
                144,
                92,
                "GPU",
                rl.Color{ .r = 26, .g = 26, .b = 42, .a = 220 },
                rl.Color{ .r = 34, .g = 56, .b = 86, .a = 255 },
                gpu_energy,
                1.2 + @as(f32, @floatFromInt(core_index)) * 0.8,
            );
            self.drawCoolingFan(
                core_x + 292,
                upper_y + 42,
                23,
                6,
                5.0 + @as(f32, @floatFromInt(core_index)) * 0.4,
                rl.Color{ .r = 70, .g = 36, .b = 48, .a = 190 },
                rl.Color{ .r = 255, .g = 164, .b = 116, .a = 120 },
            );
            self.drawDataBus(core_x - 14, upper_y + 106, 318, 8, 0.7 + @as(f32, @floatFromInt(core_index)) * 0.4, rl.Color{ .r = 78, .g = 40, .b = 58, .a = 170 }, cpu_energy);
            self.drawDataBus(core_x - 22, lower_y - 20, 326, 8, 1.3 + @as(f32, @floatFromInt(core_index)) * 0.4, rl.Color{ .r = 34, .g = 66, .b = 92, .a = 170 }, gpu_energy);
            core_index += 1;
        }
    }

    fn drawCircuitMesh(_: *const Self, lw: i32, lh: i32, horizontal_step: i32, vertical_step: i32, trace_color: rl.Color, node_color: rl.Color) void {
        var y: i32 = 36;
        while (y < lh) : (y += horizontal_step) {
            rl.drawRectangle(0, y, lw, 2, trace_color);
        }

        var x: i32 = 56;
        while (x < lw) : (x += vertical_step) {
            rl.drawRectangle(x, 0, 2, lh, trace_color);
        }

        var node_y: i32 = 36;
        while (node_y < lh) : (node_y += horizontal_step) {
            var node_x: i32 = 56;
            while (node_x < lw) : (node_x += vertical_step) {
                rl.drawCircle(node_x, node_y, 3, node_color);
            }
        }
    }

    fn drawDataBus(self: *const Self, x: i32, y: i32, width: i32, thickness: i32, phase: f32, base_color: rl.Color, pulse_color: rl.Color) void {
        const bus_seed = self.hashFloat(x * 31 + y * 17 + width * 13 + @as(i32, @intFromFloat(phase * 100.0)));
        const pulse_width: i32 = 42 + @as(i32, @intFromFloat(bus_seed * 24.0));
        const travel_span = width + pulse_width + 96;
        const progress = @mod(self.background_time * 110.0 + phase * 90.0, @as(f32, @floatFromInt(travel_span)));
        const pulse_x = x + @as(i32, @intFromFloat(progress)) - pulse_width;

        rl.drawRectangle(x, y, width, thickness, base_color);

        const bus_light_seed = x * 13 + y * 7;
        var packet_index: i32 = 0;
        while (packet_index < 4) : (packet_index += 1) {
            const packet_seed = self.hashFloat(x * 19 + y * 23 + width * 5 + packet_index * 97 + @as(i32, @intFromFloat(phase * 140.0)));
            const packet_width: i32 = 10 + @as(i32, @intFromFloat(packet_seed * 18.0));
            const packet_gap: i32 = 24 + @as(i32, @intFromFloat(packet_seed * 36.0));
            const packet_offset = packet_index * (packet_gap + 18) + @as(i32, @intFromFloat(packet_seed * 30.0));
            var packet_x = pulse_x - packet_offset;
            const glow = self.lightSignal(bus_light_seed, packet_index, 4.8, phase * 2.0);
            const packet_alpha: u8 = @intFromFloat(110.0 + glow * 120.0);

            // Chaos: scramble bus traffic by jittering each packet ±6 px;
            // when optimized, packets glide along their exact track.
            if (!self.system_optimized) {
                packet_x += @as(i32, @intFromFloat(self.lightSignal(bus_light_seed, packet_index + 13, 0.0, 0.0) * 12.0)) - 6;
            }

            rl.drawRectangle(packet_x, y - 1, packet_width, thickness + 2, rl.Color{
                .r = pulse_color.r,
                .g = pulse_color.g,
                .b = pulse_color.b,
                .a = packet_alpha,
            });
        }

        var node_x: i32 = x + 14;
        var node_index: i32 = 0;
        while (node_x < x + width) {
            const node_seed = self.hashFloat(x * 11 + y * 29 + width * 7 + node_index * 53);
            const node_height = thickness + 3 + @as(i32, @intFromFloat(node_seed * 3.0));
            const node_alpha: u8 = @intFromFloat(80.0 + node_seed * 50.0);
            rl.drawRectangle(node_x, y - @divTrunc(node_height - thickness, 2), 5, node_height, rl.Color{
                .r = pulse_color.r,
                .g = pulse_color.g,
                .b = pulse_color.b,
                .a = node_alpha,
            });

            node_x += 24 + @as(i32, @intFromFloat(node_seed * 34.0));
            node_index += 1;
        }
    }

    fn hashFloat(_: *const Self, value: i32) f32 {
        const x = @as(f32, @floatFromInt(@mod(value * 73 + 19, 997)));
        return x / 997.0;
    }

    /// Intensity 0..1 for light `index` of an element identified by `seed`.
    /// Un-optimized: time-quantized deterministic noise — each light flips
    /// independently every ~90 ms with no spatial or temporal pattern (chaos).
    /// Optimized: an ordered chase — lights march on one after another.
    /// Needs no mutable state, so it stays callable from `*const` render paths.
    fn lightSignal(self: *const Self, seed: i32, index: i32, speed: f32, phase: f32) f32 {
        if (!self.system_optimized) {
            const step: i32 = @intFromFloat(@floor(self.background_time / 0.09));
            return self.hashFloat(seed * 31 + index * 57 + step * 101);
        }
        const wave = @sin(self.background_time * speed - @as(f32, @floatFromInt(index)) * 0.9 + phase);
        return wave * 0.5 + 0.5;
    }

    fn drawCoolingFan(self: *const Self, cx: i32, cy: i32, radius: i32, blade_count: i32, spin_speed: f32, housing_color: rl.Color, blade_color: rl.Color) void {
        const outer_radius = radius + 8;
        const tau = @as(f32, std.math.pi * 2.0);
        const spin = self.background_time * spin_speed;

        rl.drawCircle(cx, cy, @floatFromInt(outer_radius), rl.Color{ .r = housing_color.r, .g = housing_color.g, .b = housing_color.b, .a = 70 });
        rl.drawCircle(cx, cy, @floatFromInt(radius + 3), housing_color);
        rl.drawCircle(cx, cy, @floatFromInt(radius - 5), rl.Color{ .r = 16, .g = 22, .b = 30, .a = 220 });

        var blade: i32 = 0;
        while (blade < blade_count) : (blade += 1) {
            const angle = spin + (@as(f32, @floatFromInt(blade)) * tau / @as(f32, @floatFromInt(blade_count)));
            const left_angle = angle - 0.4;
            const right_angle = angle + 0.4;
            const root_radius = @as(f32, @floatFromInt(radius)) * 0.18;
            const tip_radius = @as(f32, @floatFromInt(radius)) * 0.78;
            const center_x = @as(f32, @floatFromInt(cx));
            const center_y = @as(f32, @floatFromInt(cy));

            rl.drawTriangle(
                .{ .x = center_x + @cos(angle) * root_radius, .y = center_y + @sin(angle) * root_radius },
                // Counterclockwise on screen, or raylib doesn't draw it.
                .{ .x = center_x + @cos(right_angle) * tip_radius, .y = center_y + @sin(right_angle) * tip_radius },
                .{ .x = center_x + @cos(left_angle) * tip_radius, .y = center_y + @sin(left_angle) * tip_radius },
                blade_color,
            );
        }

        rl.drawCircle(cx, cy, 7, rl.Color{ .r = 170, .g = 188, .b = 204, .a = 210 });
        rl.drawRectangle(cx - outer_radius, cy - 1, outer_radius * 2, 2, rl.Color{ .r = 190, .g = 210, .b = 222, .a = 70 });
        rl.drawRectangle(cx - 1, cy - outer_radius, 2, outer_radius * 2, rl.Color{ .r = 190, .g = 210, .b = 222, .a = 70 });
    }

    fn drawVentColumn(_: *const Self, x: i32, y: i32, width: i32, height: i32, panel_color: rl.Color, slat_color: rl.Color) void {
        rl.drawRectangle(x, y, width, height, panel_color);
        rl.drawRectangleLines(x, y, width, height, rl.Color{ .r = 90, .g = 124, .b = 152, .a = 120 });

        var slat_y: i32 = y + 12;
        while (slat_y < y + height - 8) : (slat_y += 10) {
            rl.drawRectangle(x + 8, slat_y, width - 16, 3, slat_color);
        }
    }

    fn drawBoardModule(self: *const Self, x: i32, y: i32, width: i32, height: i32, label: [:0]const u8, body_color: rl.Color, accent_color: rl.Color, phase: f32) void {
        rl.drawRectangle(x, y, width, height, body_color);
        rl.drawRectangleLines(x, y, width, height, rl.Color{ .r = accent_color.r, .g = accent_color.g, .b = accent_color.b, .a = 90 });
        rl.drawText(label, x + 10, y + 8, 10, accent_color);

        var pin_x: i32 = x + 6;
        while (pin_x < x + width - 4) : (pin_x += 14) {
            rl.drawRectangle(pin_x, y - 3, 6, 3, rl.Color{ .r = 156, .g = 144, .b = 90, .a = 180 });
            rl.drawRectangle(pin_x, y + height, 6, 3, rl.Color{ .r = 156, .g = 144, .b = 90, .a = 180 });
        }

        const led_seed = x * 13 + y * 7;
        var led: i32 = 0;
        while (led < 4) : (led += 1) {
            const led_on = self.lightSignal(led_seed, led, 3.2, phase) >= 0.5;
            const led_color = if (led_on)
                accent_color
            else
                rl.Color{ .r = 42, .g = 56, .b = 64, .a = 200 };
            rl.drawCircle(x + 14 + led * 14, y + height - 10, 3, led_color);
        }
    }

    fn drawProcessorSocket(self: *const Self, x: i32, y: i32, width: i32, height: i32, label: [:0]const u8, socket_color: rl.Color, core_color: rl.Color, energy_color: rl.Color, phase: f32) void {
        rl.drawRectangle(x, y, width, height, socket_color);
        rl.drawRectangleLines(x, y, width, height, rl.Color{ .r = energy_color.r, .g = energy_color.g, .b = energy_color.b, .a = 110 });
        rl.drawRectangle(x + 10, y + 10, width - 20, height - 20, core_color);
        rl.drawRectangleLines(x + 10, y + 10, width - 20, height - 20, rl.Color{ .r = 220, .g = 220, .b = 230, .a = 60 });
        rl.drawText(label, x + 12, y + height - 18, 10, energy_color);

        var pin_x: i32 = x + 10;
        while (pin_x < x + width - 6) : (pin_x += 14) {
            rl.drawRectangle(pin_x, y - 4, 6, 4, rl.Color{ .r = 168, .g = 158, .b = 96, .a = 180 });
            rl.drawRectangle(pin_x, y + height, 6, 4, rl.Color{ .r = 168, .g = 158, .b = 96, .a = 180 });
        }

        var pin_y: i32 = y + 12;
        while (pin_y < y + height - 8) : (pin_y += 14) {
            rl.drawRectangle(x - 4, pin_y, 4, 6, rl.Color{ .r = 168, .g = 158, .b = 96, .a = 180 });
            rl.drawRectangle(x + width, pin_y, 4, 6, rl.Color{ .r = 168, .g = 158, .b = 96, .a = 180 });
        }

        const cell_gap: i32 = 6;
        const cell_width = @divTrunc(width - 34, 2);
        const cell_height = @divTrunc(height - 38, 2);
        const cell_seed = x * 13 + y * 7;
        var row: i32 = 0;
        while (row < 2) : (row += 1) {
            var col: i32 = 0;
            while (col < 2) : (col += 1) {
                const cell_x = x + 16 + col * (cell_width + cell_gap);
                const cell_y = y + 16 + row * (cell_height + cell_gap);
                const signal = self.lightSignal(cell_seed, row * 2 + col, 2.8, phase);
                // Chaos: each cell's alpha jumps discretely; optimized: smooth breathing.
                const glow_alpha: u8 = if (self.system_optimized)
                    @intFromFloat(70.0 + signal * 120.0)
                else
                    @intFromFloat(70.0 + signal * 150.0);
                rl.drawRectangle(cell_x, cell_y, cell_width, cell_height, rl.Color{ .r = core_color.r, .g = core_color.g, .b = core_color.b, .a = 230 });
                rl.drawRectangle(cell_x + 4, cell_y + 4, cell_width - 8, cell_height - 8, rl.Color{
                    .r = energy_color.r,
                    .g = energy_color.g,
                    .b = energy_color.b,
                    .a = glow_alpha,
                });
            }
        }
    }

    fn drawLightStrip(self: *const Self, x: i32, y: i32, count: i32, spacing: i32, off_color: rl.Color, on_color: rl.Color, phase: f32) void {
        const strip_seed = x * 13 + y * 7;
        var light: i32 = 0;
        while (light < count) : (light += 1) {
            const active = self.lightSignal(strip_seed, light, 4.0, phase) >= 0.45;
            const color = if (active) on_color else off_color;
            rl.drawRectangle(x + light * spacing, y, 8, 4, color);
        }
    }

    fn renderSiliconAscentBackground(self: *const Self, lw: i32, lh: i32) void {
        const base_color = rl.Color{ .r = 12, .g = 18, .b = 30, .a = 255 };
        const trace_color = rl.Color{ .r = 20, .g = 38, .b = 62, .a = 255 };
        const node_color = rl.Color{ .r = 54, .g = 132, .b = 210, .a = 100 };
        const accent_color = rl.Color{ .r = 70, .g = 194, .b = 255, .a = 255 };
        const ram_body_color = rl.Color{ .r = 22, .g = 38, .b = 62, .a = 210 };

        rl.drawRectangle(0, 0, lw, lh, base_color);

        // Circuit mesh — tighter horizontal spacing than other themes to sell height
        self.drawCircuitMesh(lw, lh, 120, 80, trace_color, node_color);

        // Heatsink fin columns: groups of 4 tall thin fins spanning the full level height
        var fin_x: i32 = 20;
        while (fin_x < lw) : (fin_x += 116) {
            const col_i = @divTrunc(fin_x - 20, 116);
            var fin: i32 = 0;
            while (fin < 4) : (fin += 1) {
                const fx = fin_x + fin * 7;
                const alpha: u8 = @intFromFloat(
                    80.0 + (@sin(self.background_time * 1.2 +
                        @as(f32, @floatFromInt(col_i)) * 0.9 +
                        @as(f32, @floatFromInt(fin)) * 0.45) * 0.5 + 0.5) * 68.0,
                );
                rl.drawRectangle(fx, 0, 4, lh, rl.Color{ .r = 36, .g = 56, .b = 90, .a = alpha });
            }
        }

        // Horizontal data buses repeating up the full level height
        var bus_y: i32 = 60;
        while (bus_y < lh) : (bus_y += 180) {
            const phase: f32 = 0.2 + @as(f32, @floatFromInt(bus_y)) * 0.005;
            self.drawDataBus(0, bus_y, lw, 6, phase, rl.Color{ .r = 28, .g = 58, .b = 94, .a = 155 }, accent_color);
        }

        // RAM sticks and cooling fans, tiling vertically across the full level height
        var tile_y: i32 = 0;
        while (tile_y < lh) : (tile_y += 400) {
            const ti = @divTrunc(tile_y, 400);
            var col_x: i32 = 44 + @mod(ti, @as(i32, 2)) * 56;
            while (col_x < lw) : (col_x += 220) {
                const ci = @divTrunc(col_x - 44 - @mod(ti, @as(i32, 2)) * 56, 220);
                const sy = tile_y + 24 + @mod(ci, @as(i32, 3)) * 72;
                const phase: f32 = @as(f32, @floatFromInt(ti)) * 0.7 + @as(f32, @floatFromInt(ci)) * 1.4;

                self.drawRamStick(col_x, sy, 18, 86, ram_body_color, accent_color, phase);
                if (col_x + 24 < lw) {
                    self.drawRamStick(col_x + 24, sy + 40, 18, 86, ram_body_color, accent_color, phase + 0.65);
                }

                if (col_x + 108 < lw and sy + 120 < lh) {
                    self.drawCoolingFan(
                        col_x + 108,
                        sy + 80,
                        20,
                        6,
                        -2.5 - @as(f32, @floatFromInt(ci + ti)) * 0.4,
                        rl.Color{ .r = 26, .g = 44, .b = 72, .a = 180 },
                        rl.Color{ .r = 88, .g = 180, .b = 242, .a = 128 },
                    );
                }
            }
        }

        // Board modules with DDR5 label, tiling vertically
        var mod_y: i32 = 80;
        while (mod_y < lh) : (mod_y += 340) {
            const mi = @divTrunc(mod_y - 80, 340);
            const mod_start_x = 110 + @mod(mi, @as(i32, 2)) * 44;
            var mod_x: i32 = mod_start_x;
            while (mod_x < lw - 88) : (mod_x += 268) {
                const mxi = @divTrunc(mod_x - mod_start_x, 268);
                self.drawBoardModule(
                    mod_x,
                    mod_y + @mod(mxi, @as(i32, 2)) * 48,
                    92,
                    38,
                    "DDR5",
                    ram_body_color,
                    accent_color,
                    @as(f32, @floatFromInt(mi)) * 0.9 + @as(f32, @floatFromInt(mxi)) * 1.5,
                );
            }
        }

        // Processor sockets near the summit (low y values = top of the climb)
        var sock_x: i32 = 72;
        while (sock_x < lw) : (sock_x += 368) {
            const si = @divTrunc(sock_x - 72, 368);
            self.drawProcessorSocket(
                sock_x,
                44 + @mod(si, @as(i32, 2)) * 52,
                130,
                82,
                "SoC",
                rl.Color{ .r = 18, .g = 32, .b = 54, .a = 220 },
                rl.Color{ .r = 36, .g = 70, .b = 114, .a = 255 },
                accent_color,
                0.45 + @as(f32, @floatFromInt(si)) * 0.85,
            );
        }
    }

    /// The project's history as a commit graph, with the newest commit at the right.
    /// Everything flows left, the way PM is going.
    fn renderRollbackBackground(self: *const Self, lw: i32, lh: i32) void {
        rl.drawRectangle(0, 0, lw, lh, .{ .r = 30, .g = 22, .b = 16, .a = 255 });
        self.drawCircuitMesh(lw, lh, 96, 128, .{ .r = 44, .g = 33, .b = 24, .a = 255 }, .{ .r = 120, .g = 88, .b = 50, .a = 70 });

        // Faint rewind arrows drifting left.
        const spacing: i32 = 360;
        const drift: i32 = @intFromFloat(@mod(self.background_time * 36.0, @as(f32, spacing)));
        var row: i32 = 0;
        while (row * 230 < lh) : (row += 1) {
            var x: i32 = @mod(row, 2) * 180 - drift;
            while (x < lw + spacing) : (x += spacing) {
                for ([_]i32{ 0, 44 }) |second| {
                    const tip = rl.Vector2{ .x = @floatFromInt(x + second), .y = @floatFromInt(row * 230 + 120) };
                    const color = rl.Color{ .r = 255, .g = 190, .b = 100, .a = 20 };
                    rl.drawLineEx(tip, .{ .x = tip.x + 38, .y = tip.y - 38 }, 12, color);
                    rl.drawLineEx(tip, .{ .x = tip.x + 38, .y = tip.y + 38 }, 12, color);
                }
            }
        }

        const branches = [_]rl.Color{
            .{ .r = 236, .g = 164, .b = 72, .a = 255 },
            .{ .r = 206, .g = 92, .b = 82, .a = 255 },
            .{ .r = 98, .g = 170, .b = 150, .a = 255 },
        };
        const hashes = [_][:0]const u8{ "8f5566e", "37dd3fd", "677a9cb", "b6cf97d", "c52c62a" };
        const commit_gap: i32 = 144;
        var lane: i32 = 0;
        while (lane * 112 + 56 < lh) : (lane += 1) {
            const y = lane * 112 + 56;
            const color = branches[@intCast(@mod(lane, 3))];
            rl.drawRectangle(0, y - 1, lw, 3, withAlpha(color, 70));

            // A pulse running down the branch toward older commits.
            const trip: f32 = @floatFromInt(lw + 200);
            const gone = @mod(self.background_time * 130.0 + @as(f32, @floatFromInt(lane)) * 611.0, trip);
            rl.drawRectangle(lw - @as(i32, @intFromFloat(gone)), y - 2, 46, 5, withAlpha(color, 170));

            var i: i32 = 0;
            while (i * commit_gap < lw) : (i += 1) {
                const x = i * commit_gap + 40 + @mod(lane, 2) * 60;
                const seed = lane * 41 + i * 17;
                const glow = self.lightSignal(seed, i, 3.0, 0);
                // Some commits have a branch merged in from the lane below.
                if (@mod(seed, 3) == 0) {
                    const from = rl.Vector2{ .x = @floatFromInt(x), .y = @floatFromInt(y) };
                    rl.drawLineEx(from, .{ .x = from.x + 84, .y = from.y + 112 }, 3, withAlpha(color, 50));
                }
                rl.drawCircle(x, y, 9, withAlpha(color, @intFromFloat(24.0 + 60.0 * glow)));
                rl.drawCircle(x, y, 6, .{ .r = 30, .g = 22, .b = 16, .a = 255 });
                rl.drawCircle(x, y, 4, withAlpha(color, @intFromFloat(90.0 + 120.0 * glow)));
                if (@mod(seed, 2) == 0) rl.drawText(hashes[@intCast(@mod(seed, 5))], x + 12, y - 14, 10, withAlpha(color, 110));
            }
        }
    }

    /// Glowing heat pipes and stalled fans over a red-hot floor. Once the system is
    /// optimized, the fans get back up to speed.
    fn renderThermalBackground(self: *const Self, lw: i32, lh: i32) void {
        const time = self.background_time;
        const hot = rl.Color{ .r = 255, .g = 96, .b = 36, .a = 255 };
        rl.drawRectangleGradientV(0, 0, lw, lh, .{ .r = 26, .g = 10, .b = 16, .a = 255 }, .{ .r = 74, .g = 18, .b = 12, .a = 255 });
        self.drawCircuitMesh(lw, lh, 104, 136, .{ .r = 74, .g = 28, .b = 26, .a = 140 }, withAlpha(hot, 60));

        // Heat pipes, brightest at the bottom, with pulses of heat climbing them.
        var i: i32 = 0;
        while (i * 176 < lw) : (i += 1) {
            const x = i * 176 + 34;
            const glow = self.lightSignal(i * 29, i, 1.6, 0);
            rl.drawRectangle(x - 9, 0, 34, lh, .{ .r = 40, .g = 18, .b = 22, .a = 150 });
            rl.drawRectangleGradientV(x, 0, 16, lh, withAlpha(hot, 14), withAlpha(hot, @intFromFloat(70.0 + 45.0 * glow)));
            const trip: f32 = @floatFromInt(lh + 160);
            const climbed = @mod(time * 70.0 + @as(f32, @floatFromInt(i)) * 277.0, trip);
            rl.drawRectangleGradientV(x + 3, lh - @as(i32, @intFromFloat(climbed)), 10, 80, .{ .r = 255, .g = 190, .b = 90, .a = 120 }, withAlpha(hot, 0));
        }

        // Fans and temperature readouts, in staggered rows.
        const speed: f32 = if (self.system_optimized) 6.0 else 0.35;
        var row: i32 = 0;
        while (row * 230 + 110 < lh) : (row += 1) {
            i = 0;
            while (i * 352 < lw) : (i += 1) {
                const x = i * 352 + 138 + @mod(row, 2) * 176;
                const y = row * 230 + 110;
                self.drawCoolingFan(x, y, 38, 6, speed, .{ .r = 70, .g = 30, .b = 32, .a = 190 }, .{ .r = 150, .g = 74, .b = 54, .a = 190 });

                const readout = rl.Color{ .r = 255, .g = 132, .b = 70, .a = @intFromFloat(90.0 + 110.0 * self.lightSignal(row * 17 + i, i, 2.4, 0)) };
                rl.drawRectangle(x - 27, y + 58, 54, 20, .{ .r = 16, .g = 8, .b = 10, .a = 200 });
                rl.drawRectangleLines(x - 27, y + 58, 54, 20, withAlpha(hot, 90));
                const labels = [_][:0]const u8{ "104 C", "98 C", "112 C", "ERR" };
                const label = labels[@intCast(@mod(row * 3 + i, 4))];
                rl.drawText(label, x - @divTrunc(rl.measureText(label, 10), 2), y + 63, 10, readout);
            }
        }

        // Embers drifting up.
        i = 0;
        while (i * 46 < lw) : (i += 1) {
            const seed = self.hashFloat(i);
            const trip: f32 = @floatFromInt(lh);
            const up = @mod(time * (24.0 + 40.0 * seed) + seed * trip * 7.0, trip);
            const sway = @sin(time * 1.4 + seed * 40.0) * 10.0;
            rl.drawRectangleRec(.{ .x = @as(f32, @floatFromInt(i * 46)) + sway, .y = trip - up, .width = 3, .height = 3 }, .{ .r = 255, .g = 170, .b = 80, .a = @intFromFloat(170.0 * (1.0 - up / trip)) });
        }
    }

    fn withAlpha(color: rl.Color, alpha: u8) rl.Color {
        return .{ .r = color.r, .g = color.g, .b = color.b, .a = alpha };
    }

    // Vertical RAM stick module — signature element of the Silicon Ascent theme.
    fn drawRamStick(self: *const Self, x: i32, y: i32, width: i32, height: i32, body_color: rl.Color, accent_color: rl.Color, phase: f32) void {
        rl.drawRectangle(x, y, width, height, body_color);
        rl.drawRectangleLines(x, y, width, height, rl.Color{
            .r = accent_color.r,
            .g = accent_color.g,
            .b = accent_color.b,
            .a = 52,
        });
        // Gold edge connector fingers at bottom
        var fx: i32 = x + 2;
        while (fx < x + width - 2) : (fx += 5) {
            rl.drawRectangle(fx, y + height - 6, 3, 6, rl.Color{ .r = 166, .g = 146, .b = 72, .a = 200 });
        }
        // Key notch cut-out
        rl.drawRectangle(
            x + @divTrunc(width, 2) - 2,
            y + height - 8,
            4,
            8,
            rl.Color{ .r = 12, .g = 18, .b = 30, .a = 255 },
        );
        // Pulsing indicator on face
        const pulse: u8 = @intFromFloat(
            70.0 + self.lightSignal(x * 13 + y * 7, 0, 2.8, phase) * 95.0,
        );
        rl.drawCircle(
            x + @divTrunc(width, 2),
            y + 18,
            3,
            rl.Color{ .r = accent_color.r, .g = accent_color.g, .b = accent_color.b, .a = pulse },
        );
    }
};

// ---------------------------------------------------------------------------
// JSON level loading
// ---------------------------------------------------------------------------

const JsonCoord = struct { x: i32, y: i32 };
const JsonSegment = struct { x1: i32, x2: i32 };
const JsonGround = struct { y: i32, segments: []const JsonSegment };
const JsonPlatform = struct {
    x1: i32,
    x2: i32,
    y: i32,
    tile_type: []const u8,
    sparks: bool = false,
    // Marked for the hack upgrade: PM can launch the bugs standing on it.
    hackable: bool = false,
};
/// A filled rectangle of solid casing. `x2` and `y2` are exclusive.
const JsonBlock = struct { x1: i32, x2: i32, y1: i32, y2: i32 };
const JsonDecoration = struct {
    x1: i32,
    x2: i32,
    y: i32,
    tile_type: []const u8,
};
const JsonBug = struct {
    x: i32,
    y: i32,
    facing: []const u8,
    speed: f32 = 1.0,
    ai: []const u8 = "walker",
    // "bug" (red, one stomp), "beetle" (green, armored, two stomps) or "heisenbug"
    // (purple, can't be stomped while PM faces it; ignores `ai`).
    kind: []const u8 = "bug",
};
const JsonMovingPlatform = struct {
    x: i32,
    y: i32,
    width: i32,
    tile_type: []const u8 = "solid",
    axis: []const u8 = "horizontal",
    distance: i32,
    speed: f32 = 1.0,
    phase: f32 = 0.0,
};
/// `x` and `y` are the tile it bursts in, so its platform is at y + 1.
const JsonPop = struct { x: i32, y: i32, phase: f32 = 0.0 };
const JsonDisk = struct { x: i32, y: i32, upgrade: []const u8 };
const JsonLevelSchema = struct {
    name: []const u8,
    description: []const u8,
    width: i32,
    height: i32,
    spawn: JsonCoord,
    terminal: JsonCoord,
    ground: JsonGround,
    platforms: []const JsonPlatform,
    decorations: []const JsonDecoration,
    bugs: []const JsonBug,
    // Optional — Levels 1–3 omit this and default to an empty slice.
    moving_platforms: []const JsonMovingPlatform = &.{},
    // Optional - walls and thick floors. Platforms are laid over them.
    blocks: []const JsonBlock = &.{},
    // Optional — top-left tile coords of the Server Room door (1x2 tiles).
    // Levels without it default to null and auto-optimize at load.
    server_door: ?JsonCoord = null,
    // Optional - the upgrade disk hidden in this level.
    disk: ?JsonDisk = null,
    // Optional - cups of coffee, each refilling a hit point.
    coffee: []const JsonCoord = &.{},
    // Optional - hot spots that keep bursting out of the floor.
    pops: []const JsonPop = &.{},
    // Optional - an overheating level, which drains PM's battery until he has Cooldown.
    hot: bool = false,
};

pub const MAX_SPAWN_ENTRIES: usize = 64;

pub const AiType = enum {
    walker,
    jumper,
    /// Patrols slowly, then telegraphs and dashes when the player walks into
    /// its sight line on the same floor.
    charger,
};

/// Which enemy species to spawn. Beetles are the green, armored variant, and
/// heisenbugs can only be hit while PM isn't looking at them.
pub const BugKind = enum {
    bug,
    beetle,
    heisenbug,
};

pub const BugSpawn = struct {
    tile_x: i32,
    tile_y: i32,
    facing_right: bool,
    speed: f32,
    ai: AiType = .walker,
    kind: BugKind = .bug,
};

pub const SparkSpawn = struct {
    tile_x: i32,
    tile_y: i32,
};

pub const MAX_MOVING_PLATFORMS: usize = 16;

pub const MovingPlatformSpawn = struct {
    tile_x: i32,
    tile_y: i32,
    width_tiles: i32,
    tile_type: TileType,
    vertical: bool, // false = horizontal
    distance_tiles: i32,
    speed_tiles: f32,
    phase: f32,
};

pub const DiskSpawn = struct {
    tile_x: i32,
    tile_y: i32,
    upgrade: upgrades.Upgrade,
};

pub const MAX_COFFEES: usize = 8;

pub const CoffeeSpawn = struct { tile_x: i32, tile_y: i32 };

pub const MAX_POPS: usize = 64;

/// A hot spot. `phase` is where in its cycle it starts, 0 to 1.
pub const PopSpawn = struct { tile_x: i32, tile_y: i32, phase: f32 };

pub const MAX_HACK_PADS: usize = 16;

/// A platform marked `hackable`, in tiles. `x2` is exclusive, as in the JSON.
pub const HackPadSpawn = struct {
    x1: i32,
    x2: i32,
    y: i32,
};

pub const LevelData = struct {
    player_spawn_x: i32,
    player_spawn_y: i32,
    terminal_x: i32,
    terminal_y: i32,
    bug_spawns: [MAX_SPAWN_ENTRIES]BugSpawn,
    bug_count: usize,
    spark_spawns: [MAX_SPAWN_ENTRIES]SparkSpawn,
    spark_count: usize,
    moving_platforms: [MAX_MOVING_PLATFORMS]MovingPlatformSpawn,
    moving_platform_count: usize,
    server_door_x: i32,
    server_door_y: i32,
    has_server_door: bool,
    disk: ?DiskSpawn,
    hack_pads: [MAX_HACK_PADS]HackPadSpawn,
    hack_pad_count: usize,
    coffees: [MAX_COFFEES]CoffeeSpawn,
    coffee_count: usize,
    pops: [MAX_POPS]PopSpawn,
    pop_count: usize,
    hot: bool,
};

fn jsonAiType(name: []const u8) AiType {
    if (std.mem.eql(u8, name, "jumper")) return .jumper;
    if (std.mem.eql(u8, name, "charger")) return .charger;
    return .walker;
}

fn jsonTileType(name: []const u8) TileType {
    if (std.mem.eql(u8, name, "solid")) return .solid;
    if (std.mem.eql(u8, name, "chip")) return .chip;
    if (std.mem.eql(u8, name, "trace")) return .trace;
    if (std.mem.eql(u8, name, "capacitor")) return .capacitor;
    return .solid;
}

/// Load any level from a JSON data file at runtime.
/// Populates the tilemap and returns spawn / config metadata.
pub fn loadLevelFromJson(tilemap: *Tilemap, path: []const u8) !LevelData {
    // Read JSON file from disk (relative to CWD / project root)
    const file = try std.fs.cwd().openFile(path, .{});
    defer file.close();

    // IMPORTANT: do not use std.heap.page_allocator here. On wasm/emscripten it
    // is WasmPageAllocator, which obtains memory only via @wasmMemoryGrow
    // (memory.grow). The web build pins the heap with ALLOW_MEMORY_GROWTH=0 (see
    // build.zig — required to stop audio/ASYNCIFY "detached ArrayBuffer" crashes),
    // so every page_allocator request fails with OutOfMemory and every level
    // silently falls back to createLevel1. A FixedBufferAllocator draws from
    // existing memory instead — no growth, no libc dependency — and works the
    // same on native and web. The level JSON files are a few KB; 256 KB covers
    // the raw bytes (capped at 128 KB below) plus the std.json parse tree.
    var fba_buf: [256 * 1024]u8 = undefined;
    var fba = std.heap.FixedBufferAllocator.init(&fba_buf);
    const alloc = fba.allocator();

    const json_bytes = try file.readToEndAlloc(alloc, 128 * 1024);
    return parseLevelJson(tilemap, alloc, json_bytes);
}

/// The file-free half of loadLevelFromJson. `alloc` only backs the parse tree;
/// nothing in the returned LevelData points into it.
fn parseLevelJson(tilemap: *Tilemap, alloc: std.mem.Allocator, json_bytes: []const u8) !LevelData {
    var parsed = try std.json.parseFromSlice(
        JsonLevelSchema,
        alloc,
        json_bytes,
        .{ .ignore_unknown_fields = true },
    );
    defer parsed.deinit();

    const level = parsed.value;

    // Initialise tilemap with level dimensions
    tilemap.* = Tilemap.init(level.width, level.height);

    // Ground segments
    for (level.ground.segments) |seg| {
        fillHorizontal(tilemap, seg.x1, seg.x2, level.ground.y, .solid);
    }

    for (level.blocks) |b| {
        var y = b.y1;
        while (y < b.y2) : (y += 1) fillHorizontal(tilemap, b.x1, b.x2, y, .casing);
    }

    // Platforms
    for (level.platforms) |p| {
        fillHorizontal(tilemap, p.x1, p.x2, p.y, jsonTileType(p.tile_type));
    }

    // Decorations
    for (level.decorations) |d| {
        fillHorizontal(tilemap, d.x1, d.x2, d.y, jsonTileType(d.tile_type));
    }

    // Build result
    var result = LevelData{
        .player_spawn_x = level.spawn.x,
        .player_spawn_y = level.spawn.y,
        .terminal_x = level.terminal.x,
        .terminal_y = level.terminal.y,
        .bug_spawns = undefined,
        .bug_count = 0,
        .spark_spawns = undefined,
        .spark_count = 0,
        .moving_platforms = undefined,
        .moving_platform_count = 0,
        .server_door_x = 0,
        .server_door_y = 0,
        .has_server_door = false,
        .disk = null,
        .hack_pads = undefined,
        .hack_pad_count = 0,
        .coffees = undefined,
        .coffee_count = 0,
        .pops = undefined,
        .pop_count = 0,
        .hot = level.hot,
    };

    // Optional Server Room door
    if (level.server_door) |door| {
        result.server_door_x = door.x;
        result.server_door_y = door.y;
        result.has_server_door = true;
    }

    // Optional upgrade disk. An unknown upgrade name means no disk, and so does a
    // missing Server Room, because there would be nowhere to install it.
    if (level.disk) |disk| {
        if (result.has_server_door) {
            if (upgrades.fromName(disk.upgrade)) |upgrade| {
                result.disk = .{ .tile_x = disk.x, .tile_y = disk.y, .upgrade = upgrade };
            }
        }
    }

    for (level.coffee) |cup| {
        if (result.coffee_count >= MAX_COFFEES) break;
        result.coffees[result.coffee_count] = .{ .tile_x = cup.x, .tile_y = cup.y };
        result.coffee_count += 1;
    }

    for (level.pops) |pop| {
        if (result.pop_count >= MAX_POPS) break;
        result.pops[result.pop_count] = .{ .tile_x = pop.x, .tile_y = pop.y, .phase = pop.phase };
        result.pop_count += 1;
    }

    // Collect bug spawns
    for (level.bugs) |bug| {
        if (result.bug_count >= MAX_SPAWN_ENTRIES) break;
        result.bug_spawns[result.bug_count] = .{
            .tile_x = bug.x,
            .tile_y = bug.y,
            .facing_right = std.mem.eql(u8, bug.facing, "right"),
            .speed = bug.speed,
            .ai = jsonAiType(bug.ai),
            .kind = std.meta.stringToEnum(BugKind, bug.kind) orelse .bug,
        };
        result.bug_count += 1;
    }

    // Collect spark spawns from platforms flagged with sparks: true.
    // Spread spawn points across wide platforms (one every ~3 tiles).
    for (level.platforms) |p| {
        if (!p.sparks) continue;
        const plat_width = p.x2 - p.x1;
        const spark_spacing: i32 = 3; // tiles between spawn points
        const num_points = @max(@as(i32, 1), @divTrunc(plat_width, spark_spacing));
        var si: i32 = 0;
        while (si < num_points) : (si += 1) {
            if (result.spark_count >= MAX_SPAWN_ENTRIES) break;
            const offset = @divTrunc(plat_width * (2 * si + 1), 2 * num_points);
            result.spark_spawns[result.spark_count] = .{
                .tile_x = p.x1 + offset,
                .tile_y = p.y + 1, // spawn at or just below platform
            };
            result.spark_count += 1;
        }
    }

    // Collect the platforms marked for the hack upgrade (capped at MAX_HACK_PADS).
    for (level.platforms) |p| {
        if (!p.hackable) continue;
        if (result.hack_pad_count >= MAX_HACK_PADS) break;
        result.hack_pads[result.hack_pad_count] = .{ .x1 = p.x1, .x2 = p.x2, .y = p.y };
        result.hack_pad_count += 1;
    }

    // Collect moving platforms (capped at MAX_MOVING_PLATFORMS).
    for (level.moving_platforms) |mp| {
        if (result.moving_platform_count >= MAX_MOVING_PLATFORMS) break;
        result.moving_platforms[result.moving_platform_count] = .{
            .tile_x = mp.x,
            .tile_y = mp.y,
            .width_tiles = mp.width,
            .tile_type = jsonTileType(mp.tile_type),
            .vertical = std.mem.eql(u8, mp.axis, "vertical"),
            .distance_tiles = mp.distance,
            .speed_tiles = mp.speed,
            .phase = mp.phase,
        };
        result.moving_platform_count += 1;
    }

    return result;
}

// ---------------------------------------------------------------------------
// Legacy / fallback level builder (hardcoded)
// ---------------------------------------------------------------------------

// Level data builder functions
pub fn createLevel1(tilemap: *Tilemap) void {
    // Hardware-themed platforming level

    // Ground floor (bottom of screen)
    const ground_y: i32 = 35; // Near bottom
    fillHorizontal(tilemap, 0, 50, ground_y, .solid);

    // Create gaps in ground
    clearHorizontal(tilemap, 15, 18, ground_y); // Gap 1
    clearHorizontal(tilemap, 28, 32, ground_y); // Gap 2
    clearHorizontal(tilemap, 42, 45, ground_y); // Gap 3

    // Platform 1 - Low left (chip style)
    fillHorizontal(tilemap, 5, 12, 30, .chip);

    // Platform 2 - Middle floating (the one you're stuck on)
    fillHorizontal(tilemap, 18, 26, 28, .solid);

    // NEW: Bridge from Platform 2 to left side
    fillHorizontal(tilemap, 14, 18, 26, .solid); // Connects to Platform 1 area

    // NEW: Step up from Platform 2 to Platform 3
    fillHorizontal(tilemap, 26, 30, 26, .solid); // Right of Platform 2

    // Platform 3 - High right
    fillHorizontal(tilemap, 30, 38, 24, .solid);

    // Platform 4 - Very high left
    fillHorizontal(tilemap, 8, 15, 20, .capacitor);

    // NEW: Connect Platform 4 to lower platforms
    fillHorizontal(tilemap, 6, 9, 23, .solid); // Step down from Platform 4

    // Platform 5 - Top right corner
    fillHorizontal(tilemap, 40, 48, 18, .chip);

    // NEW: Connect Platform 5 to Platform 3
    fillHorizontal(tilemap, 38, 41, 21, .solid); // Bridge between 3 and 5

    // Small stepping stones (keep existing)
    tilemap.setTile(14, 26, .solid);
    tilemap.setTile(15, 26, .solid);
    tilemap.setTile(27, 22, .solid);
    tilemap.setTile(28, 22, .solid);

    // Decorative traces in background (non-solid)
    fillHorizontal(tilemap, 0, 50, 15, .trace);
    fillHorizontal(tilemap, 0, 50, 10, .trace);
}

fn fillHorizontal(tilemap: *Tilemap, x1: i32, x2: i32, y: i32, tile_type: TileType) void {
    var x = x1;
    while (x < x2) : (x += 1) {
        tilemap.setTile(x, y, tile_type);
    }
}

fn clearHorizontal(tilemap: *Tilemap, x1: i32, x2: i32, y: i32) void {
    var x = x1;
    while (x < x2) : (x += 1) {
        tilemap.setTile(x, y, .empty);
    }
}

/// Parse a minimal level with `extra` spliced in as additional fields.
fn testLevelDisk(comptime extra: []const u8) !?DiskSpawn {
    const json =
        \\{ "name": "t", "description": "t", "width": 50, "height": 37,
        \\  "spawn": { "x": 3, "y": 35 }, "terminal": { "x": 6, "y": 28 },
        \\  "ground": { "y": 35, "segments": [{ "x1": 0, "x2": 50 }] },
        \\  "platforms": [], "decorations": [], "bugs": []
    ++ extra ++ "}";
    var tilemap = Tilemap.initDefault();
    const data = try parseLevelJson(&tilemap, std.testing.allocator, json);
    // Whatever happens to the disk, the rest of the level must have loaded.
    try std.testing.expect(tilemap.isSolid(10, 35));
    return data.disk;
}

test "level disk parses, and anything unusable means no disk" {
    const door = ", \"server_door\": { \"x\": 5, \"y\": 33 }";
    const disk = ", \"disk\": { \"x\": 11, \"y\": 19, \"upgrade\": \"hack\" }";
    const no_disk: ?DiskSpawn = null;

    try std.testing.expectEqual(
        @as(?DiskSpawn, .{ .tile_x = 11, .tile_y = 19, .upgrade = .hack }),
        try testLevelDisk(door ++ disk),
    );
    try std.testing.expectEqual(no_disk, try testLevelDisk(door));
    try std.testing.expectEqual(no_disk, try testLevelDisk(disk)); // no server_door
    try std.testing.expectEqual(
        no_disk,
        try testLevelDisk(door ++ ", \"disk\": { \"x\": 11, \"y\": 19, \"upgrade\": \"coffee\" }"),
    );
}

test "every shipped level has its disk resting on a platform" {
    const expected = [_]struct { path: []const u8, upgrade: upgrades.Upgrade }{
        .{ .path = "assets/data/level1.json", .upgrade = .high_jump },
        .{ .path = "assets/data/level2.json", .upgrade = .extra_hp },
        .{ .path = "assets/data/level3.json", .upgrade = .hack },
        .{ .path = "assets/data/level4.json", .upgrade = .double_jump },
        .{ .path = "assets/data/level5.json", .upgrade = .force_stomp },
        .{ .path = "assets/data/level6.json", .upgrade = .cooldown },
    };
    for (expected) |level| {
        var tilemap = Tilemap.initDefault();
        const data = try loadLevelFromJson(&tilemap, level.path);
        const disk = data.disk orelse return error.MissingDisk;
        try std.testing.expectEqual(level.upgrade, disk.upgrade);
        try std.testing.expect(!tilemap.isSolid(disk.tile_x, disk.tile_y));
        try std.testing.expect(tilemap.isSolid(disk.tile_x, disk.tile_y + 1));
    }
}

test "Levels 3 to 6 have hackable platforms, each with a bug on it" {
    const expected = [_]struct { path: []const u8, pads: usize }{
        .{ .path = "assets/data/level1.json", .pads = 0 },
        .{ .path = "assets/data/level2.json", .pads = 0 },
        .{ .path = "assets/data/level3.json", .pads = 5 },
        .{ .path = "assets/data/level4.json", .pads = 5 },
        .{ .path = "assets/data/level5.json", .pads = 7 },
        .{ .path = "assets/data/level6.json", .pads = 4 },
    };
    for (expected) |level| {
        var tilemap = Tilemap.initDefault();
        const data = try loadLevelFromJson(&tilemap, level.path);
        try std.testing.expectEqual(level.pads, data.hack_pad_count);
        for (data.hack_pads[0..data.hack_pad_count]) |pad| {
            var bugs: usize = 0;
            for (data.bug_spawns[0..data.bug_count]) |bug| {
                if (bug.tile_y == pad.y - 1 and bug.tile_x >= pad.x1 and bug.tile_x < pad.x2) bugs += 1;
            }
            try std.testing.expect(bugs > 0);
        }
    }
}
