"""Draw Programmer Man's sprite sheet, assets/sprites/player.png.

    python tools/make_player_sprite.py [--preview out.png]

PM is a small jointed figure. Each pose is a set of joint angles; the script draws
the armor over it at 8x, shrinks that to pixel size, snaps it to a limited palette
and adds the outline. To change how he moves, edit the pose tables below.

The sheet is a grid of 80x80 frames, facing right, with his feet on row 77 and his
hips over column 38. player.zig and serverroom.zig draw it through pm_sprite.zig,
which has to agree with this layout:

    row 0  idle: 3 of breathing in, then a blink
    row 1  walk, 8 frames
    row 2  run, 8 frames
    row 3  rise, apex, fall, skid, then thumbs up x3: raising, up, up with a wink
    row 4  crouched walk, 8 frames
    row 5  crouched x4, then looking up x4: each 3 of breathing in, then a blink

Crouched frames must stay under CROUCH_TOP, or his head goes through low ceilings.

Needs Pillow.
"""

import math
import sys
from pathlib import Path

from PIL import Image

from sprite_kit import INK, Canvas, along, finish, frame_at

FRAME = 80
COLUMNS = 8
GROUND = 77.0
HIP_X = 38.0
CROUCH_TOP = 29  # two tiles above GROUND: 32 world pixels at the camera's 1.5 zoom
OUT = Path(__file__).resolve().parent.parent / "assets" / "sprites" / "player.png"

THIGH, SHIN, UPPER_ARM, FOREARM = 14.5, 14.5, 10.5, 10.0

RIM = (74, 190, 232)
# Each material is (shadow, base, light).
ARMOR = ((20, 52, 96), (36, 92, 150), (84, 158, 212))
PLATE = ((28, 72, 124), (54, 122, 184), (134, 206, 242))
FAR = ((13, 32, 64), (21, 53, 95), (34, 78, 128))
SUIT = ((13, 28, 56), (24, 48, 86), (38, 72, 118))
SKIN = ((178, 106, 80), (232, 164, 126), (252, 204, 166))
HAIR = ((36, 20, 18), (72, 42, 30), (124, 78, 50))
GLOW = ((40, 170, 214), (112, 236, 255), (232, 255, 255))
PALETTE = [INK] + [c for m in (ARMOR, PLATE, FAR, SUIT, SKIN, HAIR, GLOW) for c in m]


def leg_joints(hip, angles):
    thigh, knee_bend, foot = angles
    knee = along(hip, thigh, THIGH)
    ankle = along(knee, thigh - knee_bend, SHIN)
    return knee, ankle, foot


def boot_points(ankle, foot):
    at = frame_at(ankle, -foot)
    outer = [at(*p) for p in ((-3.3, 2.5), (2.8, 2.5), (4.4, -0.4), (7.6, -1.7), (8.2, -4.4), (-3.7, -4.4))]
    inner = [at(*p) for p in ((-2.4, 2), (2.0, 2), (3.7, -1.1), (6.7, -2.3), (7.1, -3.4), (-2.8, -3.4))]
    shine = [at(*p) for p in ((0.4, 1.4), (1.9, 1.4), (3.4, -1.1), (6.0, -2.1), (3.2, -2.3))]
    return outer, inner, shine


def draw_leg(c, hip, angles, far):
    knee, ankle, foot = leg_joints(hip, angles)
    armor, plate = (FAR, FAR) if far else (ARMOR, PLATE)
    c.limb(hip, knee, 4.5, 3.3, FAR if far else SUIT)
    c.limb(along(hip, angles[0], 3), along(hip, angles[0], THIGH - 4), 3.7, 3.1, armor)
    outer, inner, shine = boot_points(ankle, foot)
    c.limb(knee, ankle, 3.3, 2.6, armor)
    c.poly(outer, INK)
    c.poly(inner, armor[1])
    c.poly(shine, plate[2])
    c.ball((knee[0] + 0.7, knee[1]), 2.7, plate)


