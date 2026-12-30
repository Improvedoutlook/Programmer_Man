"""Draw the enemies' sprite sheet, assets/sprites/bugs.png.

    python tools/make_bug_sprites.py [--preview out.png]

The sheet is a grid of 72x56 frames, facing right, with the ground on row 52 and the
middle of the hitbox on column 36. bug_sprite.zig has to agree with this layout:

    row 0  red bug: walk x6, airborne, squashed
    row 1  beetle: walk x6, airborne, rearing up
    row 2  the same, with a cracked shell
    row 3  beetle charging x6, squashed
    row 4  charging x6 with a cracked shell
    row 5  cracked beetle on its back x4, then the same four flashing white
    row 6  heisenbug: walk x6, airborne, squashed

Needs Pillow.
"""

import math
import sys
from pathlib import Path

from PIL import Image

from sprite_kit import INK, Canvas, finish

WIDTH, HEIGHT, COLUMNS, ROWS = 72, 56, 8, 7
CENTER, GROUND = 36.0, 52.0
OUT = Path(__file__).resolve().parent.parent / "assets" / "sprites" / "bugs.png"

# Each material is (shadow, base, light).
RED = ((112, 22, 40), (198, 48, 52), (255, 132, 92))
RED_LEG = ((92, 20, 36), (164, 42, 46), (232, 104, 76))
GREEN = ((22, 78, 50), (48, 148, 70), (142, 232, 112))
GREEN_LEG = ((26, 74, 46), (58, 138, 66), (128, 208, 98))
CRACKED = ((84, 82, 28), (152, 152, 54), (224, 222, 112))
CRACKED_LEG = ((74, 74, 30), (128, 130, 52), (196, 198, 96))
WHITE = ((206, 226, 226), (240, 250, 248), (255, 255, 255))
PURPLE = ((66, 30, 112), (142, 74, 206), (214, 158, 255))
PURPLE_LEG = ((58, 30, 96), (112, 62, 168), (178, 128, 232))
IRIS = ((150, 84, 12), (255, 196, 52), (255, 240, 168))
BELLY = ((112, 122, 78), (176, 194, 122), (222, 234, 172))
HORN = ((120, 84, 40), (206, 160, 82), (252, 224, 150))
CYAN = ((40, 170, 214), (112, 236, 255), (232, 255, 255))
ANGRY = ((176, 16, 24), (255, 62, 48), (255, 206, 150))
FLESH = (244, 150, 110)

RED_RIM, GREEN_RIM, PURPLE_RIM = (255, 150, 110), (150, 240, 150), (214, 176, 255)


