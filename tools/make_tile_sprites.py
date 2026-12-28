"""Draw the platform and spark sprite sheet, assets/sprites/tiles.png.

    python tools/make_tile_sprites.py [--preview out.png]

The sheet is a grid of 32x40 cells. A platform tile is the 24x24 square whose top left is
at (4, 4) in its cell; anything outside that square overhangs. Platforms are one tile high
and any length, so each kind has end pieces and middles that join up in any order.
tile_sprite.zig has to agree with this layout:

    row 0  circuit board: left end, right end, traces x2, resistor, chip, lamp off, lamp on
    row 1  microchip: left end, right end, blank, printed, scuffed
    row 2  capacitors x2
    row 3  background trace: plain, with a via
    row 4  moving platform: left end, right end, middle x2, arrow, jet x2
    row 5  spark x4 (its middle at (16, 26)), broken wire, broken wire lit

Needs Pillow.
"""

import math
import sys
from pathlib import Path

from PIL import Image, ImageDraw

from sprite_kit import INK, Canvas, finish

CELL_W, CELL_H, COLUMNS, ROWS = 32, 40, 8, 6
ORIGIN, TILE = 4, 24
OUT = Path(__file__).resolve().parent.parent / "assets" / "sprites" / "tiles.png"

GOLD, GOLD_LIGHT, GOLD_DARK = (206, 162, 62), (255, 224, 130), (124, 92, 40)
SILVER, SILVER_LIGHT, SILVER_DARK = (164, 178, 190), (232, 242, 248), (92, 104, 118)
MASK_TOP, MASK_LIGHT, MASK, MASK_DARK = (176, 244, 164), (92, 184, 104), (38, 108, 66), (24, 74, 50)
PLASTIC_TOP, PLASTIC_LIGHT, PLASTIC, PLASTIC_DARK = (150, 160, 178), (78, 86, 104), (46, 51, 66), (30, 33, 46)
STEEL_TOP, STEEL_LIGHT, STEEL, STEEL_DARK = (196, 250, 255), (86, 126, 164), (50, 78, 112), (30, 48, 76)
CYAN, CYAN_LIGHT, CYAN_DARK = (84, 220, 255), (224, 255, 255), (30, 112, 158)


class Tile:
    """A cell to draw on, in whole pixels from the tile's top left."""

    def __init__(self):
        self.image = Image.new("RGBA", (CELL_W, CELL_H), (0, 0, 0, 0))
        self.draw = ImageDraw.Draw(self.image)

    def box(self, x, y, w, h, color):
        x, y = x + ORIGIN, y + ORIGIN
        self.draw.rectangle((x, y, x + w - 1, y + h - 1), fill=color)

    def dots(self, points, color):
        for x, y in points:
            self.box(x, y, 1, 1, color)

    def path(self, points, color):
        self.draw.line([(x + ORIGIN, y + ORIGIN) for x, y in points], fill=color)

    def clear(self, points):
        self.dots(points, (0, 0, 0, 0))

    def via(self, x, y):
        self.box(x - 1, y - 1, 4, 4, GOLD)
        self.dots([(x - 1, y - 1), (x + 2, y - 1), (x - 1, y + 2), (x + 2, y + 2)], GOLD_DARK)
        self.box(x, y, 2, 2, INK)
        self.dots([(x, y - 1)], GOLD_LIGHT)

    def slab(self, top, light, base, dark, stripe):
        """Body of a platform: a lit top edge to stand on, and a shaded front."""
        self.box(0, 0, TILE, TILE, base)
        self.box(0, 0, TILE, 1, top)
        self.box(0, 1, TILE, 2, light)
        self.box(0, 3, TILE, 1, INK)
        self.box(0, 18, TILE, 3, dark)
        self.box(0, 21, TILE, 2, stripe)
        self.box(0, 23, TILE, 1, INK)

    def end(self, right):
        """Close off one end with a rounded, inked edge."""
        x, inner = (TILE - 1, TILE - 2) if right else (0, 1)
        self.box(x, 0, 1, TILE, INK)
        self.dots([(inner, 1), (inner, 22)], INK)
        self.clear([(x, 0), (x, 23)])