def draw_arm(c, shoulder, angles, far):
    upper, bend = angles
    armor, plate = (FAR, FAR) if far else (ARMOR, PLATE)
    elbow = along(shoulder, upper, UPPER_ARM)
    wrist = along(elbow, upper + bend, FOREARM)
    c.limb(shoulder, elbow, 3.0, 2.5, FAR if far else SUIT)
    c.limb(elbow, wrist, 2.7, 3.1, armor)
    c.ball(along(elbow, upper + bend, FOREARM + 1.8), 2.6, plate)
    if not far:
        c.taper(along(elbow, upper + bend, 4), along(elbow, upper + bend, 7.5), 0.6, 0.6, GLOW[1])
    c.ball((shoulder[0], shoulder[1] - 0.6), 4.6 if not far else 4.0, plate)


def draw_torso(c, hip, lean):
    at = frame_at(hip, lean)
    shape = lambda *pts: [at(*p) for p in pts]
    # Waist and belt
    c.poly(shape((-5.6, -2.8), (5.4, -2.8), (5.6, 8), (-5.4, 8)), INK)
    c.poly(shape((-4.6, -1.8), (4.4, -1.8), (4.6, 8), (-4.4, 8)), SUIT[1])
    c.poly(shape((0.5, 2.4), (4.2, 2.4), (4.6, 8), (0.5, 8)), SUIT[2])
    c.poly(shape((-5.0, 0.2), (4.9, 0.2), (4.9, 2.4), (-5.0, 2.4)), PLATE[1])
    c.poly(shape((1.6, 0.1), (4.4, 0.1), (4.4, 2.5), (1.6, 2.5)), GLOW[1])
    # Chest plate
    c.poly(shape((-5.6, 5.6), (5.6, 5.6), (9.0, 11), (8.6, 18.6), (4.4, 21.6), (-5.4, 21.6), (-8.4, 17), (-7.6, 10)), INK)
    c.poly(shape((-4.9, 6.6), (5.0, 6.6), (8.0, 11.3), (7.6, 18), (4.0, 20.6), (-5.0, 20.6), (-7.4, 16.6), (-6.6, 10.3)), ARMOR[0])
    c.poly(shape((-3, 7.4), (4.9, 7.4), (7.6, 11.6), (7.2, 17.8), (3.8, 20.2), (-3.4, 20.2), (-4.6, 14)), ARMOR[1])
    c.poly(shape((-1, 18.4), (6.4, 17.9), (3.8, 20.2), (-2, 20.2)), ARMOR[2])
    # The monitor on his chest
    c.poly(shape((0.0, 9.4), (7.6, 9.4), (8.0, 17.4), (0.0, 17.4)), INK)
    c.poly(shape((0.9, 10.3), (6.9, 10.3), (7.1, 16.5), (0.9, 16.5)), GLOW[1])
    c.poly(shape((0.9, 13.6), (4.2, 16.5), (0.9, 16.5)), GLOW[2])
    c.poly(shape((0.9, 10.3), (6.9, 10.3), (6.9, 11.3), (0.9, 11.3)), GLOW[0])


