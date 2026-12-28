"""Draw the Server Room's furniture, assets/sprites/room.png.

    python tools/make_room_sprites.py [--preview out.png]

Each piece has a fixed place on the sheet, listed in SPOTS; room_sprite.zig has to agree.
The wall, floor and ceiling are gray, for the game to tint in each level's colors. Lights,
screens' contents and signs' text are drawn by the game (serverroom.zig), so sockets and
screens are left dark here.

Needs Pillow.
"""

import math
import random
import sys
from pathlib import Path

from PIL import Image

from sprite_kit import INK, Canvas, Pixels, finish

OUT = Path(__file__).resolve().parent.parent / "assets" / "sprites" / "room.png"
SHEET = (640, 456)

# (x, y, width, height)
SPOTS = {
    "wall": (0, 0, 80, 100),
    "floor": (80, 0, 80, 100),
    "ceiling": (160, 0, 80, 48),
    "blades": (160, 48, 64, 64),
    "door": (240, 0, 64, 132),
    "kiosk": (304, 0, 76, 126),
    "fan": (380, 0, 88, 88),
    "cables": (468, 0, 72, 184),
    "conduit": (540, 0, 40, 100),
    "mast": (580, 0, 56, 412),
    "rack": (0, 136, 72, 290),
    "desk": (80, 180, 290, 270),
}

TOP, LIGHT, BASE, DARK, DEEP = (206, 222, 234), (128, 150, 170), (82, 102, 124), (52, 67, 88), (32, 42, 60)
BLACK = (13, 17, 25)
GOLD, GOLD_LIGHT, GOLD_DARK = (206, 162, 62), (255, 224, 130), (124, 92, 40)


def gray(v):
    return (v, v, v)


def panel(p, x, y, w, h, colors=(TOP, LIGHT, BASE, DARK), ink=True):
    """A raised metal plate, lit from the upper left."""
    top, light, base, dark = colors
    if ink:
        p.box(x, y, w, h, INK)
        x, y, w, h = x + 1, y + 1, w - 2, h - 2
    p.box(x, y, w, h, base)
    p.box(x, y, w, 1, top)
    p.box(x, y + 1, 1, h - 1, light)
    p.box(x + w - 1, y + 1, 1, h - 1, dark)
    p.box(x, y + h - 1, w, 1, dark)


def screw(p, x, y):
    p.box(x, y, 2, 2, DARK)
    p.dots([(x, y)], TOP)


def wall():
    p = Pixels(80, 100, 0, 0)
    p.box(0, 0, 80, 100, gray(150))
    for x, y, w, h in ((0, 0, 80, 64), (0, 64, 40, 36), (40, 64, 40, 36)):
        p.box(x, y, w, h, gray(92))
        p.box(x + 1, y + 1, w - 2, h - 2, gray(150))
        p.box(x + 1, y + 1, w - 2, 1, gray(196))
        p.box(x + 1, y + 1, 1, h - 2, gray(176))
        p.box(x + 1, y + h - 2, w - 2, 1, gray(122))
        for sx, sy in ((x + 4, y + 4), (x + w - 6, y + 4), (x + 4, y + h - 6), (x + w - 6, y + h - 6)):
            p.box(sx, sy, 2, 2, gray(108))
            p.dots([(sx, sy)], gray(205))
    # A recess with a pipe across it
    p.box(12, 22, 56, 22, gray(108))
    p.box(12, 22, 56, 1, gray(80))
    p.box(12, 43, 56, 1, gray(182))
    for i, y in enumerate((27, 33, 39)):
        p.box(16, y, 48 - i * 10, 2, gray(132))
        p.box(16, y, 48 - i * 10, 1, gray(164))
    p.box(48, 72, 24, 3, gray(118))
    p.box(48, 78, 24, 3, gray(118))
    p.box(48, 84, 24, 3, gray(118))
    return p.image


