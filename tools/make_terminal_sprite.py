"""Draw the terminal PM submits his PR at, assets/sprites/terminal.png.

    python tools/make_terminal_sprite.py [--preview out.png]

A row of 64x60 frames. The terminal stands on 48x48 pixels (2x2 tiles) whose top left is at
(8, 8) in each frame. terminal_sprite.zig has to agree with this layout:

    frames 0-1  locked, its warning light on and off
    frames 2-5  unlocked, code typing itself out beside a bobbing "submit" arrow

Needs Pillow.
"""

import sys
from pathlib import Path

from PIL import Image

from sprite_kit import INK, Pixels

WIDTH, HEIGHT, ORIGIN = 64, 60, 8
OUT = Path(__file__).resolve().parent.parent / "assets" / "sprites" / "terminal.png"

CASE_TOP, CASE_LIGHT, CASE, CASE_DARK, CASE_DEEP = (
    (214, 228, 238), (150, 172, 190), (104, 126, 148), (66, 84, 106), (40, 54, 74))
GREEN, GREEN_LIGHT, GREEN_DARK, GREEN_DEEP = (74, 226, 122), (214, 255, 220), (30, 118, 70), (8, 44, 30)
RED, RED_LIGHT, RED_DARK = (236, 66, 58), (255, 168, 150), (104, 30, 36)
IDLE, IDLE_LINE = (24, 32, 44), (30, 40, 54)
CYAN = (112, 236, 255)

# Lines of code on the unlocked screen: (indent, then word lengths).
CODE = [(0, 3, 5), (2, 6, 3), (2, 4, 4), (0, 5, 2)]


def casing(p):
    # Monitor: a deep CRT box, lit from the upper left
    p.box(3, 0, 42, 31, INK)
    p.clear([(3, 0), (44, 0), (3, 30), (44, 30)])
    p.box(4, 1, 40, 29, CASE)
    p.box(4, 1, 40, 1, CASE_TOP)
    p.box(4, 2, 1, 27, CASE_LIGHT)
    p.box(5, 2, 38, 1, CASE_LIGHT)
    p.box(41, 3, 3, 26, CASE_DARK)
    p.box(4, 29, 40, 1, CASE_DEEP)
    p.box(7, 4, 33, 21, INK)
    p.box(8, 25, 32, 1, CASE_LIGHT)
    # Vents and knobs under the screen
    for x in (8, 11, 14, 17):
        p.box(x, 27, 2, 2, CASE_DEEP)
    p.box(29, 27, 3, 2, CASE_DEEP)
    p.box(29, 27, 2, 1, CASE_TOP)
    # Neck
    p.box(15, 31, 18, 3, INK)
    p.box(16, 31, 16, 2, CASE_DARK)
    # Desk: a slab over a cabinet with a drive in it
    p.box(3, 41, 42, 7, INK)
    p.box(4, 41, 40, 6, CASE_DEEP)
    p.box(4, 41, 13, 6, CASE_DARK)
    p.box(4, 41, 1, 6, CASE)
    p.box(31, 41, 13, 6, CASE_DARK)
    p.box(43, 41, 1, 6, CASE_DEEP)
    p.box(6, 43, 9, 2, INK)
    p.box(7, 43, 5, 1, CASE_LIGHT)
    for y in (42, 44):
        p.box(33, y, 9, 1, INK)
    # Keyboard, tilted toward us: each row a little wider than the one behind
    for i in range(7):
        inset = 3 - i // 2
        p.box(inset - 1, 34 + i, 50 - 2 * inset, 1, INK)
        p.box(inset, 34 + i, 48 - 2 * inset, 1, CASE_TOP if i == 0 else CASE_LIGHT if i < 5 else CASE_DARK)


def keys(p, color, light):
    for row, (y, start, count) in enumerate(((35, 5, 13), (37, 4, 13), (39, 9, 9))):
        for i in range(count):
            p.box(start + i * 3 + row % 2, y, 2, 1, light if (i * 5 + row * 3) % 7 == 0 else color)


def light(p, color, shine):
    p.box(34, 26, 5, 4, INK)
    p.box(35, 27, 3, 2, color)
    p.box(35, 27, 1, 1, shine)


def screen(p, color, line, corner):
    p.box(8, 5, 31, 19, color)
    for y in range(6, 24, 2):
        p.box(8, y, 31, 1, line)
    for x, y in ((8, 5), (38, 5), (8, 23), (38, 23)):
        p.dots([(x, y)], INK)
    # Reflection on the curved glass
    p.path([(10, 9), (10, 7), (14, 7)], corner)


def locked(lamp):
    p = Pixels(WIDTH, HEIGHT, ORIGIN, ORIGIN)
    casing(p)
    screen(p, IDLE, IDLE_LINE, CASE_DARK)
    # Padlock
    p.box(20, 7, 7, 7, RED)
    p.box(21, 7, 5, 1, RED_LIGHT)
    p.box(22, 9, 3, 5, IDLE)
    p.dots([(20, 7), (26, 7)], IDLE)
    p.box(18, 13, 11, 8, RED)
    p.box(18, 13, 11, 1, RED_LIGHT)
    p.box(18, 20, 11, 1, RED_DARK)
    p.box(23, 15, 1, 4, INK)
    p.box(22, 15, 3, 2, INK)
    keys(p, CASE_DARK, CASE)
    light(p, RED if lamp else RED_DARK, RED_LIGHT if lamp else RED)
    return p.image


def unlocked(frame):
    p = Pixels(WIDTH, HEIGHT, ORIGIN, ORIGIN)
    casing(p)
    screen(p, GREEN_DEEP, (10, 56, 36), GREEN_DARK)
    for row in range(frame + 1):
        indent, *words = CODE[row]
        x, y = 11 + indent, 9 + row * 3 + row // 2
        for i, length in enumerate(words):
            p.box(x, y, length, 2, GREEN if i or row % 2 else CYAN)
            x += length + 1
        if row == frame:
            p.box(x, y - 1, 2, 3, GREEN_LIGHT)
    # Submit arrow
    y = 7 + (0, 1, 2, 1)[frame]
    for i in range(5):
        p.box(32 - i, y + i, 1 + 2 * i, 1, GREEN_LIGHT if i < 2 else GREEN)
    p.box(31, y + 5, 3, 6, GREEN)
    p.box(28, 21, 9, 1, GREEN)
    keys(p, GREEN_DARK, GREEN_LIGHT if frame % 2 else GREEN)
    light(p, GREEN, GREEN_LIGHT)
    return p.image


def main():
    frames = [locked(True), locked(False)] + [unlocked(i) for i in range(4)]
    sheet = Image.new("RGBA", (WIDTH * len(frames), HEIGHT), (0, 0, 0, 0))
    for i, frame in enumerate(frames):
        sheet.paste(frame, (i * WIDTH, 0))
    sheet.save(OUT, optimize=True)
    if "--preview" in sys.argv:
        back = Image.new("RGBA", sheet.size, (20, 34, 40, 255))
        back.alpha_composite(sheet)
        back.resize((sheet.width * 5, sheet.height * 5), Image.Resampling.NEAREST).save(sys.argv[sys.argv.index("--preview") + 1])


if __name__ == "__main__":
    main()