def draw_head(c, neck, tilt, blink, hair_lift):
    at = frame_at(neck, tilt)
    shape = lambda *pts: [at(*p) for p in pts]
    c.poly(shape((-3.2, -2), (3.0, -2), (3.0, 4), (-3.2, 4)), INK)
    c.poly(shape((-2.3, -1), (2.2, -1), (2.2, 4), (-2.3, 4)), SKIN[0])
    # Face: jaw forward, nose just past the brow
    c.poly(shape((-5.6, 5), (-3, 1.6), (2.6, 0.2), (6.4, 1.2), (7.2, 4.8), (8.6, 6.6), (7.4, 9),
                 (7.4, 14), (-5.6, 14)), INK)
    c.poly(shape((-4.6, 5), (-2, 2.4), (2.8, 1.2), (5.7, 2.0), (6.3, 5.2), (7.5, 6.7), (6.5, 9),
                 (6.5, 13), (-4.6, 13)), SKIN[1])
    c.poly(shape((-4.6, 5), (-2, 2.4), (2.8, 1.2), (5.2, 1.8), (1.6, 3.2), (-1.4, 6), (-1.6, 9), (-4.6, 9)), SKIN[0])
    c.poly(shape((2.0, 5.6), (5.6, 5.6), (6.6, 6.8), (5.4, 7.2), (2.2, 7.0)), SKIN[2])
    c.poly(shape((3.4, 3.1), (6.0, 3.3), (6.0, 4.1), (3.4, 3.9)), HAIR[0])  # mouth
    # Eye and brow
    if blink:
        c.poly(shape((2.6, 8.0), (6.2, 8.0), (6.2, 8.8), (2.6, 8.8)), SKIN[0])
    else:
        c.poly(shape((2.4, 7.5), (6.4, 7.5), (6.4, 9.5), (2.4, 9.9)), GLOW[2])
        c.poly(shape((4.4, 7.5), (6.0, 7.5), (6.0, 9.5), (4.4, 9.5)), GLOW[0])
    c.poly(shape((1.8, 10.0), (6.8, 9.2), (6.9, 10.3), (1.8, 11.4)), HAIR[0])
    # Hair: swept back, with a quiff that lifts as he moves
    h = hair_lift
    c.poly(shape((-3.4, 5.4), (-6.4, 6), (-7.6 - h, 10.4), (-6.8 - h, 15), (-3, 18.2), (3, 19.2), (7.6, 18.2 + h * 0.4),
                 (8.9, 15.4), (7.4, 12.0), (3, 12.2), (0.4, 11), (-0.6, 8.6), (-2.6, 8.4)), INK)
    c.poly(shape((-3.9, 6.6), (-5.7, 7), (-6.6 - h, 10.6), (-5.9 - h, 14.4), (-2.6, 17.2), (3, 18.2), (7.0, 17.3 + h * 0.4),
                 (7.8, 15.4), (6.6, 13.0), (2.6, 13.2), (-0.4, 11.6), (-1.6, 9.4), (-3.2, 9)), HAIR[1])
    c.poly(shape((-1.6, 15.6), (2.6, 16.9), (6.4, 16.5 + h * 0.4), (6.0, 15.2), (2.4, 15.4)), HAIR[2])
    c.poly(shape((-4.8, 11), (-3.4, 14.4), (-1.6, 15), (-3.2, 11)), HAIR[2])
    c.disc(at(-1.9, 7.4), 1.5, SKIN[0])  # ear
    c.disc(at(-1.6, 7.6), 0.8, SKIN[1])


def render(pose):
    near, far = pose["near_leg"], pose["far_leg"]
    lean = pose.get("lean", 0)
    # Put the lowest boot on the ground, whatever the legs are doing.
    lowest = max(y for leg in (near, far)
                 for _, y in boot_points(*leg_joints((0, 0), leg)[1:])[0])
    hip = (HIP_X + pose.get("shift", 0), GROUND - lowest - pose.get("lift", 0))
    chest = frame_at(hip, lean)
    breath = pose.get("breath", 0)

    c = Canvas(FRAME, FRAME)
    draw_arm(c, chest(3.8, 17.4 + breath), pose["far_arm"], far=True)
    draw_leg(c, (hip[0] + 1.6, hip[1]), far, far=True)
    draw_leg(c, (hip[0] - 1.4, hip[1]), near, far=False)
    draw_torso(c, chest(0, breath), lean)
    draw_head(c, chest(0.6, 21.0 + breath), pose.get("head", lean * 0.35), pose.get("blink", False), pose.get("hair", 0))
    draw_arm(c, chest(-4.6, 17.0 + breath), pose["near_arm"], far=False)
    return finish(c, PALETTE, RIM)


