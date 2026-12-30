//! Procedural NES-style chiptune music generator
//! Creates music similar to Mega Man style themes
//! Also provides simple SFX API for game sounds

const std = @import("std");
const rl = @import("raylib");
const config = @import("config.zig");

// ============================================================================
// SFX System - Simple sound effects API
// ============================================================================

pub const SfxType = enum {
    Jump,
    Pounce,
    Stomp,
};

const SFX_COUNT = 3; // Number of SfxType variants

var sfx_sounds: [SFX_COUNT]rl.Sound = undefined;
var sfx_loaded: bool = false;

// The "power stomp" POW is synthesized procedurally (see generatePowWave) rather
// than loaded from disk, so it needs no authored asset and behaves identically on
// native and web builds. It is a heavier, lower-pitched cousin of the normal stomp.
var pow_sound: rl.Sound = undefined;
var pow_loaded: bool = false;

// Upgrade disk jingles, also synthesized (see generateJingleWave).
var disk_pickup_sound: rl.Sound = undefined;
var disk_pickup_loaded: bool = false;
var upgrade_installed_sound: rl.Sound = undefined;
var upgrade_installed_loaded: bool = false;

var coffee_sound: rl.Sound = undefined;
var coffee_loaded: bool = false;

// The heat draining a hit point, and a hot spot bursting (see generatePopWave).
var overheat_sound: rl.Sound = undefined;
var overheat_loaded: bool = false;
// Bursts often overlap, so they take turns with a few different sounds.
const POP_VARIANTS = 3;
var pop_sounds: [POP_VARIANTS]rl.Sound = undefined;
var next_pop: usize = 0;
var pop_loaded: bool = false;

// Bugs being launched off a hacked platform (see generateHackLaunchWave).
var hack_launch_sound: rl.Sound = undefined;
var hack_launch_loaded: bool = false;

// PM's shoes on a hard turn (see generateSkidWave).
var skid_sound: rl.Sound = undefined;
var skid_loaded: bool = false;

const sfx_paths = [SFX_COUNT][:0]const u8{
    "assets/audio/jump.wav",
    "assets/audio/pounce.wav",
    "assets/audio/stomp.wav",
};

/// Load all SFX from disk. Call once at game startup after audio device init.
pub fn loadSfx() void {
    if (sfx_loaded) return;

    for (0..SFX_COUNT) |i| {
        sfx_sounds[i] = rl.loadSound(sfx_paths[i]) catch {
            // Failed to load, continue with next sound
            continue;
        };
    }

    // Synthesize the power-stomp POW and keep it resident alongside the file SFX.
    const pow_wave = generatePowWave();
    pow_sound = rl.loadSoundFromWave(pow_wave);
    rl.unloadWave(pow_wave);
    pow_loaded = true;

    const disk_wave = generateJingleWave(disk_pickup_jingle);
    disk_pickup_sound = rl.loadSoundFromWave(disk_wave);
    rl.unloadWave(disk_wave);
    disk_pickup_loaded = true;

    const installed_wave = generateJingleWave(upgrade_installed_jingle);
    upgrade_installed_sound = rl.loadSoundFromWave(installed_wave);
    rl.unloadWave(installed_wave);
    upgrade_installed_loaded = true;

    const coffee_wave = generateJingleWave(coffee_jingle);
    coffee_sound = rl.loadSoundFromWave(coffee_wave);
    rl.unloadWave(coffee_wave);
    coffee_loaded = true;

    const overheat_wave = generateJingleWave(overheat_jingle);
    overheat_sound = rl.loadSoundFromWave(overheat_wave);
    rl.unloadWave(overheat_wave);
    overheat_loaded = true;

    for (&pop_sounds, 0..) |*sound, variant| {
        const pop_wave = generatePopWave(@intCast(variant));
        sound.* = rl.loadSoundFromWave(pop_wave);
        rl.unloadWave(pop_wave);
    }
    pop_loaded = true;

    const hack_wave = generateHackLaunchWave();
    hack_launch_sound = rl.loadSoundFromWave(hack_wave);
    rl.unloadWave(hack_wave);
    hack_launch_loaded = true;

    const skid_wave = generateSkidWave();
    skid_sound = rl.loadSoundFromWave(skid_wave);
    rl.unloadWave(skid_wave);
    skid_loaded = true;

    sfx_loaded = true;
}

/// Play the procedural "POW!" for a power stomp — a beefier, lower impact than the
/// regular stomp. `volume` is 0.0 to 1.0.
pub fn playPowStomp(volume: f32) void {
    if (!pow_loaded) return;
    if (pow_sound.frameCount == 0) return;
    rl.setSoundVolume(pow_sound, volume);
    rl.playSound(pow_sound);
}