def board(piece):
    t = Tile()
    t.slab(MASK_TOP, MASK_LIGHT, MASK, MASK_DARK, GOLD_DARK)
    t.dots([(x, 22) for x in range(0, TILE, 2)], GOLD)
    for x in (3, 11, 19):  # solder joints poking out underneath
        t.box(x, 24, 2, 1, SILVER)
        t.dots([(x, 25)], SILVER_DARK)
    if piece in ("left", "right"):
        right = piece == "right"
        t.path([(0, 9), (5, 9)] if right else [(18, 9), (23, 9)], GOLD)
        t.path([(0, 15), (5, 15)] if right else [(18, 15), (23, 15)], GOLD_DARK)
        # Mounting hole
        x = 9 if right else 7
        t.box(x + 1, 7, 6, 10, GOLD)
        t.box(x - 1, 9, 10, 6, GOLD)
        t.box(x, 8, 8, 8, GOLD)
        t.box(x + 1, 7, 6, 1, GOLD_LIGHT)
        t.box(x + 1, 16, 6, 1, GOLD_DARK)
        t.box(x + 2, 9, 4, 6, INK)
        t.box(x + 1, 10, 6, 4, INK)
        t.end(right)
        return t.image
    # Every middle carries the same two traces in and out, so they line up.
    if piece == "traces":
        t.path([(0, 9), (7, 9), (11, 13), (16, 13), (20, 9), (23, 9)], GOLD)
        t.path([(0, 15), (4, 15), (6, 17), (23 - 5, 17), (20, 15), (23, 15)], GOLD_DARK)
        t.via(12, 7)
    else:
        t.path([(0, 9), (23, 9)], GOLD)
        t.path([(0, 15), (23, 15)], GOLD_DARK)
    if piece == "vias":
        t.via(5, 8)
        t.via(16, 14)
        t.path([(6, 11), (10, 15)], GOLD)
    elif piece == "resistor":
        t.box(4, 6, 16, 9, INK)
        t.box(5, 7, 3, 7, SILVER)
        t.box(16, 7, 3, 7, SILVER)
        t.box(5, 7, 3, 1, SILVER_LIGHT)
        t.box(16, 7, 3, 1, SILVER_LIGHT)
        t.box(8, 7, 8, 7, (196, 150, 98))
        t.box(8, 7, 8, 1, (240, 206, 150))
        for x, color in ((9, (170, 48, 44)), (11, (60, 44, 120)), (14, GOLD_LIGHT)):
            t.box(x, 7, 1, 7, color)
    elif piece == "chip":
        for x in (6, 9, 12, 15):
            t.box(x, 5, 2, 13, SILVER)
            t.box(x, 5, 1, 13, SILVER_LIGHT)
        t.box(4, 7, 16, 9, INK)
        t.box(5, 8, 14, 7, PLASTIC)
        t.box(5, 8, 14, 1, PLASTIC_LIGHT)
        t.dots([(6, 13)], SILVER_LIGHT)
        t.box(9, 11, 7, 1, SILVER_DARK)
        t.box(9, 13, 4, 1, SILVER_DARK)
    elif piece.startswith("lamp"):
        on = piece == "lamp on"
        t.box(8, 5, 8, 11, INK)
        t.box(9, 6, 6, 9, (122, 255, 176) if on else (26, 92, 62))
        t.box(10, 7, 3, 3, (240, 255, 244) if on else (74, 152, 108))
        t.box(9, 13, 6, 2, (46, 190, 110) if on else (18, 62, 46))
        if on:
            for x, y in ((6, 7), (6, 12), (17, 7), (17, 12), (11, 17)):
                t.box(x, y, 1 if x != 11 else 2, 2 if x != 11 else 1, (122, 255, 176, 150))
    return t.image


def microchip(piece):
    t = Tile()
    # Legs first: out of the bottom of the package, down to the solder
    for x in (2, 10, 18):
        t.box(x, 15, 5, 7, INK)
        t.box(x + 1, 16, 3, 5, SILVER)
        t.box(x + 1, 16, 1, 5, SILVER_LIGHT)
        t.box(x, 21, 5, 2, SILVER_DARK)
        t.box(x, 21, 5, 1, SILVER)
        t.box(x, 23, 5, 1, INK)
    t.box(0, 0, TILE, 17, PLASTIC)
    t.box(0, 0, TILE, 1, PLASTIC_TOP)
    t.box(0, 1, TILE, 2, PLASTIC_LIGHT)
    t.box(0, 3, TILE, 1, INK)
    t.box(0, 13, TILE, 3, PLASTIC_DARK)
    t.box(0, 16, TILE, 1, INK)
    if piece in ("left", "right"):
        x = TILE - 1 if piece == "right" else 0
        t.box(x, 0, 1, 17, INK)
        t.clear([(x, 0)])
        if piece == "left":  # pin 1 mark and the notch
            t.box(1, 7, 3, 4, INK)
            t.box(8, 7, 4, 4, INK)
            t.box(9, 8, 2, 2, PLASTIC_TOP)
        else:
            t.box(20, 7, 3, 4, INK)
    elif piece == "printed":
        for x, columns in ((3, "111 101 111"), (9, "101 111 101"), (15, "111 110 111")):
            for i, row in enumerate(columns.split()):
                t.dots([(x + j, 6 + i * 2 + k) for j, bit in enumerate(row) if bit == "1" for k in (0,)], (190, 200, 214))
        t.box(20, 6, 1, 5, (190, 200, 214))
        t.box(3, 12, 14, 1, SILVER_DARK)
    elif piece == "scuffed":
        t.path([(5, 11), (10, 6)], PLASTIC_LIGHT)
        t.path([(8, 11), (13, 6)], PLASTIC_LIGHT)
        t.box(16, 6, 4, 4, PLASTIC_DARK)
        t.dots([(16, 6), (17, 6), (16, 7)], PLASTIC_LIGHT)
    return t.image