def thumbs_up(raised, wink):
    """Facing the player, unlike every other pose. `raised` is how far the arm is up, 0 to 1."""
    c = Canvas(FRAME, FRAME)
    x = HIP_X
    hip, shoulder = 44.0, 28.5
    for side in (-1, 1):
        # Legs planted apart, boots pointing at the player
        top, knee, ankle = (x + side * 4, hip), (x + side * 5.6, 58), (x + side * 6.8, 71)
        c.limb(top, knee, 4.4, 3.4, SUIT)
        c.limb((top[0], top[1] + 3), (knee[0], knee[1] - 4), 3.7, 3.1, ARMOR)
        c.limb(knee, ankle, 3.3, 2.9, ARMOR)
        c.poly([(ankle[0] - 4, 77), (ankle[0] - 3.4, 71), (ankle[0] + 3.4, 71), (ankle[0] + 4, 77)], INK)
        c.poly([(ankle[0] - 3, 76), (ankle[0] - 2.5, 71.6), (ankle[0] + 2.5, 71.6), (ankle[0] + 3, 76)], ARMOR[1])
        c.poly([(ankle[0] - 1, 75), (ankle[0] - 0.6, 72), (ankle[0] + 1.6, 72), (ankle[0] + 2, 75)], PLATE[2])
        c.ball((knee[0], knee[1]), 2.8, PLATE)

    # The arm at rest, fist on his hip
    elbow = (x - 17, 38)
    c.limb((x - 10.5, shoulder), elbow, 3.0, 2.5, SUIT)
    c.limb(elbow, (x - 9.5, 45), 2.7, 2.9, ARMOR)
    c.ball((x - 8.6, 45.4), 2.6, PLATE)

    mirror = lambda *pts: [(x + dx, y) for dx, y in pts] + [(x - dx, y) for dx, y in reversed(pts)]
    c.poly(mirror((6.4, 36), (6.6, 48)), INK)  # waist
    c.poly(mirror((5.4, 36), (5.6, 47)), SUIT[1])
    c.poly(mirror((5.8, 42.4), (5.8, 45)), PLATE[1])  # belt
    c.poly(mirror((1.8, 42.2), (1.8, 45.2)), GLOW[1])
    c.poly(mirror((5, 22.6), (11, 25.4), (10.6, 33), (6.6, 39.4)), INK)  # chest
    c.poly(mirror((4.6, 23.6), (10, 26), (9.6, 32.6), (6, 38.4)), ARMOR[0])
    c.poly(mirror((4.4, 23.6), (9.2, 26), (8.6, 31.8), (5.2, 36.8)), ARMOR[1])
    c.poly([(x - 8, 26.4), (x - 4, 24), (x + 4, 24), (x + 8, 26.4)], ARMOR[2])
    c.poly(mirror((5, 26.6), (5, 35.4)), INK)  # monitor
    c.poly(mirror((4, 27.6), (4, 34.4)), GLOW[1])
    c.poly([(x - 4, 27.6), (x + 1.4, 27.6), (x - 4, 31.8)], GLOW[2])
    c.poly(mirror((4, 33.4), (4, 34.4)), GLOW[0])

    # Head, facing front with a grin
    c.poly(mirror((3, 19), (3, 25)), INK)
    c.poly(mirror((2, 19), (2, 24)), SKIN[0])
    c.poly(mirror((7.2, 8), (7.4, 14.6), (5, 19.6), (2, 21.6)), INK)
    for side in (-1, 1):
        c.disc((x + side * 7.2, 13.8), 1.9, INK)
        c.disc((x + side * 7.0, 13.8), 1.1, SKIN[0])
    c.poly(mirror((6.2, 8), (6.4, 14.4), (4.4, 18.8), (1.8, 20.6)), SKIN[1])
    c.poly([(x - 6.2, 9), (x - 6.4, 14.4), (x - 4.4, 18.8), (x - 1.8, 20.6), (x - 3.6, 16), (x - 4.4, 9)], SKIN[0])
    c.poly([(x + 1.6, 14.4), (x + 5.2, 14.2), (x + 4.4, 16.4), (x + 2, 16.2)], SKIN[2])
    c.poly([(x - 0.8, 13), (x + 0.8, 13), (x + 1, 15.6), (x - 1, 15.6)], SKIN[2])
    c.poly([(x - 3.4, 16.6), (x + 3.4, 16.6), (x + 2.2, 18.8), (x - 2.2, 18.8)], INK)
    c.poly([(x - 2.6, 16.8), (x + 2.6, 16.8), (x + 2.2, 17.9), (x - 2.2, 17.9)], GLOW[2])
    for side in (-1, 1):
        ex = x + side * 3.2
        if wink and side == 1:
            c.taper((ex - 1.6, 13.2), (ex, 12.2), 0.55, 0.55, INK)
            c.taper((ex, 12.2), (ex + 1.6, 13.2), 0.55, 0.55, INK)
        else:
            c.poly([(ex - 1.7, 11.4), (ex + 1.7, 11.4), (ex + 1.7, 13.6), (ex - 1.7, 13.6)], GLOW[2])
            c.poly([(ex - 0.6, 11.4), (ex + 0.9, 11.4), (ex + 0.9, 13.6), (ex - 0.6, 13.6)], GLOW[0])
        lift = 0.8 if side == -1 or not wink else 0
        c.poly([(ex - 2, 10.6 - lift), (ex + 2, 10.6 - lift), (ex + 2, 11.5 - lift), (ex - 2, 11.5 - lift)], HAIR[0])
    c.poly([(x - 8, 11.6), (x - 8.2, 6.4), (x - 5.4, 3.2), (x + 1, 2.2), (x + 6.6, 3.6), (x + 8.2, 7), (x + 7.8, 11.6),
            (x + 6.2, 11), (x + 5.4, 8.4), (x - 1, 9.4), (x - 5.6, 8.2), (x - 6.2, 11)], INK)
    c.poly([(x - 7, 10), (x - 7.1, 6.8), (x - 4.8, 4.2), (x + 1, 3.2), (x + 6, 4.5), (x + 7.1, 7.2), (x + 6.8, 10),
            (x + 5.8, 7.4), (x - 1, 8.4), (x - 6, 7.2)], HAIR[1])
    c.poly([(x - 3.6, 5.6), (x + 1, 4.4), (x + 5, 5.4), (x + 1, 6), (x - 2.6, 7)], HAIR[2])

    # The thumb arm swings up in front of him
    c.ball((x - 10.8, shoulder - 0.8), 4.4, PLATE)
    elbow = (x + 17 - raised, 38.5)
    fist = (x + 17 + 2 * raised, 45 - 18.5 * raised)
    c.limb((x + 10.5, shoulder), elbow, 3.0, 2.5, SUIT)
    c.limb(elbow, (fist[0], fist[1] + 2.4), 2.7, 3.1, ARMOR)
    c.ball((x + 10.8, shoulder - 0.8), 4.4, PLATE)
    if raised == 1:
        thumb = (fist[0] - 1.8, fist[1] - 3), (fist[0] - 2.2, fist[1] - 8.4)
        c.taper(*thumb, 2.7, 2.4, INK)
        c.taper(*thumb, 1.7, 1.4, PLATE[1])
        c.taper((thumb[0][0] + 0.3, thumb[0][1]), (thumb[1][0] + 0.3, thumb[1][1]), 0.8, 0.8, PLATE[2])
    c.disc(fist, 4.9, INK)
    c.disc(fist, 3.9, PLATE[1])
    c.disc((fist[0] + 0.4, fist[1] - 1.4), 2.2, PLATE[2])
    for k in range(3):  # curled fingers
        y = fist[1] - 1.3 + k * 1.9
        c.taper((fist[0] - 0.6, y), (fist[0] + 3.4, y), 0.35, 0.35, INK)
    if wink:  # a glint off the thumb
        gx, gy = fist[0] + 3.4, fist[1] - 10
        c.taper((gx, gy - 3), (gx, gy + 3), 0.55, 0.55, GLOW[2])
        c.taper((gx - 3, gy), (gx + 3, gy), 0.55, 0.55, GLOW[2])
    return finish(c, PALETTE, RIM)