/// Build a loud, bomb-like "POW" impact wave for a power stomp. Designed to be
/// perceptibly louder than the regular stomp: the energy sits in the audible
/// mid-low band (not near-inaudible sub-bass), a sharp noise "crack" opens the
/// hit, and the whole thing is driven through a tanh saturator so its RMS — what
/// the ear reads as loudness — sits close to full scale rather than just peaking
/// there briefly. Mono 22050 Hz 16-bit — the same format family as the chiptune.
fn generatePowWave() rl.Wave {
    const sample_rate: u32 = 22050;
    const duration: f32 = 0.45; // seconds — a longer, booming tail
    const frame_count: u32 = @intFromFloat(@as(f32, @floatFromInt(sample_rate)) * duration);

    var wave = rl.Wave{
        .frameCount = frame_count,
        .sampleRate = sample_rate,
        .sampleSize = 16,
        .channels = 1,
        .data = undefined,
    };

    const data_size = frame_count * @sizeOf(i16);
    wave.data = @ptrCast(rl.memAlloc(@intCast(data_size)));
    const samples: [*]i16 = @ptrCast(@alignCast(wave.data));

    // Simple deterministic LCG so the noise burst is reproducible and needs no state.
    var rng: u32 = 0x1234_5678;

    // Accumulated oscillator phase so the pitch sweep stays continuous (computing
    // sin(freq*t) directly would glitch as freq changes). Radians.
    var phase: f32 = 0;

    const two_pi: f32 = 2.0 * std.math.pi;
    const sr_f: f32 = @floatFromInt(sample_rate);

    var i: u32 = 0;
    while (i < frame_count) : (i += 1) {
        const t: f32 = @as(f32, @floatFromInt(i)) / sr_f;
        const progress: f32 = t / duration; // 0 -> 1

        // Pitch dives from a punchy ~300 Hz down to a chesty ~55 Hz — kept out of
        // the near-inaudible sub-bass so it reads loud on laptop/phone speakers.
        const freq: f32 = 55.0 + 245.0 * @exp(-progress * 6.0);
        phase += two_pi * freq / sr_f;
        const tone: f32 = @sin(phase);
        // A little square-ish grit an octave up thickens the body.
        const grit: f32 = @sin(phase * 2.0) * 0.3;

        // White-noise "crack" transient, concentrated at the very start.
        rng = rng *% 1_664_525 +% 1_013_904_223;
        const noise: f32 = (@as(f32, @floatFromInt(rng >> 8 & 0xFFFF)) / 32768.0) - 1.0;
        const noise_env: f32 = @exp(-progress * 22.0); // decays fast

        // Very sharp attack, slow booming decay so the hit sustains and hits hard.
        const attack: f32 = @min(t / 0.002, 1.0);
        const body_env: f32 = @exp(-progress * 3.2);

        const raw: f32 = (tone + grit + noise * noise_env * 0.9) * body_env * attack;

        // Drive hard through a soft saturator: pushes RMS (perceived loudness) up
        // toward the peak instead of leaving a spiky, quiet-feeling waveform.
        const saturated: f32 = std.math.tanh(raw * 3.0);

        samples[i] = @intFromFloat(saturated * 32000.0);
    }

    return wave;
}

/// Play the rising jingle for grabbing an upgrade disk. `volume` is 0.0 to 1.0.
pub fn playDiskPickup(volume: f32) void {
    if (!disk_pickup_loaded) return;
    if (disk_pickup_sound.frameCount == 0) return;
    rl.setSoundVolume(disk_pickup_sound, volume);
    rl.playSound(disk_pickup_sound);
}

/// Play the fanfare for a finished upgrade install. `volume` is 0.0 to 1.0.
pub fn playUpgradeInstalled(volume: f32) void {
    if (!upgrade_installed_loaded) return;
    if (upgrade_installed_sound.frameCount == 0) return;
    rl.setSoundVolume(upgrade_installed_sound, volume);
    rl.playSound(upgrade_installed_sound);
}

/// Play the perk-up of drinking a cup of coffee. `volume` is 0.0 to 1.0.
pub fn playCoffee(volume: f32) void {
    if (!coffee_loaded) return;
    if (coffee_sound.frameCount == 0) return;
    rl.setSoundVolume(coffee_sound, volume);
    rl.playSound(coffee_sound);
}