class Critter:
    """Draws in (forward, up) offsets from the ground under the hitbox's middle."""

    def __init__(self, tilt=0, lift=0, flip=False, pivot=(0, 0)):
        self.c = Canvas(WIDTH, HEIGHT)
        self.sin, self.cos = math.sin(math.radians(tilt)), math.cos(math.radians(tilt))
        self.lift, self.flip, self.pivot = lift, flip, pivot

    def at(self, f, u):
        """Body coordinates to the canvas: flipped, tilted nose-up around the pivot, lifted."""
        if self.flip:
            u = 25 - u
        pf, pu = self.pivot
        df, du = f - pf, u - pu
        return (CENTER + pf + df * self.cos - du * self.sin,
                GROUND - self.lift - pu - df * self.sin - du * self.cos)

    def oval(self, f, u, rf, ru, color, start=0, end=360, grow=0.0, shift=(0, 0)):
        points = []
        for i in range(41):
            a = math.radians(start + (end - start) * i / 40)
            x, y = self.at(f + (rf + grow) * math.cos(a), u + (ru + grow) * math.sin(a))
            points.append((x + shift[0], y + shift[1]))
        self.c.poly(points, color)

    def blob(self, f, u, rf, ru, material):
        shadow, base, light = material
        self.oval(f, u, rf, ru, INK, grow=1)
        self.oval(f, u, rf, ru, shadow)
        self.oval(f, u, rf * 0.86, ru * 0.8, base, shift=(rf * 0.08, -ru * 0.18))
        self.oval(f, u, rf * 0.46, ru * 0.26, light, shift=(rf * 0.12, -ru * 0.58))

    def line(self, points, r0, r1, color):
        """A tapering stroke through canvas points."""
        n = len(points) - 1
        for i in range(n):
            self.c.taper(points[i], points[i + 1], r0 + (r1 - r0) * i / n, r0 + (r1 - r0) * (i + 1) / n, color)

    def stroke(self, points, r0, r1, color, ink=0.0):
        points = [self.at(*p) for p in points]
        if ink:
            self.line(points, r0 + ink, r1 + ink, INK)
        self.line(points, r0, r1, color)

    def leg(self, hip, foot, material, bend, far=False):
        """`foot` is an offset from the ground, so walking feet stay planted however the body tilts."""
        a = self.at(*hip)
        b = (CENTER + foot[0], GROUND - foot[1] - 1.2)
        knee = ((a[0] + b[0]) / 2 + bend * 0.7, min(a[1], b[1]) + abs(a[1] - b[1]) * 0.25 - 2.2)
        color = material[0] if far else material[1]
        self.line([a, knee, b], 2.3, 1.7, INK)
        self.line([a, knee, b], 1.4, 0.8, color)
        self.line([b, (b[0] + 1.6, b[1] + 0.2)], 0.8, 0.7, color)
        if not far:
            self.line([(a[0] * 0.4 + knee[0] * 0.6, a[1] * 0.4 + knee[1] * 0.6), knee], 0.6, 0.6, material[2])

    def eye(self, f, u, r, material):
        self.oval(f, u, r, r, INK, grow=0.9)
        self.oval(f, u, r, r, material[1])
        self.oval(f + r * 0.25, u + r * 0.25, r * 0.5, r * 0.5, material[2])


def step(phase, stride, lift):
    """Foot offset within a stride: planted and sliding back, then lifted and swung forward."""
    phase %= 1
    if phase < 0.5:
        return stride * (1 - 4 * phase), 0
    swing = (phase - 0.5) * 2
    return stride * (2 * swing - 1), lift * math.sin(swing * math.pi)


def legs(k, hips, material, phase, stride, lift, far, air):
    """Three legs, stepping in alternating tripods like a real insect's."""
    for i, (f, u, reach) in enumerate(hips):
        if air:
            foot = (f + reach * 0.7 - 2, max(0, k.lift - 3 + (i % 2) * 2))
        else:
            df, du = step(phase + (0.5 if (i + far) % 2 else 0), stride, lift)
            foot = (f + reach + df, du)
        k.leg((f, u), foot, material, 1 if reach > 0 else -1, far)


def red_bug(phase=0.0, air=False):
    k = Critter(tilt=10 if air else 0, lift=5 if air else 0.6 * abs(math.sin(phase * 2 * math.pi)))
    sway = math.sin(phase * 2 * math.pi)
    legs(k, [(-7, 8, -7), (1, 8, -1), (7, 8, 7)], RED_LEG, phase, 3.2, 3, True, air)
    # Far antenna and body, back to front
    k.stroke([(14, 18), (17.5, 22), (22, 23.4), (26 + sway, 22)], 0.7, 0.6, RED[1])
    k.blob(-8, 13.5, 11.5, 9.2, RED)
    for band in (-0.42, 0.06, 0.52):
        half = 9.0 * math.sqrt(1 - band * band)
        k.stroke([(-8 + 11.5 * band - 2.2 * math.cos(a), 13.5 + half * math.sin(a))
                  for a in (math.radians(d) for d in range(-90, 91, 15))], 0.5, 0.5, INK)
    k.blob(4, 12.5, 5.6, 6.6, RED)
    k.blob(12.5, 12.5, 6.8, 6.8, RED)
    # Mandibles, eye and an angry brow
    k.stroke([(17, 8.4), (20.6, 6.4), (19.6 - 0.5 * sway, 3.6)], 1.0, 0.5, RED[1], ink=0.8)
    k.stroke([(14, 7.2), (17, 4.8), (16.4 + 0.5 * sway, 2.4)], 1.0, 0.5, RED[2], ink=0.8)
    k.eye(14.6, 13.6, 2.7, CYAN)
    k.stroke([(11, 17.8), (18.4, 15.6)], 1.0, 0.9, INK)
    k.stroke([(11, 18.4), (12, 24), (15.5, 27.6), (20 - sway, 28.6)], 0.7, 0.6, RED[2])
    legs(k, [(-9, 6.5, -7), (0, 6.5, -1), (6, 6.5, 7)], RED_LEG, phase, 3.2, 3, False, air)
    return finish(k.c, PALETTE, RED_RIM)