# --- Poses. Legs are (thigh, knee bend, toe up); arms are (upper arm, elbow bend). ---

WALK_LEG = [(25, 4, 16), (21, 15, 0), (9, 9, 0), (-5, 4, 0), (-19, 10, -20), (-13, 42, -42), (10, 58, -18), (27, 32, 6)]
RUN_LEG = [(34, 20, 6), (20, 36, 0), (0, 30, 0), (-22, 16, -28), (-34, 32, -52), (-10, 92, -60), (30, 108, -30), (52, 74, -4)]


def cycle(legs, arm_swing, elbow, lean, lift, hair):
    poses = []
    for i in range(8):
        swing = math.cos(i / 8 * 2 * math.pi)  # 1 when the near leg is forward
        poses.append({
            "near_leg": legs[i], "far_leg": legs[(i + 4) % 8],
            "near_arm": (-swing * arm_swing - 4, elbow + swing * elbow * 0.1),
            "far_arm": (swing * arm_swing - 4, elbow - swing * elbow * 0.1),
            "lean": lean, "lift": lift[i % 4], "hair": hair[i % 4],
        })
    return poses


def idle():
    stand = {"near_leg": (-9, 3, 0), "far_leg": (13, 8, 0), "near_arm": (-14, 24), "far_arm": (4, 14), "head": 0}
    return breathing(stand)


def breathing(pose):
    return [dict(pose, breath=0), dict(pose, breath=0.5), dict(pose, breath=1), dict(pose, breath=0, blink=True)]


CROUCH = {"lean": 50, "head": 8, "shift": -7}
CROUCH_HIP = 13.5  # how high his hips stay above the ground
CROUCH_ANKLE = 4.4  # an ankle's height when its boot is flat