/// Play the falling alarm of the heat draining a hit point. `volume` is 0.0 to 1.0.
pub fn playOverheat(volume: f32) void {
    if (!overheat_loaded) return;
    if (overheat_sound.frameCount == 0) return;
    rl.setSoundVolume(overheat_sound, volume);
    rl.playSound(overheat_sound);
}

/// Play a hot spot bursting. `volume` is 0.0 to 1.0.
pub fn playPop(volume: f32) void {
    if (!pop_loaded) return;
    const sound = pop_sounds[next_pop];
    next_pop = (next_pop + 1) % POP_VARIANTS;
    if (sound.frameCount == 0) return;
    rl.setSoundVolume(sound, volume);
    rl.playSound(sound);
}

/// Synthesize a burst of flame: a whoosh of air over a low roar, with embers
/// crackling as it dies down. It is all filtered noise, because any steady pitch
/// sounds electronic. Each `variant` crackles differently. Same format as
/// generatePowWave.
fn generatePopWave(variant: u32) rl.Wave {
    const sample_rate: u32 = 22050;
    const sr_f: f32 = @floatFromInt(sample_rate);
    const duration: f32 = 0.7;
    const frame_count: u32 = @intFromFloat(sr_f * duration);

    var wave = rl.Wave{
        .frameCount = frame_count,
        .sampleRate = sample_rate,
        .sampleSize = 16,
        .channels = 1,
        .data = undefined,
    };

    const data_size = frame_count * @sizeOf(i16);
    wave.data = @ptrCast(rl.memAlloc(@intCast(data_size)));
    const samples: [*]i16 = @ptrCast(@alignCast(wave.data));

    var prng = std.Random.DefaultPrng.init(0xF12E + variant);
    const random = prng.random();

    // Each is noise through two low-pass filters in a row.
    var air = [2]f32{ 0, 0 };
    var roar = [2]f32{ 0, 0 };
    var ember: f32 = 0; // loudness of the crackle now sounding
    var flicker: f32 = 1;
    var flicker_target: f32 = 1;

    var i: u32 = 0;
    while (i < frame_count) : (i += 1) {
        const t: f32 = @as(f32, @floatFromInt(i)) / sr_f;
        const progress: f32 = t / duration;
        const noise = random.float(f32) * 2.0 - 1.0;

        // The whoosh is brightest as the flame leaps up, then dulls.
        const flare = @min(t / 0.05, 1.0) * @exp(-t * 7.0);
        const air_blend = 0.12 + 0.42 * flare;
        air[0] += (noise - air[0]) * air_blend;
        air[1] += (air[0] - air[1]) * air_blend;
        roar[0] += (noise - roar[0]) * 0.09;
        roar[1] += (roar[0] - roar[1]) * 0.09;

        // Flames gutter unevenly, so drift to a new loudness every 35 ms or so.
        if (random.float(f32) < 1.0 / (0.035 * sr_f)) flicker_target = 0.45 + 0.75 * random.float(f32);
        flicker += (flicker_target - flicker) * 0.006;

        // Embers snap at random, about 45 a second. Most are faint, a few are sharp.
        if (random.float(f32) < 45.0 / sr_f) {
            const strength = random.float(f32);
            ember = @max(ember, 0.25 + 1.15 * strength * strength * strength);
        }
        const crackle = (noise - air[0]) * ember;
        ember *= 0.975; // gone in a few milliseconds

        const attack = @min(t / 0.012, 1.0);
        const fade = (1.0 - progress) * (1.0 - progress); // reaches zero at the end
        const flame = (air[1] * 2.4 + roar[1] * 1.6) * flicker * attack * fade;
        samples[i] = @intFromFloat(std.math.tanh(flame + crackle * (1.0 - progress)) * 24000.0);
    }

    return wave;
}

/// A run of evenly spaced notes. The last one rings until `duration`.
const Jingle = struct {
    notes: []const f32, // Hz
    note_time: f32, // seconds before the next note starts
    duration: f32, // seconds in total
    decay: f32, // how fast each note dies away; higher is shorter
};

/// A quick rising C major arpeggio: C5 E5 G5 C6.
const disk_pickup_jingle = Jingle{
    .notes = &.{ 523.25, 659.25, 783.99, 1046.50 },
    .note_time = 0.06,
    .duration = 0.42,
    .decay = 9.0,
};

/// Two quick sips and a lift: A4 A4 E5 A5.
const coffee_jingle = Jingle{
    .notes = &.{ 440.00, 440.00, 659.25, 880.00 },
    .note_time = 0.08,
    .duration = 0.5,
    .decay = 10.0,
};