def heisenbug(phase=0.0, air=False):
    """A round body that is mostly one big watching eye."""
    k = Critter(tilt=8 if air else 0, lift=5 if air else 0.8 * abs(math.sin(phase * 2 * math.pi)))
    sway = math.sin(phase * 2 * math.pi)
    hips = [(-9, 8, -6), (-1, 7, 0), (7, 8, 6)]
    legs(k, [(f + 1, u + 1, r) for f, u, r in hips], PURPLE_LEG, phase, 3.2, 3, True, air)
    k.stroke([(4, 24), (6, 30), (11, 33 + sway)], 0.8, 0.6, PURPLE[1], ink=0.6)
    # Tail spikes, like the lobes of a wave
    for f, u, r in ((-19, 11, 3.0), (-14.5, 13, 5.6)):
        k.blob(f, u, r, r * 1.15, PURPLE)
    k.blob(-1, 15.5, 13.5, 12.5, PURPLE)
    k.stroke([(-9.5, 8), (-12, 14), (-10, 21)], 0.7, 0.5, PURPLE[0])
    # The eye, with a slit pupil that slides as it walks
    k.oval(4.6, 16, 7.6, 7.8, INK, grow=0.9)
    k.oval(4.6, 16, 7.6, 7.8, WHITE[1])
    k.oval(6.4 + 0.5 * sway, 15.8, 5.0, 5.4, IRIS[1])
    k.oval(6.4 + 0.5 * sway, 14.0, 3.4, 2.6, IRIS[0])
    k.oval(7.2 + 0.5 * sway, 15.8, 1.6, 4.2, INK)
    k.oval(4.4 + 0.5 * sway, 18.8, 1.3, 1.3, WHITE[2])
    k.stroke([(-3.4, 23), (4, 25.4), (12, 22)], 1.3, 1.0, INK)
    k.stroke([(-1, 26), (0, 32), (4 - sway, 36)], 0.8, 0.6, PURPLE[2], ink=0.6)
    k.oval(4 - sway, 36, 1.5, 1.5, IRIS[1], grow=0.2)
    legs(k, hips, PURPLE_LEG, phase, 3.2, 3, False, air)
    return finish(k.c, HEISEN_PALETTE, PURPLE_RIM)


def draw_shell(k, shell, cracked):
    """The domed wing cases: light ridges, the seam between them, and any damage."""
    f, u, rf, ru = -6, 8, 16.5, 18.2
    k.oval(f, u, rf, ru, INK, 0, 180, grow=1)
    k.c.poly([k.at(*p) for p in ((-23, 9), (11, 9), (9, 5.4), (-19, 5.4))], INK)
    k.c.poly([k.at(*p) for p in ((-21.6, 8), (9.6, 8), (8, 6.4), (-18.4, 6.4))], BELLY[0])
    k.oval(f, u, rf, ru, shell[0], 0, 180)
    k.oval(f + 0.8, u + 2.6, rf * 0.9, ru * 0.82, shell[1], 0, 180)
    arc = lambda r, h, a, b: [(f + rf * r * math.cos(math.radians(d)), u + ru * h * math.sin(math.radians(d)))
                              for d in range(a, b + 1, 10)]
    k.stroke(arc(0.84, 0.88, 40, 140), 0.9, 0.7, shell[2])
    k.stroke(arc(0.94, 0.74, 20, 160), 0.6, 0.6, INK)  # the seam
    k.stroke(arc(0.84, 0.56, 30, 150), 0.8, 0.6, shell[2])
    k.stroke(arc(0.86, 0.34, 20, 160), 0.6, 0.6, shell[0])
    if cracked:
        k.c.poly([k.at(*p) for p in ((-9, 27.4), (-1, 27.2), (-3, 22), (-5, 23.4), (-7.4, 20.6))], INK)
        k.c.poly([k.at(*p) for p in ((-7.4, 25.4), (-2.6, 25.4), (-3.6, 23.2), (-5, 24.4), (-7, 22.6))], FLESH)
        k.stroke([(-7, 21), (-9.6, 17.6), (-7, 15), (-10, 10.4)], 0.9, 0.5, INK)
        k.stroke([(-3.4, 22), (0.4, 18.4), (-1, 14.6), (3, 11)], 0.9, 0.5, INK)
        k.stroke([(-9.6, 17.6), (-14.4, 16.4), (-16, 13)], 0.7, 0.5, INK)