def capacitor(stripe):
    t = Tile()
    for x in (6, 16):
        t.box(x, 21, 2, 6, SILVER)
        t.box(x + 1, 21, 1, 6, SILVER_DARK)
    t.box(0, 0, TILE, 23, INK)
    # A round can: shade each column by where it sits on the curve
    for x in range(1, TILE - 1):
        k = (x - 7) / 15
        light = max(0.0, 1 - abs(k) * 1.25) if x > 6 else 0.62 + 0.38 * (x - 1) / 5
        mix = lambda dark, lit: tuple(round(a + (b - a) * round(light * 4) / 4) for a, b in zip(dark, lit))
        t.box(x, 4, 1, 16, mix((30, 34, 104), (96, 122, 240)))
        t.box(x, 1, 1, 3, mix(SILVER_DARK, SILVER_LIGHT))
        t.box(x, 20, 1, 2, mix((20, 22, 60), (56, 66, 150)))
    t.box(0, 0, TILE, 1, SILVER_LIGHT)
    t.box(1, 4, 22, 1, INK)
    t.clear([(0, 0), (23, 0), (0, 22), (23, 22)])
    if stripe:  # the negative side
        t.box(14, 5, 5, 15, (196, 210, 240))
        for y in (7, 12, 17):
            t.box(15, y, 3, 1, (48, 56, 140))
    else:
        t.box(9, 8, 6, 1, (206, 218, 250))
        t.box(9, 10, 4, 1, (166, 182, 236))
        t.dots([(4, 6), (4, 7), (4, 8), (4, 11)], (190, 206, 255))
    return t.image


def trace(via):
    """Decoration, not a platform: kept flat, thin and dim so nobody jumps for it."""
    t = Tile()
    t.box(0, 9, TILE, 6, (78, 60, 34))
    t.box(0, 10, TILE, 4, (142, 112, 48))
    t.box(0, 10, TILE, 1, (184, 150, 72))
    if via:
        t.box(8, 7, 8, 10, (78, 60, 34))
        t.box(7, 8, 10, 8, (78, 60, 34))
        t.box(8, 8, 8, 8, (142, 112, 48))
        t.box(9, 8, 6, 1, (184, 150, 72))
        t.box(10, 10, 4, 4, (24, 24, 28))
    return t.image