/// Two alarm beeps and a power-down: A5 A5 D5 G4.
const overheat_jingle = Jingle{
    .notes = &.{ 880.00, 880.00, 587.33, 392.00 },
    .note_time = 0.09,
    .duration = 0.55,
    .decay = 9.0,
};

/// A longer, more triumphant climb that dips before the top: G4 C5 E5 G5 E5 C6.
const upgrade_installed_jingle = Jingle{
    .notes = &.{ 392.00, 523.25, 659.25, 783.99, 659.25, 1046.50 },
    .note_time = 0.12,
    .duration = 1.4,
    .decay = 4.0,
};

/// Synthesize a jingle in a square-wave chiptune voice. Same format as
/// generatePowWave.
fn generateJingleWave(jingle: Jingle) rl.Wave {
    const sample_rate: u32 = 22050;
    const sr_f: f32 = @floatFromInt(sample_rate);
    const frame_count: u32 = @intFromFloat(sr_f * jingle.duration);

    var wave = rl.Wave{
        .frameCount = frame_count,
        .sampleRate = sample_rate,
        .sampleSize = 16,
        .channels = 1,
        .data = undefined,
    };

    const data_size = frame_count * @sizeOf(i16);
    wave.data = @ptrCast(rl.memAlloc(@intCast(data_size)));
    const samples: [*]i16 = @ptrCast(@alignCast(wave.data));

    var phase: f32 = 0; // in cycles, kept in 0..1

    var i: u32 = 0;
    while (i < frame_count) : (i += 1) {
        const t: f32 = @as(f32, @floatFromInt(i)) / sr_f;
        const note: usize = @min(@as(usize, @intFromFloat(t / jingle.note_time)), jingle.notes.len - 1);
        const note_t: f32 = t - @as(f32, @floatFromInt(note)) * jingle.note_time;

        phase = @mod(phase + jingle.notes[note] / sr_f, 1.0);
        const square: f32 = if (phase < 0.5) 1.0 else -1.0;

        // Short attack avoids a click; the fade-out reaches zero at the very end.
        const attack: f32 = @min(note_t / 0.003, 1.0);
        const decay: f32 = @exp(-note_t * jingle.decay);
        const fade: f32 = @min((jingle.duration - t) / 0.05, 1.0);

        samples[i] = @intFromFloat(square * attack * decay * fade * 12000.0);
    }

    return wave;
}

/// Play the zap and boom of bugs launched by a hack. `volume` is 0.0 to 1.0.
pub fn playHackLaunch(volume: f32) void {
    if (!hack_launch_loaded) return;
    if (hack_launch_sound.frameCount == 0) return;
    rl.setSoundVolume(hack_launch_sound, volume);
    rl.playSound(hack_launch_sound);
}

/// Synthesize a rising square-wave zap that bursts into a low boom. Same format as
/// generatePowWave.
fn generateHackLaunchWave() rl.Wave {
    const sample_rate: u32 = 22050;
    const sr_f: f32 = @floatFromInt(sample_rate);
    const zap_time: f32 = 0.16;
    const boom_time: f32 = 0.5;
    const frame_count: u32 = @intFromFloat(sr_f * (zap_time + boom_time));

    var wave = rl.Wave{
        .frameCount = frame_count,
        .sampleRate = sample_rate,
        .sampleSize = 16,
        .channels = 1,
        .data = undefined,
    };

    const data_size = frame_count * @sizeOf(i16);
    wave.data = @ptrCast(rl.memAlloc(@intCast(data_size)));
    const samples: [*]i16 = @ptrCast(@alignCast(wave.data));

    var rng: u32 = 0x0BAD_C0DE;
    var phase: f32 = 0; // in cycles, kept in 0..1

    var i: u32 = 0;
    while (i < frame_count) : (i += 1) {
        const t: f32 = @as(f32, @floatFromInt(i)) / sr_f;
        rng = rng *% 1_664_525 +% 1_013_904_223;
        const noise: f32 = (@as(f32, @floatFromInt(rng >> 8 & 0xFFFF)) / 32768.0) - 1.0;

        const sample: f32 = if (t < zap_time) blk: {
            // 180 Hz up to 1.6 kHz, speeding up and getting louder as it climbs.
            const progress = t / zap_time;
            phase = @mod(phase + (180.0 + 1420.0 * progress * progress) / sr_f, 1.0);
            const square: f32 = if (phase < 0.5) 1.0 else -1.0;
            break :blk (square * 0.8 + noise * 0.2) * (0.2 + 0.3 * progress) * @min(t / 0.003, 1.0);
        } else blk: {
            const progress = (t - zap_time) / boom_time;
            phase = @mod(phase + (50.0 + 170.0 * @exp(-progress * 7.0)) / sr_f, 1.0);
            const tone = @sin(phase * 2.0 * std.math.pi);
            const raw = (tone + noise * 0.8 * @exp(-progress * 14.0)) * @exp(-progress * 4.0);
            const fade = @min((1.0 - progress) / 0.1, 1.0); // reach zero at the very end
            break :blk std.math.tanh(raw * 2.5) * fade;
        };

        samples[i] = @intFromFloat(sample * 30000.0);
    }

    return wave;
}

