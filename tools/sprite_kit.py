"""Drawing tools shared by the sprite sheet scripts: shapes at 8x size, shrunk to flat,
outlined pixel art. Coordinates are in final pixels, y down. Needs Pillow."""

import math

from PIL import Image, ImageChops, ImageDraw

SS = 8  # supersampling
INK = (7, 14, 32)


def direction(degrees):
    """Unit vector for a limb: 0 hangs straight down, positive swings forward."""
    a = math.radians(degrees)
    return math.sin(a), math.cos(a)


def along(p, degrees, length):
    dx, dy = direction(degrees)
    return p[0] + dx * length, p[1] + dy * length


class Canvas:
    def __init__(self, width, height):
        self.size = (width, height)
        self.image = Image.new("RGBA", (width * SS, height * SS), (0, 0, 0, 0))
        self.draw = ImageDraw.Draw(self.image)

    def poly(self, points, color):
        self.draw.polygon([(x * SS, y * SS) for x, y in points], fill=color)

    def disc(self, p, r, color):
        x, y = p
        self.draw.ellipse([(x - r) * SS, (y - r) * SS, (x + r) * SS, (y + r) * SS], fill=color)

    def taper(self, a, b, ra, rb, color):
        self.disc(a, ra, color)
        self.disc(b, rb, color)
        d = math.dist(a, b) or 1
        nx, ny = (b[1] - a[1]) / d, -(b[0] - a[0]) / d
        self.poly([(a[0] + nx * ra, a[1] + ny * ra), (b[0] + nx * rb, b[1] + ny * rb),
                   (b[0] - nx * rb, b[1] - ny * rb), (a[0] - nx * ra, a[1] - ny * ra)], color)

    def limb(self, a, b, ra, rb, material):
        """A rounded segment, inked around the edge and lit from the upper front."""
        shadow, base, light = material
        self.taper(a, b, ra + 0.9, rb + 0.9, INK)
        self.taper(a, b, ra, rb, shadow)
        self.taper((a[0] + 0.7, a[1] - 0.4), (b[0] + 0.7, b[1] - 0.4), ra * 0.74, rb * 0.74, base)
        self.taper((a[0] + ra * 0.45, a[1] - 0.3), (b[0] + rb * 0.45, b[1] - 0.8), ra * 0.26, rb * 0.24, light)

    def ball(self, p, r, material):
        shadow, base, light = material
        self.disc(p, r + 0.9, INK)
        self.disc(p, r, shadow)
        self.disc((p[0] + r * 0.14, p[1] - r * 0.16), r * 0.8, base)
        self.disc((p[0] + r * 0.32, p[1] - r * 0.4), r * 0.38, light)


def frame_at(origin, lean):
    """Map (forward, up) offsets from `origin` to the canvas, tilted by `lean`."""
    s, c = math.sin(math.radians(lean)), math.cos(math.radians(lean))
    return lambda f, u: (origin[0] + f * c + u * s, origin[1] + f * s - u * c)


def finish(canvas, palette, rim):
    """Shrink to pixel size with hard edges and flat colors, then outline."""
    small = canvas.image.resize(canvas.size, Image.Resampling.BOX)
    solid = small.getchannel("A").point(lambda a: 255 if a >= 120 else 0)
    flat = Image.new("RGB", small.size)
    src, dst = small.load(), flat.load()
    for y in range(small.height):
        for x in range(small.width):
            r, g, b, a = src[x, y]
            if a:
                dst[x, y] = min(palette, key=lambda p: 3 * (p[0] - r) ** 2 + 4 * (p[1] - g) ** 2 + 2 * (p[2] - b) ** 2)
    # A thin light rim outside the ink keeps the figure readable on the dark boards.
    cross = Image.new("L", solid.size)
    for dx, dy in ((0, 0), (1, 0), (-1, 0), (0, 1), (0, -1)):
        shifted = Image.new("L", solid.size)
        shifted.paste(solid, (dx, dy))
        cross = ImageChops.lighter(cross, shifted)
    out = Image.new("RGBA", small.size, rim + (0,))
    out.paste(rim + (190,), mask=ImageChops.subtract(cross, solid))
    out.paste(flat, mask=solid)
    return out


class Pixels:
    """A transparent cell drawn on in whole pixels, measured from (left, top) within it."""

    def __init__(self, width, height, left, top):
        self.left, self.top = left, top
        self.image = Image.new("RGBA", (width, height), (0, 0, 0, 0))
        self.draw = ImageDraw.Draw(self.image)

    def box(self, x, y, w, h, color):
        x, y = x + self.left, y + self.top
        self.draw.rectangle((x, y, x + w - 1, y + h - 1), fill=color)

    def dots(self, points, color):
        for x, y in points:
            self.box(x, y, 1, 1, color)

    def path(self, points, color):
        self.draw.line([(x + self.left, y + self.top) for x, y in points], fill=color)

    def clear(self, points):
        self.dots(points, (0, 0, 0, 0))
