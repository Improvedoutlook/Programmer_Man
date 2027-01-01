//! Upgrades module - the permanent abilities Programmer_Man installs from the
//! floppy disk hidden in each level (see docs/PRD_DiskUpgrades.md).
//!
//! Pure data: this file knows which upgrades exist and which are owned. What an
//! upgrade actually does lives with the system it changes.

const std = @import("std");

pub const Upgrade = enum {
    high_jump,
    extra_hp,
    hack,
    double_jump,
    force_stomp,
    cooldown,

    /// Name shown on the disk and in the Server Room. ASCII only: the default
    /// raylib font has no other glyphs.
    pub fn fileName(self: Upgrade) [:0]const u8 {
        return switch (self) {
            .high_jump => "HIGH_JUMP.EXE",
            .extra_hp => "EXTRA_HP.DLL",
            .hack => "HACK.SH",
            .double_jump => "DOUBLE_JUMP.BIN",
            .force_stomp => "FORCE_STOMP.SH",
            .cooldown => "COOLDOWN.EXE",
        };
    }

    pub fn description(self: Upgrade) [:0]const u8 {
        return switch (self) {
            .high_jump => "Every jump goes higher",
            .extra_hp => "One extra hit point",
            .hack => "Launch bugs off marked platforms",
            .double_jump => "Jump again in mid-air",
            .force_stomp => "Slam down and shake the bugs nearby",
            .cooldown => "Heat no longer drains your battery",
        };
    }
};

/// The upgrades owned during the current run.
pub const UpgradeSet = struct {
    owned: std.EnumSet(Upgrade) = std.EnumSet(Upgrade).initEmpty(),

    pub fn has(self: UpgradeSet, upgrade: Upgrade) bool {
        return self.owned.contains(upgrade);
    }

    pub fn add(self: *UpgradeSet, upgrade: Upgrade) void {
        self.owned.insert(upgrade);
    }
};

/// Parse an upgrade name from level JSON. Unknown names return null, so a typo
/// means "no disk in this level" rather than a crash.
pub fn fromName(name: []const u8) ?Upgrade {
    return std.meta.stringToEnum(Upgrade, name);
}

test "upgrade names round-trip and junk is rejected" {
    for (std.enums.values(Upgrade)) |upgrade| {
        try std.testing.expectEqual(@as(?Upgrade, upgrade), fromName(@tagName(upgrade)));
    }
    try std.testing.expectEqual(@as(?Upgrade, null), fromName("coffee"));
    try std.testing.expectEqual(@as(?Upgrade, null), fromName(""));
}

test "upgrade text is present and ASCII" {
    for (std.enums.values(Upgrade)) |upgrade| {
        for ([_][]const u8{ upgrade.fileName(), upgrade.description() }) |text| {
            try std.testing.expect(text.len > 0);
            for (text) |c| try std.testing.expect(std.ascii.isPrint(c));
        }
    }
}

test "upgrade set starts empty and add is idempotent" {
    var set = UpgradeSet{};
    for (std.enums.values(Upgrade)) |upgrade| try std.testing.expect(!set.has(upgrade));

    set.add(.hack);
    set.add(.hack);
    try std.testing.expect(set.has(.hack));
    try std.testing.expect(!set.has(.high_jump));
    try std.testing.expectEqual(@as(usize, 1), set.owned.count());
}