/// Play the scuff of a hard turn. `volume` is 0.0 to 1.0.
pub fn playSkid(volume: f32) void {
    if (!skid_loaded) return;
    if (skid_sound.frameCount == 0) return;
    rl.setSoundVolume(skid_sound, volume);
    rl.playSound(skid_sound);
}

/// Synthesize a short scuff of noise with a falling shoe squeak in it. Same format as
/// generatePowWave.
fn generateSkidWave() rl.Wave {
    const sample_rate: u32 = 22050;
    const sr_f: f32 = @floatFromInt(sample_rate);
    const duration: f32 = 0.2;
    const frame_count: u32 = @intFromFloat(sr_f * duration);

    var wave = rl.Wave{
        .frameCount = frame_count,
        .sampleRate = sample_rate,
        .sampleSize = 16,
        .channels = 1,
        .data = undefined,
    };

    const data_size = frame_count * @sizeOf(i16);
    wave.data = @ptrCast(rl.memAlloc(@intCast(data_size)));
    const samples: [*]i16 = @ptrCast(@alignCast(wave.data));

    var rng: u32 = 0x5C1D_D057;
    var smooth: f32 = 0; // low-passed noise, so it scuffs rather than hisses
    var phase: f32 = 0; // in cycles, kept in 0..1

    var i: u32 = 0;
    while (i < frame_count) : (i += 1) {
        const t: f32 = @as(f32, @floatFromInt(i)) / sr_f;
        const progress: f32 = t / duration;

        rng = rng *% 1_664_525 +% 1_013_904_223;
        const noise: f32 = (@as(f32, @floatFromInt(rng >> 8 & 0xFFFF)) / 32768.0) - 1.0;
        smooth += (noise - smooth) * 0.45;

        // The squeak wavers as it falls, like rubber catching on the floor.
        const freq: f32 = 1150.0 - 450.0 * progress + 60.0 * @sin(t * 2.0 * std.math.pi * 45.0);
        phase = @mod(phase + freq / sr_f, 1.0);
        const squeak: f32 = @sin(phase * 2.0 * std.math.pi);

        const attack: f32 = @min(t / 0.008, 1.0);
        const fade: f32 = (1.0 - progress) * (1.0 - progress); // reaches zero at the end
        samples[i] = @intFromFloat(std.math.tanh(smooth * 1.3 + squeak * 0.35) * attack * fade * 24000.0);
    }

    return wave;
}

/// Play a sound effect with the given volume (0.0 to 1.0).
pub fn playSfx(sfx: SfxType, volume: f32) void {
    if (!sfx_loaded) return;

    const idx = @intFromEnum(sfx);
    const sound = sfx_sounds[idx];

    if (sound.frameCount == 0) return; // Sound not loaded

    rl.setSoundVolume(sound, volume);
    rl.playSound(sound);
}

/// Unload all SFX from memory. Call once at game shutdown.
pub fn unloadSfx() void {
    if (!sfx_loaded) return;

    for (0..SFX_COUNT) |i| {
        if (sfx_sounds[i].frameCount > 0) {
            rl.unloadSound(sfx_sounds[i]);
        }
    }

    if (pow_loaded and pow_sound.frameCount > 0) {
        rl.unloadSound(pow_sound);
    }
    pow_loaded = false;

    if (disk_pickup_loaded and disk_pickup_sound.frameCount > 0) {
        rl.unloadSound(disk_pickup_sound);
    }
    disk_pickup_loaded = false;

    if (upgrade_installed_loaded and upgrade_installed_sound.frameCount > 0) {
        rl.unloadSound(upgrade_installed_sound);
    }
    upgrade_installed_loaded = false;

    if (coffee_loaded and coffee_sound.frameCount > 0) {
        rl.unloadSound(coffee_sound);
    }
    coffee_loaded = false;

    if (overheat_loaded and overheat_sound.frameCount > 0) {
        rl.unloadSound(overheat_sound);
    }
    overheat_loaded = false;

    if (pop_loaded) {
        for (pop_sounds) |sound| {
            if (sound.frameCount > 0) rl.unloadSound(sound);
        }
    }
    pop_loaded = false;

    if (hack_launch_loaded and hack_launch_sound.frameCount > 0) {
        rl.unloadSound(hack_launch_sound);
    }
    hack_launch_loaded = false;

    if (skid_loaded and skid_sound.frameCount > 0) {
        rl.unloadSound(skid_sound);
    }
    skid_loaded = false;

    sfx_loaded = false;
}