def beetle(phase=0.0, cracked=False, air=False, rear=False, charge=False, back=False, flash=False):
    shell, leg = (CRACKED, CRACKED_LEG) if cracked else (GREEN, GREEN_LEG)
    if flash:
        shell = leg = WHITE
    bob = 0.6 * abs(math.sin(phase * 2 * math.pi))
    k = Critter(tilt=24 if rear else 8 if air else -5 if charge else 0, lift=5 if air else 0 if back else bob,
                flip=back, pivot=(-14, 4) if rear else (0, 8))
    far_hips = [(-11, 8, -6), (0, 8, 0), (9, 8, 6)]
    near_hips = [(-12, 7, -6), (-2, 7, 0), (7, 7, 6)]
    stride = 5.5 if charge else 3.6
    wave = lambda i: 3.0 * math.sin(phase * 2 * math.pi + i * 2.1)

    def side(hips, far):
        if back:  # legs flailing in the air
            for i, (f, u, reach) in enumerate(hips):
                a = k.at(f, u)
                k.leg((f, u), (f + reach * 0.9 + wave(i + far), GROUND - a[1] + 8 + 0.6 * wave(i + far + 1)), leg, 1 if reach >= 0 else -1, far)
        elif rear:  # standing on the back pair, the others pawing
            k.leg(hips[0][:2], (hips[0][0] - 4, 0), leg, -1, far)
            for f, u, reach in hips[1:]:
                x, y = k.at(f, u)
                k.leg((f, u), (x - CENTER + 6, GROUND - y - 3 + 2 * far), leg, 1, far)
        else:
            legs(k, hips, leg, phase, stride, 3.4, far, air)

    side(far_hips, True)
    draw_shell(k, shell, cracked)
    if back:
        k.oval(-6, 7.6, 14, 3.4, INK, grow=0.8)
        k.oval(-6, 7.6, 14, 3.4, BELLY[1])
        for f in (-14, -9, -4, 1):
            k.stroke([(f, 5), (f + 0.6, 10)], 0.5, 0.5, BELLY[0])
    # Neck shield, head and horn
    k.blob(9.5, 13.5, 6.6, 8.2, shell)
    k.stroke([(18, 10), (23, 11.5), (26.6, 15.4), (27.4, 21.4)], 2.4, 0.8, HORN[0], ink=1.0)
    k.stroke([(18, 10.6), (22.8, 12.2), (26.0, 16), (27.2, 21)], 1.5, 0.6, HORN[1])
    k.stroke([(20, 12), (23, 13.6), (25.2, 16.6)], 0.6, 0.5, HORN[2])
    k.blob(16.5, 10, 5.4, 5.2, shell)
    k.stroke([(18.6, 6.4), (21.6, 4.8)], 1.2, 0.7, HORN[1], ink=0.8)
    if back:  # dazed: a cross for an eye
        k.oval(17.4, 11, 2.9, 2.9, INK)
        k.stroke([(15.9, 9.5), (18.9, 12.5)], 0.6, 0.6, CYAN[2])
        k.stroke([(15.9, 12.5), (18.9, 9.5)], 0.6, 0.6, CYAN[2])
    else:
        angry = rear or charge
        k.eye(17.6, 11, 3.0 if angry else 2.5, ANGRY if angry else CYAN)
        k.stroke([(13.8, 15.2), (20.6, 13.0)], 1.0, 0.9, INK)
    side(near_hips, False)
    return finish(k.c, PALETTE, GREEN_RIM)