def floor():
    """A thick lip PM walks on, over the raised floor's supports and cable runs."""
    p = Pixels(80, 100, 0, 0)
    p.box(0, 0, 80, 100, gray(88))
    p.box(0, 0, 80, 3, gray(250))
    p.box(0, 3, 80, 9, gray(200))
    p.box(0, 12, 80, 3, gray(120))
    p.box(0, 15, 80, 3, gray(46))
    for x in range(0, 80, 8):  # tread marks
        p.box(x + 2, 6, 4, 1, gray(150))
        p.box(x + 5, 9, 4, 1, gray(150)) if x < 72 else None
    p.box(79, 3, 1, 12, gray(96))
    p.box(0, 3, 1, 12, gray(232))
    p.box(34, 18, 12, 82, gray(128))  # support
    p.box(34, 18, 2, 82, gray(170))
    p.box(44, 18, 2, 82, gray(84))
    p.box(30, 18, 20, 5, gray(150))
    p.box(30, 18, 20, 1, gray(196))
    for y, v in ((40, 126), (47, 108), (56, 134), (78, 112)):  # cables
        p.box(0, y, 80, 4, gray(v))
        p.box(0, y, 80, 1, gray(v + 44))
        p.box(0, y + 3, 80, 1, gray(v - 44))
    p.box(33, 38, 14, 24, gray(150))
    p.box(33, 38, 14, 1, gray(210))
    p.box(33, 61, 14, 1, gray(84))
    return p.image


def ceiling():
    p = Pixels(80, 48, 0, 0)
    p.box(0, 0, 80, 14, gray(96))
    p.box(0, 14, 80, 2, gray(50))
    p.box(0, 11, 80, 1, gray(150))
    for y, v in ((18, 150), (25, 120)):  # pipes
        p.box(0, y, 80, 6, gray(v))
        p.box(0, y + 1, 80, 1, gray(v + 60))
        p.box(0, y + 5, 80, 1, gray(v - 50))
    for x in (8, 58):
        p.box(x, 14, 5, 20, gray(180))
        p.box(x, 14, 1, 20, gray(228))
        p.box(x + 4, 14, 1, 20, gray(100))
    p.box(24, 14, 26, 6, gray(60))  # lamp
    p.box(26, 19, 22, 3, gray(255))
    return p.image


def blades():
    c = Canvas(64, 64)
    for i in range(6):
        a = math.radians(i * 60)
        at = lambda r, bend: (32 + math.cos(a + bend) * r, 32 + math.sin(a + bend) * r)
        c.poly([at(6, -0.4), at(20, -0.30), at(29.5, 0.02), at(29, 0.42), at(18, 0.30), at(6, 0.4)], INK)
        c.poly([at(6, -0.3), at(20, -0.22), at(28.2, 0.06), at(27.8, 0.34), at(18, 0.22), at(6, 0.3)], LIGHT)
        c.poly([at(6, -0.3), at(20, -0.22), at(28.2, 0.06), at(20, -0.06)], TOP)
    c.disc((32, 32), 8, INK)
    c.disc((32, 32), 7, BASE)
    c.disc((31, 31), 4, LIGHT)
    return finish(c, [INK, TOP, LIGHT, BASE], INK)


def fan():
    p = Pixels(88, 88, 0, 0)
    panel(p, 0, 0, 88, 88)
    for x in (4, 82):
        for y in (4, 82):
            screw(p, x, y)
    for r, color in ((40, INK), (39, DARK), (37, LIGHT), (35, INK), (34, BLACK)):
        p.draw.ellipse((44 - r, 44 - r, 43 + r, 43 + r), fill=color)
    return p.image