// ============================================================================
// ChiptunePlayer - Music generation
// ============================================================================

pub const ChiptunePlayer = struct {
    // This struct manages a single procedural music track that loops indefinitely. Commenting out to revert back if desired.
    // wave: rl.Wave,
    // sound: rl.Sound,

    // Add Music field for file-based playback
    music: rl.Music,
    /// Evens out this track's loudness against the others (see trackGain).
    gain: f32 = 1.0,
    is_playing: bool,
    play_timer: f32,

    const Self = @This();

    pub fn init() !Self {
        // OPTION 1: Use MP3 file (current)
        const music = try rl.loadMusicStream("assets/music/lost_in_hyperspace.mp3");

        // OPTION 2: Use procedural chiptune (comment out above, uncomment below)
        // const wave = generateChiptuneWave();
        // const sound = rl.loadSoundFromWave(wave);

        return Self{
            // For MP3:
            .music = music,

            // For chiptune (comment out above, uncomment below):
            // .wave = wave,
            // .sound = sound,

            .is_playing = false,
            .play_timer = 0,
        };
    }

    pub fn deinit(self: *Self) void {
        self.stop();

        // For MP3:
        rl.unloadMusicStream(self.music);

        // For chiptune (uncomment when switching back):
        // rl.unloadSound(self.sound);
        // rl.unloadWave(self.wave);
    }

    pub fn play(self: *Self) void {
        // For MP3:
        rl.setMusicVolume(self.music, config.MUSIC_VOLUME * self.gain);
        rl.playMusicStream(self.music);

        // For chiptune (uncomment when switching back):
        // rl.setSoundVolume(self.sound, config.MUSIC_VOLUME);
        // rl.playSound(self.sound);

        self.is_playing = true;
    }

    pub fn update(self: *Self, _: f32) void {
        if (self.is_playing) {
            // For MP3 - IMPORTANT: Must call this every frame for streaming
            rl.updateMusicStream(self.music);

            // Loop the music when it finishes
            if (!rl.isMusicStreamPlaying(self.music)) {
                rl.playMusicStream(self.music);
            }

            // For chiptune (uncomment when switching back):
            // if (!rl.isSoundPlaying(self.sound)) {
            //     rl.playSound(self.sound);
            // }
        }
    }

    pub fn stop(self: *Self) void {
        if (self.is_playing) {
            // For MP3:
            rl.stopMusicStream(self.music);

            // For chiptune (uncomment when switching back):
            // rl.stopSound(self.sound);

            self.is_playing = false;
        }
    }

    /// "Just Move" was mastered two to three times louder than the other levels'
    /// tracks, and would drown out the sound effects.
    fn trackGain(path: []const u8) f32 {
        return if (std.mem.endsWith(u8, path, "/just_move.mp3")) 0.45 else 1.0;
    }

    /// Switch to a different music track at runtime.
    /// Stops and unloads the current stream, then loads and plays the new one.
    /// If loading fails, the player is left in a stopped state with the old
    /// stream already unloaded — callers should handle a subsequent play()
    /// gracefully (the update() loop already checks is_playing).
    pub fn switchTrack(self: *Self, path: [:0]const u8) void {
        // Stop current playback
        self.stop();

        // Unload the old stream
        rl.unloadMusicStream(self.music);

        // Load the new stream
        if (rl.loadMusicStream(path)) |new_music| {
            self.music = new_music;
            self.gain = trackGain(path);
            self.play();
        } else |_| {
            // Loading failed — mark as not playing.
            // music field is now invalid, but we won't touch it until
            // a successful switchTrack or deinit replaces it.
            self.is_playing = false;
        }
    }

    fn generateChiptuneWave() rl.Wave {
        const sample_rate: u32 = 22050;
        const duration: f32 = 8.0; // Longer loop for better melody
        const frame_count: u32 = @intFromFloat(sample_rate * duration);

        var wave = rl.Wave{
            .frameCount = frame_count,
            .sampleRate = sample_rate,
            .sampleSize = 16,
            .channels = 2,
            .data = undefined,
        };

        const data_size = frame_count * 2 * @sizeOf(i16);
        wave.data = @ptrCast(rl.memAlloc(@intCast(data_size)));
        const samples: [*]i16 = @ptrCast(@alignCast(wave.data));

        const bpm: f32 = 140.0;
        const sixteenth_note: f32 = (60.0 / bpm) / 4.0; // 16th note duration

        // Note frequencies
        const C4: f32 = 261.63;
        const E4: f32 = 329.63;
        const G4: f32 = 392.00;
        const A4: f32 = 440.00;
        const B4: f32 = 493.88;
        const C5: f32 = 523.25;
        const D5: f32 = 587.33;
        const E5: f32 = 659.25;
        const REST: f32 = 0.0;

        // Mega Man-inspired melody (in 16th notes)
        // This is similar to the intro of Mega Man 2's Dr. Wily Stage theme
        const melody = [_]f32{
            // Phrase 1: Energetic ascending run
            E5,   E5,   REST, E5,   REST, D5,   E5,   REST,
            REST, B4,   REST, REST, REST, REST, REST, REST,

            // Phrase 2: Answer phrase
            D5,   D5,   REST, D5,   REST, C5,   D5,   REST,
            REST, A4,   REST, REST, REST, REST, REST, REST,

            // Phrase 3: Build up
            E5,   E5,   REST, E5,   REST, G4,   REST, A4,
            B4,   C5,   D5,   E5,   REST, REST, REST,

            // Phrase 4: Big finish
            E5,
            D5,   C5,   B4,   A4,   G4,   A4,   B4,   C5,
            REST, REST, REST, C5,   REST, REST, REST,
        };

        // Bass line (whole notes, simple root-fifth pattern)
        const bass_notes = [_]f32{ C4, G4, C4, G4, C4, G4, A4, E4 };

        var i: u32 = 0;
        while (i < frame_count) : (i += 1) {
            const t: f32 = @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(sample_rate));

            // Which note are we on?
            const note_index: usize = @intFromFloat(@mod(t / sixteenth_note, @as(f32, @floatFromInt(melody.len))));
            const bass_index: usize = @intFromFloat(@mod(t / (sixteenth_note * 16.0), @as(f32, @floatFromInt(bass_notes.len))));

            const melody_freq = melody[note_index];
            const bass_freq = bass_notes[bass_index] * 0.5; // One octave down

            var mixed: f32 = 0.0;

            // Only play melody if not a rest
            if (melody_freq > 0.0) {
                const melody_phase = @mod(t * melody_freq, 1.0);
                const melody_square: f32 = if (melody_phase < 0.5) 1.0 else -1.0;
                mixed += melody_square * 0.35;

                // Add harmony (perfect fifth above)
                const harmony_phase = @mod(t * melody_freq * 1.5, 1.0);
                const harmony_square: f32 = if (harmony_phase < 0.5) 0.5 else -0.5;
                mixed += harmony_square * 0.15;
            }

            // Bass (always playing)
            const bass_phase = @mod(t * bass_freq, 1.0);
            const bass_square: f32 = if (bass_phase < 0.125) 1.0 else -1.0; // 12.5% duty for punchy bass
            mixed += bass_square * 0.4;

            // Simple volume envelope for each note
            const note_phase = @mod(t / sixteenth_note, 1.0);
            const envelope = 1.0 - (note_phase * 0.4); // Decay over the note

            const sample_value: i16 = @intFromFloat(mixed * envelope * 14000.0);
            samples[i * 2] = sample_value;
            samples[i * 2 + 1] = sample_value;
        }

        return wave;
    }
};