def hover(piece):
    t = Tile()
    t.slab(STEEL_TOP, CYAN, STEEL, STEEL_DARK, CYAN_DARK)
    t.box(0, 4, TILE, 1, STEEL_LIGHT)
    if piece in ("left", "right"):
        right = piece == "right"
        for i in range(3):  # hazard stripes
            x = 5 + i * 5
            for k in range(8):
                t.box(x + (k // 2 if right else 3 - k // 2), 8 + k, 3, 1, GOLD_LIGHT if k < 2 else GOLD)
        # Engine housing underneath
        x = 6
        t.box(x, 23, 12, 4, INK)
        t.box(x + 1, 23, 10, 3, STEEL_LIGHT)
        t.box(x + 1, 25, 10, 1, STEEL_DARK)
        t.end(right)
    else:
        t.box(0, 7, 1, 11, STEEL_DARK)
        t.box(1, 7, 1, 11, STEEL_LIGHT)
        t.dots([(3, 8), (3, 16), (21, 8), (21, 16)], STEEL_TOP)
        if piece == "grille":
            for y in (8, 11, 14):
                t.box(6, y, 13, 2, INK)
                t.box(6, y + 1, 13, 1, STEEL_LIGHT)
    return t.image


def arrow():
    t = Tile()
    for i in range(6):
        t.box(7 + i, 5 + i, 4, 1, CYAN_LIGHT if i > 3 else CYAN)
        t.box(7 + i, 16 - i, 4, 1, CYAN_LIGHT if i > 3 else CYAN)
    return t.image


def jet(length):
    t = Tile()
    for i in range(length):
        half = round(4 * (1 - i / length))
        t.box(12 - half - 1, 27 + i, half * 2 + 2, 1, CYAN + (round(150 * (1 - i / length)),))
        if half > 1:
            t.box(12 - half + 1, 27 + i, half * 2 - 2, 1, CYAN_LIGHT + (230,))
    return t.image


HOT = [(255, 255, 236), (255, 236, 130), (255, 184, 40), (255, 112, 20), (196, 48, 16)]


def spark(i):
    """A blob of molten electricity: white hot in front, a tail behind, arcs crawling over it."""
    middle, y = 16.0, 26.0
    c = Canvas(CELL_W, CELL_H)
    sway = (0.8, -0.9, 0.9, -0.7)[i]
    tail = [(middle, y - 2), (middle + sway, y - 8), (middle - sway * 0.8, y - 13), (middle + sway, y - 17 - i % 2 * 2)]
    for spread, colour in ((3.6, HOT[3]), (2.5, HOT[2]), (1.3, HOT[1])):
        for k in range(3):
            c.taper(tail[k], tail[k + 1], spread * (1 - k / 3), max(0.35, spread * (1 - (k + 1) / 3)), colour)
    c.disc((middle, y), 5.0, HOT[3])
    c.disc((middle, y + 0.3), 4.0, HOT[2])
    c.disc((middle, y + 0.8), 2.9, HOT[1])
    c.disc((middle, y + 1.2), 1.9, HOT[0])
    for k in range(3):  # arcs
        a = math.radians(i * 47 + k * 120 + 15)
        p = [(middle + math.cos(a + bend) * r, y + math.sin(a + bend) * r) for r, bend in ((4, 0), (6.4, 0.38), (8.4, 0.05))]
        for q, r in zip(p, p[1:]):
            c.taper(q, r, 0.6, 0.45, HOT[1])
    art = finish(c, HOT, HOT[4])
    glow = Image.new("RGBA", art.size, (0, 0, 0, 0))
    draw = ImageDraw.Draw(glow)
    for r, alpha in ((11 + i % 2, 36), (8, 74)):
        draw.ellipse((middle - r, y - r, middle + r - 1, y + r - 1), fill=(255, 120, 20, alpha))
    glow.alpha_composite(art)
    return glow


def wire(lit):
    """A snapped cable hanging out of the platform above, where sparks fall from. The tile's
    square is the platform; the frayed end is 12 pixels under it."""
    t = Tile()
    t.box(8, 24, 8, 2, INK)
    t.box(9, 24, 6, 1, SILVER_DARK)
    t.box(10, 26, 4, 5, INK)
    t.box(11, 25, 2, 6, (206, 52, 48))
    t.box(11, 25, 1, 5, (255, 128, 104))
    copper = HOT[0] if lit else GOLD
    t.path([(11, 31), (9, 33)], copper)
    t.path([(11, 31), (11, 34)], copper)
    t.path([(12, 31), (14, 33)], copper)
    if lit:
        glow = Tile()
        for r, alpha in ((7, 40), (5, 80)):
            x, y = 12 + ORIGIN, 28 + ORIGIN
            glow.draw.ellipse((x - r, y - r, x + r - 1, y + r - 1), fill=HOT[2] + (alpha,))
        glow.image.alpha_composite(t.image)
        glow.dots([(7, 30), (16, 29), (8, 27), (15, 33), (7, 33)], HOT[1])
        return glow.image
    return t.image


def sheet_rows():
    yield [board(p) for p in ("left", "right", "traces", "vias", "resistor", "chip", "lamp off", "lamp on")]
    yield [microchip(p) for p in ("left", "right", "blank", "printed", "scuffed")]
    yield [capacitor(False), capacitor(True)]
    yield [trace(False), trace(True)]
    yield [hover(p) for p in ("left", "right", "panel", "grille")] + [arrow(), jet(6), jet(9)]
    yield [spark(i) for i in range(4)] + [wire(False), wire(True)]


def main():
    sheet = Image.new("RGBA", (CELL_W * COLUMNS, CELL_H * ROWS), (0, 0, 0, 0))
    for row, cells in enumerate(sheet_rows()):
        for col, cell in enumerate(cells):
            sheet.paste(cell, (col * CELL_W, row * CELL_H))
    sheet.save(OUT, optimize=True)
    if "--preview" in sys.argv:
        back = Image.new("RGBA", sheet.size, (20, 34, 40, 255))
        back.alpha_composite(sheet)
        back.resize((sheet.width * 6, sheet.height * 6), Image.Resampling.NEAREST).save(sys.argv[sys.argv.index("--preview") + 1])


if __name__ == "__main__":
    main()