def crouched_arms(swing):
    """Elbows bent and fists up at his chest. `swing` rocks them a little, one against the other."""
    return {"near_arm": (-32 - 11 * swing, 138 - 3 * swing), "far_arm": (-12 + 11 * swing, 124 + 3 * swing)}


def crouched():
    """Down on his near knee, with the far foot planted in front."""
    poses = breathing(dict(CROUCH, near_leg=(51, 162, -58), far_leg=(113, 122, 0)))
    return [dict(pose, **crouched_arms(0.5 * pose["breath"] - 0.25)) for pose in poses]


def leg_to(x, height):
    """Bend a leg to put its ankle `x` ahead of his hip and `height` above the ground, boot level."""
    down = CROUCH_HIP - height
    reach = math.hypot(x, down)
    bend = math.degrees(math.acos(reach / 2 / THIGH))  # thigh and shin are the same length
    return (math.degrees(math.atan2(x, down)) + bend, 2 * bend, 0)


def crouched_walk():
    def leg(phase):
        # The foot slides back along the ground for half the cycle, then lifts forward.
        turn = phase / 8 * 2 * math.pi
        return leg_to(4.5 + 7.5 * math.cos(turn), CROUCH_ANKLE + 3.5 * max(0, -math.sin(turn)))
    poses = []
    for i in range(8):
        swing = math.cos(i / 8 * 2 * math.pi)
        poses.append(dict(CROUCH, near_leg=leg(i), far_leg=leg(i + 4), hair=0.3 + 0.3 * abs(swing), **crouched_arms(swing)))
    return poses


def looking_up():
    return breathing({"near_leg": (-9, 3, 0), "far_leg": (13, 8, 0), "near_arm": (-20, 18), "far_arm": (0, 12),
                      "lean": -5, "head": -32})


ROWS = [
    idle(),
    cycle(WALK_LEG, arm_swing=27, elbow=26, lean=3, lift=(0, 0, 0, 0), hair=(0, 0.4, 0.6, 0.2)),
    cycle(RUN_LEG, arm_swing=54, elbow=76, lean=15, lift=(1, 0, 0, 3), hair=(1.0, 1.6, 1.2, 0.6)),
    [
        {"near_leg": (-14, 34, -40), "far_leg": (62, 88, -14), "near_arm": (-48, 60), "far_arm": (128, 24), "lean": 7, "hair": 0},
        {"near_leg": (22, 84, -24), "far_leg": (58, 92, -6), "near_arm": (-52, 58), "far_arm": (72, 50), "lean": 5, "hair": 0.8},
        {"near_leg": (-6, 34, -18), "far_leg": (36, 46, 0), "near_arm": (-88, 34), "far_arm": (96, 32), "lean": 2, "hair": 1.8},
        {"near_leg": (-40, 8, 0), "far_leg": (44, 74, 0), "near_arm": (-62, 34), "far_arm": (62, 40), "lean": 16, "shift": 5, "hair": 1.4},
        thumbs_up(0.45, wink=False), thumbs_up(1, wink=False), thumbs_up(1, wink=True),
    ],
    crouched_walk(),
    crouched() + looking_up(),
]


def main():
    sheet = Image.new("RGBA", (FRAME * COLUMNS, FRAME * len(ROWS)), (0, 0, 0, 0))
    for row, poses in enumerate(ROWS):
        for col, pose in enumerate(poses):
            frame = pose if isinstance(pose, Image.Image) else render(pose)
            box = frame.getbbox()
            if box[0] == 0 or box[1] == 0 or box[2] == FRAME or box[3] == FRAME:
                raise SystemExit(f"row {row} frame {col} is cut off by its frame: {box}")
            if (row == 4 or (row == 5 and col < 4)) and box[1] < CROUCH_TOP:
                raise SystemExit(f"row {row} frame {col} is too tall for a crouch: {box}")
            sheet.paste(frame, (col * FRAME, row * FRAME))
            if "--preview" in sys.argv:
                print(row, col, box)
    sheet.save(OUT, optimize=True)
    if "--preview" in sys.argv:
        back = Image.new("RGBA", sheet.size, (20, 34, 40, 255))
        back.alpha_composite(sheet)
        back.resize((sheet.width * 3, sheet.height * 3), Image.Resampling.NEAREST).save(sys.argv[sys.argv.index("--preview") + 1])


if __name__ == "__main__":
    main()