// ============================================================================
// VictoryMusic - Victory track player
// ============================================================================

pub const VictoryMusic = struct {
    music: rl.Music,
    is_playing: bool,

    const Self = @This();

    pub fn init() !Self {
        const music = try rl.loadMusicStream("assets/music/snowball_game.mp3");

        return Self{
            .music = music,
            .is_playing = false,
        };
    }

    pub fn deinit(self: *Self) void {
        self.stop();
        rl.unloadMusicStream(self.music);
    }

    pub fn play(self: *Self) void {
        rl.setMusicVolume(self.music, config.SFX_VOLUME);
        rl.playMusicStream(self.music);
        self.is_playing = true;
    }

    pub fn update(self: *Self) void {
        if (self.is_playing) {
            rl.updateMusicStream(self.music);
        }
    }

    pub fn stop(self: *Self) void {
        if (self.is_playing) {
            rl.stopMusicStream(self.music);
            self.is_playing = false;
        }
    }
};

// ============================================================================
// CreditsMusic - End credits track player
// ============================================================================

pub const CreditsMusic = struct {
    music: rl.Music,
    is_playing: bool,

    const Self = @This();

    pub fn init() !Self {
        const music = try rl.loadMusicStream("assets/music/a_hero_is_born.mp3");

        return Self{
            .music = music,
            .is_playing = false,
        };
    }

    pub fn deinit(self: *Self) void {
        self.stop();
        rl.unloadMusicStream(self.music);
    }

    pub fn play(self: *Self) void {
        rl.setMusicVolume(self.music, config.MUSIC_VOLUME);
        rl.playMusicStream(self.music);
        self.is_playing = true;
    }

    pub fn update(self: *Self) void {
        if (self.is_playing) {
            rl.updateMusicStream(self.music);
            // Loop the track while the credits roll
            if (!rl.isMusicStreamPlaying(self.music)) {
                rl.playMusicStream(self.music);
            }
        }
    }

    pub fn stop(self: *Self) void {
        if (self.is_playing) {
            rl.stopMusicStream(self.music);
            self.is_playing = false;
        }
    }
};