def cables():
    """Hanging from the ceiling's pipes into the top of a rack."""
    c = Canvas(72, 184)
    looms = [((14, 0), (8, 76), (22, 180), (196, 62, 58)), ((26, 0), (34, 96), (30, 180), GOLD),
             ((46, 0), (30, 70), (42, 180), (62, 146, 206)), ((58, 0), (66, 90), (52, 180), (84, 178, 110))]
    for start, mid, end, color in looms:
        points = []
        for i in range(25):
            t = i / 24
            points.append(tuple((1 - t) ** 2 * a + 2 * t * (1 - t) * (2 * m - (a + b) / 2) + t * t * b
                                for a, m, b in zip(start, mid, end)))
        dark = tuple(v * 5 // 9 for v in color)
        light = tuple(min(255, v + 60) for v in color)
        for r, shade, dx in ((2.9, INK, 0), (2.0, dark, 0), (1.3, color, -0.4), (0.5, light, -0.9)):
            for a, b in zip(points, points[1:]):
                c.taper((a[0] + dx, a[1]), (b[0] + dx, b[1]), r, r, shade)
    image = c.image.resize(c.size, Image.Resampling.BOX)
    p = Pixels(72, 184, 0, 0)
    p.image.alpha_composite(image)
    panel(p, 16, 176, 42, 8)
    return p.image


def conduit():
    p = Pixels(40, 100, 0, 0)
    p.box(4, 0, 32, 100, INK)
    p.box(5, 0, 4, 100, BASE)
    p.box(5, 0, 1, 100, TOP)
    p.box(31, 0, 4, 100, DARK)
    p.box(9, 0, 22, 100, BLACK)  # the glowing core goes here
    for y in (4, 54):
        panel(p, 0, y, 40, 14)
        screw(p, 4, y + 6)
        screw(p, 34, y + 6)
        p.box(12, y + 5, 16, 4, INK)
    return p.image


def mast():
    p = Pixels(56, 412, 0, 0)
    for y in range(64, 400, 28):  # lattice
        half = 6 + (y - 64) * 14 // 336
        for a, b in (((28 - half, y), (28 + half, y + 28)), ((28 + half, y), (28 - half, y + 28))):
            for dx in (-1, 0, 1):
                p.path([(a[0] + dx, a[1]), (b[0] + dx, b[1])], INK if dx else BASE)
        p.box(28 - half, y, half * 2, 3, INK)
        p.box(28 - half, y + 1, half * 2, 1, LIGHT)
    for side in (-1, 1):
        for i in range(340):
            x = 28 + side * (6 + i * 14 // 336)
            p.box(x - 2, 62 + i, 4, 1, INK)
            p.box(x - 1, 62 + i, 2, 1, LIGHT if side < 0 else BASE)
    panel(p, 4, 398, 48, 14)
    p.box(27, 14, 3, 50, INK)
    p.box(28, 14, 1, 50, TOP)
    panel(p, 20, 0, 17, 17)  # beacon housing
    p.box(23, 3, 11, 11, BLACK)
    # Dish
    p.draw.ellipse((3, 28, 34, 59), fill=INK)
    p.draw.ellipse((4, 29, 33, 58), fill=BASE)
    p.draw.ellipse((7, 32, 32, 57), fill=LIGHT)
    p.draw.ellipse((11, 36, 32, 57), fill=TOP)
    p.path([(20, 45), (6, 30)], INK)
    p.box(4, 28, 5, 5, INK)
    p.box(5, 29, 3, 3, GOLD)
    return p.image


def rack():
    p = Pixels(72, 290, 0, 0)
    panel(p, 0, 0, 72, 290, (LIGHT, BASE, DARK, DEEP))
    p.box(4, 5, 64, 277, INK)
    p.box(5, 6, 62, 275, BLACK)
    random.seed(4)
    kinds = ["blade", "drives", "blade", "vent", "blade", "drives", "patch", "blade", "vent", "blade", "drives", "blade", "patch", "blade", "vent"]
    for i, kind in enumerate(kinds):  # serverroom.zig puts three lights in the left of each
        y = 8 + i * 18
        panel(p, 5, y, 62, 17, (LIGHT, BASE, DARK, DEEP))
        for x in (10, 17, 24):
            p.box(x - 1, y + 5, 6, 6, INK)
            p.box(x, y + 6, 4, 4, BLACK)
        if kind == "blade":
            for k in range(3):
                p.box(34, y + 4 + k * 3, 20, 2, INK)
                p.box(34, y + 5 + k * 3, 20, 1, BASE)
            p.box(58, y + 4, 4, 9, INK)
            p.box(59, y + 5, 2, 7, TOP)
        elif kind == "drives":
            for k in range(4):
                panel(p, 32 + k * 8, y + 3, 7, 11, (TOP, LIGHT, BASE, DARK))
                p.box(34 + k * 8, y + 10, 3, 1, INK)
        elif kind == "vent":
            for k in range(9):
                p.box(33 + k * 3 + k // 3, y + 3, 2, 11, INK)
                p.box(34 + k * 3 + k // 3, y + 3, 1, 11, DEEP)
        else:
            for k in range(5):
                p.box(33 + k * 6, y + 5, 4, 4, INK)
                color = random.choice([(196, 62, 58), GOLD, (62, 146, 206), (84, 178, 110)])
                p.box(34 + k * 6, y + 6, 2, 9, color)
    p.box(4, 283, 64, 6, DEEP)
    return p.image


def door():
    """The lit way out, 132 tall. Its sign's text is drawn by the game."""
    p = Pixels(64, 132, 0, 0)
    panel(p, 8, 0, 48, 16, (LIGHT, BASE, DARK, DEEP))  # sign
    p.box(11, 3, 42, 10, BLACK)
    panel(p, 0, 16, 64, 116)
    for i in range(0, 114, 12):  # hazard stripes down the frame
        for k in range(6):
            for x in (2, 57):
                p.box(x, min(18 + i + k, 129), 5, 1, GOLD_LIGHT if k == 0 else GOLD)
        for x in (2, 57):
            p.box(x, 24 + i, 5, 6, BLACK) if 24 + i < 126 else None
    p.box(8, 23, 48, 109, INK)
    for x, w in ((9, 23), (33, 22)):  # two sliding halves
        panel(p, x, 24, w, 108, (TOP, LIGHT, BASE, DARK), ink=False)
        p.box(x + 4, 32, w - 8, 34, INK)
        p.box(x + 5, 33, w - 10, 32, (46, 116, 150))
        p.box(x + 5, 33, w - 10, 10, (92, 190, 220))
        p.path([(x + 6, 60), (x + 6 + w - 13, 60 - w + 13)], (190, 240, 255))
        for y in (76, 84, 92):
            p.box(x + 4, y, w - 8, 3, DARK)
            p.box(x + 4, y + 3, w - 8, 1, LIGHT)
    p.box(28, 72, 3, 14, INK)
    p.box(33, 72, 3, 14, INK)
    p.box(29, 73, 1, 12, GOLD_LIGHT)
    p.box(34, 73, 1, 12, GOLD_LIGHT)
    return p.image


def kiosk():
    p = Pixels(76, 126, 0, 0)
    # Body, wider at the foot, with the disk slot in its face at (24, 54)
    panel(p, 12, 38, 52, 84)
    panel(p, 6, 116, 64, 10, (LIGHT, BASE, DARK, DEEP))
    p.box(18, 47, 40, 20, INK)
    p.box(19, 48, 38, 18, DARK)
    p.box(19, 48, 38, 1, DEEP)
    p.box(24, 54, 28, 6, BLACK)
    p.box(24, 60, 28, 1, LIGHT)
    p.box(35, 62, 6, 3, LIGHT)
    # Floppy emblem
    p.box(30, 74, 16, 16, INK)
    p.box(31, 75, 14, 14, (62, 146, 206))
    p.box(31, 75, 14, 1, (150, 214, 250))
    p.box(34, 75, 8, 5, TOP)
    p.box(39, 76, 2, 3, INK)
    p.box(33, 82, 10, 7, (240, 246, 250))
    p.box(34, 84, 8, 1, LIGHT)
    p.box(34, 86, 6, 1, LIGHT)
    for y in (96, 101, 106):
        p.box(22, y, 32, 2, INK)
        p.box(22, y + 2, 32, 1, LIGHT)
    for x in (15, 58):
        screw(p, x, 42)
        screw(p, x, 110)
    # Screen hood
    panel(p, 0, 0, 76, 44)
    p.box(5, 5, 66, 34, INK)
    p.box(6, 6, 64, 32, (8, 14, 14))
    p.box(2, 41, 72, 1, DARK)
    return p.image


def desk():
    """The big monitor and its desk. The screen is the 234x206 at (22, 18)."""
    p = Pixels(290, 270, 0, 0)
    panel(p, 6, 2, 266, 238)
    p.clear([(6, 2), (271, 2)])
    p.box(8, 4, 262, 2, LIGHT)
    p.box(266, 6, 4, 230, DARK)
    p.box(16, 12, 246, 218, DARK)
    p.box(17, 13, 244, 216, DEEP)
    p.box(18, 229, 244, 1, LIGHT)
    p.box(20, 16, 238, 210, INK)
    p.box(22, 18, 234, 206, (8, 14, 12))
    for y in range(18, 224, 3):
        p.box(22, y, 234, 1, (12, 22, 18))
    for x, y in ((22, 18), (255, 18), (22, 223), (255, 223)):
        p.dots([(x, y)], INK)
    for k in range(8):  # vents, then knobs
        p.box(26 + k * 6, 232, 3, 5, INK)
    for x in (206, 220):
        p.box(x, 232, 6, 5, INK)
        p.box(x + 1, 232, 4, 3, TOP)
    p.box(236, 231, 14, 6, INK)  # socket for the power light at (238, 232)
    # Desk
    panel(p, 0, 244, 290, 9)
    panel(p, 6, 252, 278, 18, (LIGHT, BASE, DARK, DEEP))
    for x in (12, 102, 192):
        panel(p, x, 255, 86, 12, (LIGHT, BASE, DARK, DEEP))
        p.box(x + 34, 259, 18, 3, INK)
        p.box(x + 34, 259, 18, 1, TOP)
    # Keyboard
    p.box(70, 237, 122, 9, INK)
    p.box(71, 238, 120, 7, LIGHT)
    p.box(71, 238, 120, 1, TOP)
    for row, y in enumerate((240, 242, 244)):
        for k in range(38 if row < 2 else 12):
            p.box(74 + k * 3 + (row % 2) + (0 if row < 2 else 36), y, 2, 1, DARK)
    # Coffee, the other power supply
    p.box(274, 230, 12, 15, INK)
    p.box(275, 231, 10, 13, (232, 236, 240))
    p.box(283, 231, 2, 13, (166, 178, 192))
    p.box(275, 231, 10, 2, (92, 56, 36))
    p.box(277, 236, 5, 4, (236, 66, 58))
    p.box(286, 234, 3, 7, INK)
    p.box(286, 236, 1, 3, (0, 0, 0, 0))
    return p.image


def main():
    sheet = Image.new("RGBA", SHEET, (0, 0, 0, 0))
    for name, (x, y, w, h) in SPOTS.items():
        image = globals()[name]()
        if image.size != (w, h):
            raise SystemExit(f"{name} is {image.size}, but its spot is {(w, h)}")
        if sheet.crop((x, y, x + w, y + h)).getbbox():
            raise SystemExit(f"{name} overlaps another piece")
        sheet.paste(image, (x, y))
    sheet.save(OUT, optimize=True)
    if "--preview" in sys.argv:
        back = Image.new("RGBA", sheet.size, (20, 34, 40, 255))
        back.alpha_composite(sheet)
        back.resize((sheet.width * 2, sheet.height * 2), Image.Resampling.NEAREST).save(sys.argv[sys.argv.index("--preview") + 1])


if __name__ == "__main__":
    main()