def squashed(material, leg, rim, half, palette=None):
    """Flattened on the spot, legs splayed and shell burst."""
    k = Critter()
    for side in (-1, 1):
        for reach, up in ((half + 6, 5), (half + 5, 1.4), (half - 2, 9)):
            k.stroke([(side * (half - 6), 4), (side * (reach - 3), up + 2.4), (side * reach, up)], 1.2, 0.8, leg[1], ink=0.8)
    k.blob(0, 4.4, half, 4.2, material)
    for f, up in ((-half * 0.5, 7.4), (0, 9), (half * 0.5, 7.4)):
        k.stroke([(f, 1.6), (f - 1.6, 4.4), (f + 0.8, up)], 0.6, 0.5, INK)
    for f, up in ((-half * 0.7, 13), (-3, 16), (half * 0.45, 14)):
        k.oval(f, up, 1.5, 1.5, INK, grow=0.8)
        k.oval(f, up, 1.5, 1.5, material[2])
    x = half * 0.72
    k.stroke([(x - 2, 3), (x + 2, 6.4)], 0.7, 0.7, CYAN[2])
    k.stroke([(x - 2, 6.4), (x + 2, 3)], 0.7, 0.7, CYAN[2])
    return finish(k.c, palette or PALETTE, rim)


PALETTE = [INK, FLESH] + [c for m in (RED, RED_LEG, GREEN, GREEN_LEG, CRACKED, CRACKED_LEG, WHITE, BELLY, HORN, CYAN, ANGRY) for c in m]
HEISEN_PALETTE = [INK] + [c for m in (PURPLE, PURPLE_LEG, IRIS, WHITE, CYAN) for c in m]
CYCLE = [i / 6 for i in range(6)]


def sheet_rows():
    yield [red_bug(p) for p in CYCLE] + [red_bug(0.1, air=True), squashed(RED, RED_LEG, RED_RIM, 15)]
    for cracked in (False, True):
        yield [beetle(p, cracked) for p in CYCLE] + [beetle(0.1, cracked, air=True), beetle(0, cracked, rear=True)]
    yield [beetle(p, charge=True) for p in CYCLE] + [squashed(CRACKED, CRACKED_LEG, GREEN_RIM, 19)]
    yield [beetle(p, True, charge=True) for p in CYCLE]
    yield [beetle(i / 4, True, back=True, flash=flash) for flash in (False, True) for i in range(4)]
    yield [heisenbug(p) for p in CYCLE] + [heisenbug(0.1, air=True), squashed(PURPLE, PURPLE_LEG, PURPLE_RIM, 16, HEISEN_PALETTE)]


def main():
    sheet = Image.new("RGBA", (WIDTH * COLUMNS, HEIGHT * ROWS), (0, 0, 0, 0))
    for row, frames in enumerate(sheet_rows()):
        for col, frame in enumerate(frames):
            box = frame.getbbox()
            if box[0] == 0 or box[1] == 0 or box[2] == WIDTH or box[3] == HEIGHT:
                raise SystemExit(f"row {row} frame {col} is cut off by its frame: {box}")
            sheet.paste(frame, (col * WIDTH, row * HEIGHT))
    sheet.save(OUT, optimize=True)
    if "--preview" in sys.argv:
        back = Image.new("RGBA", sheet.size, (20, 34, 40, 255))
        back.alpha_composite(sheet)
        back.resize((sheet.width * 3, sheet.height * 3), Image.Resampling.NEAREST).save(sys.argv[sys.argv.index("--preview") + 1])


if __name__ == "__main__":
    main()