// ============================================================================
// GameOverMusic - Game over track player
// ============================================================================

pub const GameOverMusic = struct {
    music: rl.Music,
    is_playing: bool,

    const Self = @This();

    pub fn init() !Self {
        const music = try rl.loadMusicStream("assets/music/the_world_ stood_ still.mp3");

        return Self{
            .music = music,
            .is_playing = false,
        };
    }

    pub fn deinit(self: *Self) void {
        self.stop();
        rl.unloadMusicStream(self.music);
    }

    pub fn play(self: *Self) void {
        rl.setMusicVolume(self.music, config.MUSIC_VOLUME);
        rl.playMusicStream(self.music);
        self.is_playing = true;
    }

    pub fn update(self: *Self) void {
        if (self.is_playing) {
            rl.updateMusicStream(self.music);
            // Loop the track while the game over screen is showing
            if (!rl.isMusicStreamPlaying(self.music)) {
                rl.playMusicStream(self.music);
            }
        }
    }

    pub fn stop(self: *Self) void {
        if (self.is_playing) {
            rl.stopMusicStream(self.music);
            self.is_playing = false;
        }
    }
};

// ============================================================================
// OpeningMusic - Opening screen track player
// ============================================================================

pub const OpeningMusic = struct {
    music: rl.Music,
    is_playing: bool,

    const Self = @This();

    pub fn init() !Self {
        const music = try rl.loadMusicStream("assets/music/their_spears_fell_like_rain_full.ogg");

        return Self{
            .music = music,
            .is_playing = false,
        };
    }

    pub fn deinit(self: *Self) void {
        self.stop();
        rl.unloadMusicStream(self.music);
    }

    pub fn play(self: *Self) void {
        rl.setMusicVolume(self.music, config.MUSIC_VOLUME);
        rl.playMusicStream(self.music);
        self.is_playing = true;
    }

    pub fn update(self: *Self) void {
        if (self.is_playing) {
            rl.updateMusicStream(self.music);
            // Loop the track while the opening screen is showing
            if (!rl.isMusicStreamPlaying(self.music)) {
                rl.playMusicStream(self.music);
            }
        }
    }

    pub fn stop(self: *Self) void {
        if (self.is_playing) {
            rl.stopMusicStream(self.music);
            self.is_playing = false;
        }
    }
};

// ============================================================================
// OriginMusic - Origin story track player
// ============================================================================

pub const OriginMusic = struct {
    music: rl.Music,
    is_playing: bool,

    const Self = @This();

    pub fn init() !Self {
        const music = try rl.loadMusicStream("assets/music/amber_forest_piano.mp3");

        return Self{
            .music = music,
            .is_playing = false,
        };
    }

    pub fn deinit(self: *Self) void {
        self.stop();
        rl.unloadMusicStream(self.music);
    }

    pub fn play(self: *Self) void {
        rl.setMusicVolume(self.music, config.MUSIC_VOLUME);
        rl.playMusicStream(self.music);
        self.is_playing = true;
    }

    /// Scale the track's volume, 0 (silent) to 1 (normal).
    pub fn setFade(self: *Self, fade: f32) void {
        rl.setMusicVolume(self.music, config.MUSIC_VOLUME * fade);
    }

    pub fn update(self: *Self) void {
        if (self.is_playing) {
            rl.updateMusicStream(self.music);
            // Loop the track if the story ever outlasts it
            if (!rl.isMusicStreamPlaying(self.music)) {
                rl.playMusicStream(self.music);
            }
        }
    }

    pub fn stop(self: *Self) void {
        if (self.is_playing) {
            rl.stopMusicStream(self.music);
            self.is_playing = false;
        }
    }
};

