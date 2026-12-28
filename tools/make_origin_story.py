#!/usr/bin/env python3
"""Draw the six origin story panels, assets/images/PM_OriginStory1..6.png.

The panels are vector cartoons, written as SVG on an 800x440 canvas and rendered
at 2x by a headless Chrome or Edge, so they stay crisp when the game window is
enlarged (see src/story.zig).

Run from the repo root:  python tools/make_origin_story.py
Needs Pillow, and Chrome or Edge (set BROWSER to point at another Chromium).
"""

import json
import math
import os
import random
import shutil
import subprocess
import sys
import tempfile

from PIL import Image

W, H, SCALE = 800, 440, 2
OUT = "assets/images/PM_OriginStory{}.png"
BROWSERS = (
    r"C:\Program Files\Google\Chrome\Application\chrome.exe",
    r"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe",
    "google-chrome",
    "chromium",
)

with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "origin_hands.json"), encoding="utf-8") as f:
    HANDS = json.load(f)

INK = "#14122a"  # outlines
SKIN, SKIN_SHADE = "#e8ab86", "#c17f63"
HAIR, HAIR_LIGHT = "#3f2718", "#6a452a"
HOODIE, HOODIE_SHADE, HOODIE_LIGHT = "#b9512f", "#873622", "#d66f45"
JEANS, JEANS_SHADE = "#435484", "#2f3b62"
SUIT, SUIT_SHADE, SUIT_LIGHT = "#1c4f88", "#113259", "#3a80c4"
CYAN, GREEN, RED = "#5af0ff", "#5dff9b", "#ff5d5d"

DEFS = f"""
<filter id="blur4" x="-50%" y="-50%" width="200%" height="200%"><feGaussianBlur stdDeviation="4"/></filter>
<filter id="blur10" x="-50%" y="-50%" width="200%" height="200%"><feGaussianBlur stdDeviation="10"/></filter>
<filter id="blur24" x="-80%" y="-80%" width="260%" height="260%"><feGaussianBlur stdDeviation="24"/></filter>
<linearGradient id="wall" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#262450"/><stop offset="1" stop-color="#43345f"/></linearGradient>
<linearGradient id="sky" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#0b1038"/><stop offset="1" stop-color="#2c2f6e"/></linearGradient>
<linearGradient id="wood" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#a96b48"/><stop offset="1" stop-color="#7d4a37"/></linearGradient>
<linearGradient id="crt" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#d9ceb6"/><stop offset="1" stop-color="#a0947f"/></linearGradient>
<linearGradient id="suit" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="{SUIT_LIGHT}"/><stop offset=".45" stop-color="{SUIT}"/><stop offset="1" stop-color="{SUIT_SHADE}"/></linearGradient>
<radialGradient id="gGreen"><stop offset="0" stop-color="#5dff9b" stop-opacity=".75"/><stop offset=".5" stop-color="#2fc77a" stop-opacity=".25"/><stop offset="1" stop-color="#2fc77a" stop-opacity="0"/></radialGradient>
<radialGradient id="gCyan"><stop offset="0" stop-color="#a5fbff" stop-opacity=".9"/><stop offset=".45" stop-color="#36b9ec" stop-opacity=".35"/><stop offset="1" stop-color="#2a7fe0" stop-opacity="0"/></radialGradient>
<radialGradient id="gRed"><stop offset="0" stop-color="#ff5d5d" stop-opacity=".6"/><stop offset="1" stop-color="#ff3a4a" stop-opacity="0"/></radialGradient>
<radialGradient id="gWarm"><stop offset="0" stop-color="#ffd58a" stop-opacity=".6"/><stop offset="1" stop-color="#ffb05a" stop-opacity="0"/></radialGradient>
<radialGradient id="vignette" cx=".5" cy=".5" r=".75"><stop offset=".55" stop-color="#05040f" stop-opacity="0"/><stop offset="1" stop-color="#05040f" stop-opacity=".7"/></radialGradient>
"""


# --- Building blocks --------------------------------------------------------


def group(body, transform="", extra=""):
    return f'<g transform="{transform}" {extra}>{body}</g>'


def path(d, fill="none", stroke="none", width=0, extra=""):
    return (f'<path d="{d}" fill="{fill}" stroke="{stroke}" stroke-width="{width}" '
            f'stroke-linecap="round" stroke-linejoin="round" {extra}/>')


def rect(x, y, w, h, fill, r=0, extra=""):
    return f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{r}" fill="{fill}" {extra}/>'


def oval(x, y, rx, ry, fill, extra=""):
    return f'<ellipse cx="{x}" cy="{y}" rx="{rx}" ry="{ry}" fill="{fill}" {extra}/>'


def glow(x, y, rx, ry, kind, opacity=1.0):
    return oval(x, y, rx, ry, f"url(#{kind})", f'opacity="{opacity}" style="mix-blend-mode:screen"')


def text(x, y, s, size, fill, extra=""):
    return (f'<text x="{x}" y="{y}" font-size="{size}" fill="{fill}" xml:space="preserve" '
            f'font-family="Consolas, Menlo, monospace" font-weight="bold" {extra}>{s}</text>')


def limb(d, width, fill, shade=None, ink=3):
    """A rounded arm or leg along a path, outlined, with a shaded lower side."""
    out = path(d, stroke=INK, width=width + ink * 2) + path(d, stroke=shade or fill, width=width)
    if shade:
        out += group(path(d, stroke=fill, width=width * 0.72), f"translate({-width * 0.1},{-width * 0.1})")
    return out


def hand(name, x, y, scale, ink=2.0, flip=False, colors=(SKIN, SKIN_SHADE, "#8a4f3e")):
    """One of the hands in origin_hands.json, with its wrist at (x, y).

    scale is units per millimetre (a hand is ~190 mm long). Draw the sleeve after
    the hand, so that it covers the end of the wrist.
    """
    art = HANDS[name]
    fill, shade, line = colors
    uid = f"hand-{name}-{x}-{y}".replace(".", "_")
    o = f'<clipPath id="{uid}"><path d="{art["outline"]}" clip-rule="evenodd"/></clipPath>'
    o += path(art["outline"], stroke=INK, width=round(ink * 2 / scale, 2))
    o += path(art["outline"], fill, extra='fill-rule="evenodd"')
    o += path(art["shade"], shade, extra=f'fill-rule="evenodd" opacity=".6" clip-path="url(#{uid})"')
    o += path(art["lines"], stroke=line, width=round(ink * 0.55 / scale, 2))
    return group(o, f"translate({x},{y}) scale({-scale if flip else scale},{scale})")


def cuff(x, y, half, angle=0, width=7, ink=3):
    """The ribbed end of a hoodie sleeve; angle 0 is a sleeve pointing right."""
    return group(limb(f"M0,{-half} L0,{half}", width, HOODIE_LIGHT, ink=ink), f"translate({x},{y}) rotate({angle})")


# --- PM ---------------------------------------------------------------------

FACE = "M-42,-80 C-44,-52 -42,-32 -31,-17 C-22,-5 -12,0 0,0 C12,0 22,-5 31,-17 C42,-32 44,-52 42,-80 C40,-116 -40,-116 -42,-80Z"


def front_head(mood, uid, lights=""):
    """PM's head from the front. The chin is at the origin; it is ~140 tall.

    mood: tired, asleep, worried or bold. lights is drawn clipped to the face.
    """
    o = f'<clipPath id="face{uid}"><path d="{FACE}"/></clipPath>'
    for s in (-1, 1):
        o += oval(44 * s, -58, 8, 13, SKIN_SHADE, f'stroke="{INK}" stroke-width="2.5"')
        o += path(f"M{45 * s},-66 q{4 * s},7 0,14", stroke="#8f5643", width=2)
    o += path(FACE, SKIN)

    inside = path("M44,-100 C34,-60 38,-30 0,2 L60,2 L60,-100Z", SKIN_SHADE, extra='opacity=".45"')
    inside += path("M-46,-88 L46,-88 L46,-96 L-46,-110Z", SKIN_SHADE, extra='opacity=".6"')
    if mood in ("tired", "asleep", "worried"):
        # Five o'clock shadow: a soft tone, then individual stubble.
        beard = ("M-46,-52 C-36,-46 -32,-36 -24,-31 C-14,-37 14,-37 24,-31 C32,-36 36,-46 46,-52 "
                 "L46,6 L-46,6Z M-12,-23 C-6,-15 6,-15 12,-23 C6,-26 -6,-26 -12,-23Z")
        inside += (f'<clipPath id="beard{uid}"><path d="{beard}" clip-rule="evenodd"/></clipPath>')
        inside += path(beard, "#4b3540", extra='fill-rule="evenodd" opacity=".34" filter="url(#blur1)"')
        rng = random.Random(5)
        dots = ""
        for _ in range(430):
            x, y = rng.uniform(-43, 43), rng.uniform(-50, 0)
            dots += f"M{x:.1f},{y:.1f}l{rng.uniform(-.5, .5):.1f},{rng.uniform(1, 1.9):.1f}"
        inside += group(path(dots, stroke="#38262a", width=0.75, extra='opacity=".62"'),
                        extra=f'clip-path="url(#beard{uid})"')

    for s in (-1, 1):
        x = 18.5 * s
        if mood == "asleep":
            inside += path(f"M{x - 10},-59 q10,7 20,0", stroke=INK, width=3)
            inside += path(f"M{x - 8},-50 q8,5 16,0", stroke="#9d6480", width=2, extra='opacity=".7"')
            continue
        h = 8.5 if mood == "worried" else 7
        eye = f"M{x - 11.5},-59 Q{x},{-59 - h * 1.7} {x + 11.5},-59 Q{x},{-59 + h * 1.6} {x - 11.5},-59Z"
        inside += f'<clipPath id="eye{uid}{s}"><path d="{eye}"/></clipPath>'
        if mood == "tired":  # bags under the eyes
            inside += path(f"M{x - 13},-56 Q{x},-34 {x + 13},-56 Q{x},-47 {x - 13},-56Z", "#7d4a72",
                           extra='opacity=".5"')
            inside += path(f"M{x - 10},-47 q10,7 20,-1", stroke="#8a5068", width=1.6)
        ball = path(eye, "#f7e4e0" if mood == "tired" else "#fbfaff")
        look = 0 if mood != "worried" else 2
        ball += oval(x + look, -59, 5.6, 5.9, "#2f9fb0") + oval(x + look, -59, 2.7, 2.9, INK)
        ball += oval(x + look - 2, -61.2, 1.6, 1.6, "#fff")
        if mood == "tired":
            for a, b in ((-10, -3), (9, -2), (-9, 1)):
                ball += path(f"M{x + a},{-58 + b} l{-a * .42},1", stroke="#d9707a", width=0.7)
            ball += path(f"M{x - 14},-74 h28 v14.5 q-14,-3.5 -28,0Z", "#cf8f74")  # heavy lids
        inside += group(ball, extra=f'clip-path="url(#eye{uid}{s})"')
        if mood == "tired":
            inside += path(f"M{x - 11.5},-59 q11.5,-3 23,0", stroke=INK, width=3)
            inside += path(f"M{x - 9},-67 q9,-3 18,0", stroke="#a5654f", width=1.5)
        else:
            inside += path(f"M{x - 12},-59 Q{x},{-59 - h * 1.8} {x + 12},-59", stroke=INK, width=3)

    # Brows, nose, mouth
    for s in (-1, 1):
        inner, outer = {"tired": (-78, -73), "asleep": (-72, -71), "worried": (-84, -77), "bold": (-70, -79)}[mood]
        o_y = (inner + outer) / 2 - 4
        inside += path(f"M{7 * s},{inner} Q{19 * s},{o_y} {31 * s},{outer}", stroke=HAIR, width=5.5)
    inside += path("M-1,-54 C-3,-46 -8,-41 -6,-37 C-3,-34 4,-34 6,-37", stroke="#9b5b48", width=2.5)
    mouths = {
        "tired": "M-11,-19 Q0,-24 12,-18",
        "asleep": "M-8,-20 Q0,-15 9,-21",
        "worried": "M-9,-19 Q0,-23 9,-19",
        "bold": "M-12,-20 Q2,-15 14,-23",
    }
    inside += path(mouths[mood], stroke="#6d3230", width=3)
    if mood != "asleep":
        inside += path("M-6,-11 q6,3 12,0", stroke=SKIN_SHADE, width=2)
    o += group(inside + lights, extra=f'clip-path="url(#face{uid})"')
    o += path(FACE, stroke=INK, width=3)

    # Hair, messier once the night wears on
    o += path("M-46,-62 C-56,-100 -46,-134 -10,-138 C32,-144 58,-112 46,-62 L41,-70 C42,-84 39,-91 34,-97 "
              "C20,-90 2,-92 -12,-103 C-20,-96 -34,-94 -39,-72Z", HAIR, INK, 3)
    o += path("M-34,-112 C-26,-126 -8,-130 6,-128 M-6,-112 C6,-103 22,-102 34,-106 M22,-126 C32,-122 38,-114 41,-104",
              stroke=HAIR_LIGHT, width=4)
    if mood in ("tired", "asleep", "worried"):
        o += path("M-30,-129 q-12,-3 -19,5 q10,-1 13,7Z M-4,-138 q10,-9 23,-6 q-9,3 -9,9Z M10,-137 q14,-6 25,1 q-10,1 -12,8Z",
                  HAIR, INK, 2.5)
        o += path("M-12,-103 q-4,12 -12,17 q14,-2 19,-14Z", HAIR, INK, 2)
    return o


def hero_head():
    """The hero's head turned a little to our right, eyes on something low down there.

    The same proportions, scale and origin as front_head.
    """
    face = ("M-40,-84 C-41,-60 -40,-44 -34,-28 C-27,-14 -9,1 6,1 C20,1 30,-5 34,-17 C38,-30 41,-42 41,-54 "
            "C42,-66 43,-76 42,-86 C40,-116 -38,-116 -40,-84Z")
    o = path(face, SKIN)
    inside = path("M-44,-52 C-34,-24 -14,-10 8,-7 C20,-6 28,-10 36,-22 L36,8 L-44,8Z", SKIN_SHADE, extra='opacity=".4"')
    inside += path("M-46,-86 L46,-86 L46,-94 L-46,-110Z", SKIN_SHADE, extra='opacity=".6"')
    for i, (x, w) in enumerate(((0, 11.5), (29, 9))):
        eye = f"M{x - w},-60 Q{x - 1},-69 {x + w},-58 Q{x + 1},-48 {x - w},-60Z"
        inside += f'<clipPath id="heroeye{i}"><path d="{eye}"/></clipPath>'
        px = x + w * .36
        ball = path(eye, "#fbfaff") + oval(px, -56.6, w * .47, 5.6, "#2f9fb0") + oval(px + .5, -56.2, w * .23, 2.8, INK)
        ball += oval(px - 1.8, -58.8, 1.5, 1.5, "#fff")
        inside += group(ball, extra=f'clip-path="url(#heroeye{i})"')
        inside += path(f"M{x - w - .5},-60 Q{x - 1},-69.5 {x + w + .5},-58", stroke=INK, width=3)
    inside += path("M-15,-76 Q1,-78 12,-70", stroke=HAIR, width=5.5) + path("M22,-70 Q30,-77 39,-77", stroke=HAIR, width=5.5)
    inside += path("M18,-54 C19,-47 25,-41 24,-37 C22,-34 15,-33 12,-36", stroke="#9b5b48", width=2.5)
    inside += path("M4,-20 Q16,-18 28,-22", stroke="#6d3230", width=3) + path("M11,-11 q6,2.5 11,0", stroke=SKIN_SHADE, width=2)
    o += f'<clipPath id="heroface"><path d="{face}"/></clipPath>' + group(inside, extra='clip-path="url(#heroface)"')
    o += path(face, stroke=INK, width=3)
    # The near ear, open at the front so it joins his cheek
    o += path("M-37,-70 C-45,-74 -53,-67 -51,-56 C-49,-46 -44,-39 -38,-43", SKIN, INK, 2.8)
    o += path("M-39,-62 C-45,-64 -46,-55 -42,-50", stroke="#9b5b48", width=2)
    o += path("M-49,-65 C-56,-100 -46,-134 -10,-138 C32,-144 54,-114 44,-75 L41,-78 C41,-85 40,-91 36,-97 "
              "C24,-90 8,-92 -5,-103 C-13,-95 -27,-92 -31,-57 L-38,-66 Q-43,-71 -49,-65Z", HAIR, INK, 3)
    o += path("M-36,-110 C-28,-126 -8,-130 6,-128 M0,-112 C10,-104 24,-102 36,-106 M22,-126 C32,-122 38,-114 41,-104",
              stroke=HAIR_LIGHT, width=4)
    return o


def side_head():
    """PM's head in profile, facing right; the base of the neck is the origin."""
    skin = ("M-17,16 L-20,-36 L-10,-84 C8,-94 26,-92 31,-82 C34,-74 33,-68 30,-62 C34,-56 41,-49 43,-45 "
            "C42,-41 36,-41 34,-39 L37,-33 L33,-30 L36,-26 C34,-22 32,-20 34,-14 C34,-5 24,-1 13,-3 L13,16Z")
    o = path(skin, SKIN, INK, 2.6)
    o += path("M-6,-44 C4,-34 12,-36 24,-38 L33,-38 L30,-31 L34,-26 L32,-20 C35,-8 28,-3 14,-5 C4,-10 -4,-24 -6,-44Z",
              "#4b3540", extra='opacity=".28"')
    o += oval(24, -61, 3.2, 4.4, "#fff") + oval(25.4, -60.6, 2, 3, INK)
    o += path("M17,-64 Q24,-68 30,-63", stroke=INK, width=2.4)
    o += path("M15,-72 L31,-72", stroke=HAIR, width=4.4)
    o += path("M27,-29 L34,-30", stroke="#6d3230", width=2.4)
    o += path("M-20,-26 C-46,-44 -46,-108 -8,-112 C14,-122 38,-108 34,-84 C24,-90 16,-86 10,-80 L8,-54 L2,-46 "
              "L-4,-58 L-12,-36Z", HAIR, INK, 2.6)
    o += path("M-28,-84 C-24,-100 -8,-104 6,-104", stroke=HAIR_LIGHT, width=4)
    o += oval(-4, -50, 6, 9, SKIN_SHADE, f'stroke="{INK}" stroke-width="2.2"')
    return o


def civilian_body():
    """Hoodie, jeans and sneakers from the front; the chin is at the origin."""
    o = limb("M-24,186 L-30,280 L-32,366", 42, JEANS, JEANS_SHADE)
    o += limb("M24,186 L32,280 L36,366", 42, JEANS, JEANS_SHADE)
    for s in (-1, 1):
        o += path(f"M{16 * s},376 L{14 * s},396 L{70 * s},396 C{70 * s},382 {56 * s},378 {50 * s},368Z", "#e6e3ee", INK, 3)
        o += path(f"M{14 * s},396 L{70 * s},396", stroke="#9d96b0", width=5)
    for s in (-1, 1):
        o += hand("hanging", 86 * s, 180, 0.37, 3, flip=s > 0)
    o += limb("M-62,46 C-82,84 -90,118 -84,158", 36, HOODIE, HOODIE_SHADE)
    o += limb("M62,46 C82,84 92,116 86,158", 36, HOODIE, HOODIE_SHADE)
    o += cuff(-84, 172, 13, 92, 9) + cuff(86, 172, 13, 88, 9)
    # The hood lies behind his neck
    o += path("M-50,26 C-60,-6 -38,-24 0,-24 C38,-24 60,-6 50,26Z", HOODIE, INK, 3)
    o += path("M-36,22 C-42,-2 -26,-12 0,-12 C26,-12 42,-2 36,22Z", "#5e2318")
    o += path("M-22,10 C-58,14 -78,26 -76,56 L-58,96 L-54,200 C-20,210 20,210 54,200 L58,96 L76,56 C78,26 58,14 22,10Z",
              HOODIE, INK, 3)
    o += path("M30,14 C58,18 76,28 74,56 L56,96 L52,198 L22,203 C40,140 40,70 30,14Z", HOODIE_SHADE, extra='opacity=".7"')
    o += path("M-18,-14 L-23,9 C-16,28 16,28 23,9 L18,-14Z", SKIN_SHADE)
    o += limb("M-24,8 C-17,29 17,29 24,8", 6, HOODIE_LIGHT, ink=2.5)
    o += path("M-10,26 L-12,68 M10,26 L12,64", stroke="#f0dccb", width=3.5)
    o += path("M-34,146 L34,146 L44,186 L-44,186Z", HOODIE_LIGHT, INK, 2.5, 'opacity=".9"')
    return o


def raised_fist():
    """A gloved fist held up, palm side to us, with the wrist at the origin."""
    o = path("M-19,4 C-22,-2 -31,-8 -31,-20 L-29,-42 L29,-40 C33,-26 32,-10 25,-3 L20,4Z", SUIT, INK, 3)
    for x, top, w in ((-31, -49, 16), (-15.5, -52, 16), (0, -51, 16), (15.5, -47, 15.5)):
        o += rect(x, top, w, -17 - top, SUIT, 6.5, f'stroke="{INK}" stroke-width="2.5"')
        o += path(f"M{x + 5},{top + 7} h{w - 10}", stroke=SUIT_LIGHT, width=5)
    # The thumb folds across the fingers
    o += limb("M-23,-6 C-27,-18 -16,-19 7,-18", 14, "#2b68a8", ink=2.5)
    return o


def hero_boot():
    """His left boot, as in the title art: shin armor, slim ankle, toe pointing out to the right."""
    o = path("M33,386 L117,386 C121,391 120,398 114,398 L64,398 L59,394 L54,398 L35,398 C31,396 31,390 33,386Z", "#0b1f3a", INK, 3)
    o += path("M23,298 L77,294 C82,318 77,342 74,358 C84,368 108,371 117,388 L33,388 C31,376 37,368 37,358 C35,338 25,322 23,298Z",
              "url(#suit)", INK, 3)
    o += path("M26,302 C28,322 38,338 40,358 C40,370 36,376 36,385 L56,385 C50,372 50,362 49,352 L38,304Z", SUIT_SHADE, extra='opacity=".75"')
    # Shin plate, lit down its outer edge
    o += path("M41,302 L70,300 C72,318 69,334 65,347 L52,347 C50,332 43,318 41,302Z", "#2b68a8", INK, 2.5)
    o += path("M65,305 C66,319 64,331 61,342", stroke=CYAN, width=3)
    # Ankle strap, then the plate over the top of the foot
    o += path("M37,355 Q56,362 75,355 L79,363 Q58,372 37,365Z", SUIT_SHADE, INK, 2.5)
    o += path("M68,370 C86,371 101,375 108,383 L82,383 C78,377 74,373 68,370Z", SUIT_LIGHT)
    o += path("M78,370 C91,372 102,376 109,382", stroke=CYAN, width=2.5)
    return o


def hero_body():
    """The Programmer Man suit, one fist raised; the chin is at the origin."""
    line = f'stroke="{CYAN}"'
    o = limb("M-26,186 L-44,276 L-47,296", 46, SUIT, SUIT_SHADE)
    o += limb("M26,186 L44,276 L47,296", 46, SUIT, SUIT_SHADE)
    for s in (-1, 1):
        o += path(f"M{34 * s},218 L{44 * s},262", stroke=CYAN, width=2.5, extra='opacity=".8"')
        o += group(hero_boot(), f"scale({s},1)")
        o += oval(43 * s, 280, 17, 15, "url(#suit)", f'stroke="{INK}" stroke-width="3"')
    # Torso
    o += rect(-20, -16, 40, 40, SKIN_SHADE)
    o += path("M-28,8 C-66,12 -92,26 -88,60 L-62,120 L-54,200 C-20,212 20,212 54,200 L62,120 L88,60 C92,26 66,12 28,8 "
              "C14,24 -14,24 -28,8Z", "url(#suit)", INK, 3)
    o += path("M-52,112 L-30,128 L-30,176 M52,112 L30,128 L30,176", stroke=CYAN, width=2.5, extra='opacity=".8"')
    o += rect(-38, 44, 76, 56, "#0d2745", 8, f'stroke="{INK}" stroke-width="3"')
    o += rect(-32, 50, 64, 44, CYAN, 5)
    o += text(-23, 81, "&gt;_", 30, "#0c4a68")
    o += path("M-56,184 C-20,196 20,196 56,184 L55,202 C20,213 -20,213 -55,202Z", SUIT_SHADE, INK, 3)
    o += rect(-13, 189, 26, 19, "#ffc857", 4, f'stroke="{INK}" stroke-width="2.5"')
    # One fist on his hip, over the suit
    o += hand("fist", -96, 146, 0.46, 3, colors=(SUIT, SUIT_SHADE, INK))
    o += limb("M-74,48 C-112,70 -150,96 -146,114 C-142,128 -126,133 -110,140", 36, SUIT, SUIT_SHADE)
    o += limb("M-91,128 L-104,161", 9, SUIT_LIGHT)
    o += path("M-92,131 L-103,158", stroke=CYAN, width=3)
    # The other raised
    o += limb("M74,48 C90,86 108,108 122,100 C134,92 136,70 138,48", 36, SUIT, SUIT_SHADE)
    o += group(raised_fist(), "translate(140,28) rotate(4) scale(.76)")
    o += limb("M120,34 L160,37", 10, SUIT_LIGHT)
    o += path("M121,34 L159,37", stroke=CYAN, width=3)
    for s in (-1, 1):
        o += path(f"M{44 * s},16 C{70 * s},2 {104 * s},14 {104 * s},52 C{88 * s},66 {66 * s},62 {54 * s},52Z", "url(#suit)", INK, 3)
        o += path(f"M{58 * s},24 C{74 * s},18 {90 * s},26 {94 * s},44", stroke=CYAN, width=2.5, extra=line and 'opacity=".9"')
    return o


# --- The office at home -----------------------------------------------------


def night_window(x, y, w, h, moon, seed=7):
    rng = random.Random(seed)
    o = f'<clipPath id="win{seed}{x}"><rect x="{x}" y="{y}" width="{w}" height="{h}"/></clipPath>'
    view = rect(x, y, w, h, "url(#sky)")
    for _ in range(46):
        view += oval(round(x + rng.random() * w, 1), round(y + rng.random() * h * .6, 1), *[rng.choice((.7, 1, 1.5))] * 2, "#cdd6ff")
    if moon:
        mx, my = x + w * moon[0], y + h * moon[1]
        view += glow(mx, my, 60, 60, "gWarm", .6)
        view += path(f"M{mx},{my - 17} a17,17 0 1,0 15,25 a14,14 0 1,1 -15,-25Z", "#fff2c9")
    bx = x - 6
    while bx < x + w:
        bw, bh = rng.randint(22, 38), rng.randint(int(h * .2), int(h * .48))
        view += rect(bx, y + h - bh, bw, bh, "#191c4c")
        for wy in range(int(y + h - bh + 8), int(y + h - 4), 11):
            for wx in range(bx + 5, bx + bw - 5, 9):
                if rng.random() < .36:
                    view += rect(wx, wy, 4, 5, "#ffcf7a", 1)
        bx += bw + 2
    o += group(view, extra=f'clip-path="url(#win{seed}{x})"')
    frame = "#6d5a86"
    o += rect(x, y, w, h, "none", 3, f'stroke="{INK}" stroke-width="15"')
    o += rect(x, y, w, h, "none", 3, f'stroke="{frame}" stroke-width="10"')
    o += path(f"M{x + w / 2},{y} v{h} M{x},{y + h * .5} h{w}", stroke=frame, width=6)
    o += rect(x - 16, y + h + 5, w + 32, 11, "#8570a0", 3, f'stroke="{INK}" stroke-width="2.5"')
    return o


def clock(x, y, time):
    return (rect(x, y, 104, 44, "#1a1530", 7, f'stroke="{INK}" stroke-width="3"') + glow(x + 52, y + 22, 80, 46, "gWarm", .2)
            + text(x + 52, y + 32, time, 30, RED, 'text-anchor="middle"'))


def mug(x, y, steam=False):
    o = path(f"M{x + 20},{y + 6} c14,-3 14,16 0,13", stroke=INK, width=8) + path(f"M{x + 20},{y + 6} c14,-3 14,16 0,13", stroke="#e9e4f2", width=3.5)
    o += path(f"M{x},{y} h22 v20 q0,5 -5,5 h-12 q-5,0 -5,-5Z", "#e9e4f2", INK, 2.5)
    o += path(f"M{x + 15},{y + 2} h5 v18 q0,3 -4,3Z", "#b5acc8")
    if steam:
        o += path(f"M{x + 7},{y - 6} q-6,-8 0,-15 q6,-8 0,-15 M{x + 15},{y - 6} q-6,-8 0,-14", stroke="#fff", width=2.5, extra='opacity=".35"')
    return o


def office(time, moon):
    """Everything behind PM: wall, window, clock, shelf and floor."""
    rng = random.Random(4)
    o = rect(0, 0, W, H, "url(#wall)")
    o += rect(0, 372, W, 68, "#2b2140") + rect(0, 362, W, 11, "#5c4a78", 0, f'stroke="{INK}" stroke-width="2"')
    o += night_window(48, 42, 200, 172, moon)
    o += clock(452, 32, time)
    x = 594
    for _ in range(11):
        w, h = rng.choice((11, 13, 16)), rng.randint(40, 60)
        c = rng.choice(("#b8504a", "#3f8a9c", "#c2953f", "#5f9160", "#7e5aa6"))
        o += rect(x, 116 - h, w, h, c, 2, f'stroke="{INK}" stroke-width="2"') + rect(x + 3, 124 - h, w - 6, 4, "#fff", 1, 'opacity=".55"')
        x += w + 1
    o += rect(582, 116, 186, 10, "url(#wood)", 2, f'stroke="{INK}" stroke-width="2.5"')
    return o


def desk():
    """Seen from its end, like PM: the drawers face him, not us."""
    o = ""
    for x in (450, 634):
        o += rect(x, 298, 16, 98, "#8a5540", 2, f'stroke="{INK}" stroke-width="2.5"')
    o += rect(466, 312, 168, 13, "#6f4132", 0, f'stroke="{INK}" stroke-width="2.5"')
    o += rect(394, 283, 282, 16, "url(#wood)", 3, f'stroke="{INK}" stroke-width="2.5"')
    return o


def corner():
    """A plant, filling the far side of the room."""
    o = ""
    for d in ("M742,330 C738,280 716,262 700,262 C704,290 720,316 742,330Z", "M742,330 C746,270 770,246 788,246 C788,284 768,314 742,330Z",
              "M742,332 C728,276 736,236 750,218 C764,246 760,290 742,332Z", "M742,334 C716,318 698,318 686,326 C702,340 724,344 742,334Z",
              "M742,334 C764,314 782,312 796,320 C782,338 762,344 742,334Z"):
        o += path(d, "#3f8a5c", INK, 2.5)
    o += path("M742,330 C742,290 744,260 749,236 M742,332 C734,300 722,282 710,272 M742,332 C754,300 768,274 780,260", stroke="#2b6446", width=2.5)
    o += path("M716,336 L768,336 L760,394 L724,394Z", "#b5654a", INK, 2.5) + rect(711, 330, 62, 12, "#cf7c5c", 3, f'stroke="{INK}" stroke-width="2.5"')
    return o


def terminal(screen):
    """The legacy machine, its screen turned toward PM and the viewer."""
    o = rect(536, 270, 142, 13, "#8d8371", 3, f'stroke="{INK}" stroke-width="2.5"')
    o += path("M590,162 L664,156 Q684,160 688,182 L688,268 L590,270Z", "#998d79", INK, 3)
    for x in range(618, 676, 13):
        o += path(f"M{x},190 V238", stroke="#6b6154", width=3)
    o += path("M514,150 Q512,144 520,143 L588,136 Q596,136 596,144 L596,268 Q596,276 588,275 L520,266 Q514,265 514,258Z",
              "url(#crt)", INK, 3)
    o += path("M523,159 L585,153 L585,254 L523,250Z", "#062219", INK, 2.5)
    o += screen
    o += oval(580, 264, 3, 3, GREEN)
    o = group(o, "translate(150,79.2) scale(.72)")  # sized to sit right beside PM, base on the desk
    o += path("M444,272 L508,272 L514,283 L438,283Z", "#cfc4ae", INK, 2.5)
    o += path("M449,276 L506,276", stroke="#8d8371", width=2, extra='stroke-dasharray="4 3"')
    return o


def chair():
    o = path("M318,326 V372 M284,384 Q318,364 354,384", stroke=INK, width=13) + path("M318,326 V372 M284,384 Q318,364 354,384", stroke="#5a5480", width=7)
    for x in (284, 318, 354):
        o += oval(x, 389, 6, 6, "#1d1934", f'stroke="{INK}" stroke-width="2"')
    o += path("M270,196 Q256,196 258,214 L268,314 L282,314 L284,212 Q284,196 270,196Z", "#4d4872", INK, 3)
    o += rect(262, 310, 108, 18, "#5f598a", 8, f'stroke="{INK}" stroke-width="3"')
    return o


def seated_legs():
    o = limb("M308,300 L402,304 L412,368", 36, JEANS_SHADE)
    o += limb("M308,298 L390,302 L396,370", 38, JEANS, JEANS_SHADE)
    return o + path("M378,372 L380,394 L444,394 Q440,378 414,370Z", "#e6e3ee", INK, 3)


def panel1():
    code = ""
    for i, (w, c) in enumerate(((44, GREEN), (30, GREEN), (38, GREEN), (24, RED), (42, GREEN), (18, GREEN), (36, GREEN), (28, RED))):
        code += path(f"M530,{169 + i * 10} l{w},{-w * .08}", stroke=c, width=3.4)
    o = office("11:48", (.72, .2))
    o += glow(500, 226, 250, 190, "gGreen", .55)
    o += corner() + desk() + terminal(code) + chair() + seated_legs()
    o += path("M296,310 C288,256 292,208 318,190 C342,178 366,188 372,214 C378,250 372,284 368,312Z", HOODIE, INK, 3)
    o += path("M298,308 C290,256 294,214 316,194 C308,230 312,276 320,309Z", HOODIE_SHADE)
    o += group(side_head(), "translate(342,186) rotate(4) scale(.92)")
    o += limb("M324,200 Q346,209 363,195", 7, HOODIE_LIGHT, ink=2.5)  # neckline
    o += path("M359,202 L363,232", stroke="#f0dccb", width=3)
    # Hood, bunched on his back
    o += path("M334,174 C320,164 298,172 289,190 C280,212 290,232 306,232 C322,230 334,212 334,196Z", HOODIE, INK, 3)
    o += path("M328,180 C312,184 302,200 304,224", stroke=HOODIE_SHADE, width=5)
    o += group(mug(0, 0, True), "translate(612,257) scale(-1,1)")
    o += hand("typing", 421, 250, 0.3)
    o += limb("M338,222 C340,252 348,272 371,267 L405,254", 28, HOODIE, HOODIE_SHADE)
    o += cuff(416, 251, 9, -16)
    o += glow(549, 227, 105, 95, "gGreen", .8)
    return o


def panel2():
    lines = (
        ("LEGACY SYSTEM   REV 1.07   (C) 1987", GREEN), ("0410  CALL INIT_CORE", "#35b873"),
        ("0420  IF BUS.STATE = 3 GOTO 9000", "#35b873"), ("0430  REM ** DO NOT TOUCH! **", "#35b873"),
        ("ERR   0420: UNEXPECTED BUG IN CORE", RED), ("ERR   0777: SEGMENT NOT FOUND", RED),
        ("ERR   2048: 214 MORE ERRORS", RED), ("&gt; REBUILD ALL", GREEN),
    )
    o = rect(52, 12, 696, 640, "url(#crt)", 34, f'stroke="{INK}" stroke-width="4"')
    o += rect(84, 40, 632, 620, "#0a120f", 30) + rect(92, 48, 616, 620, "#06271c", 26)
    o += glow(400, 210, 400, 260, "gGreen", .5)
    code = "".join(text(124, 88 + i * 32 + (6 if i else 0), s, 20, c) for i, (s, c) in enumerate(lines))
    o += group(code, extra='filter="url(#blur4)" opacity=".7"') + code
    o += rect(124, 336, 12, 22, GREEN)
    o += path("M110,60 Q400,44 690,60 L690,84 Q400,66 110,92Z", "#fff", extra='opacity=".07"')
    o = rect(0, 0, W, H, "#1b1834") + group(o, "translate(96,48) scale(.76)")
    # What is on his mind, stuck around the edge of the monitor
    for x, y, r, lines in (
        (42, 92, -4, ("Stakeholder", "demo FRI 9AM", "(no slides yet)")),
        (36, 234, 3, ("", "Call Mom!")),
        (586, 84, 3, ("Fails in PROD", "Fine in TEST", "...why??")),
        (596, 220, -3, ("Stand up the", "AppService", "before demo!")),
    ):
        note = rect(4, 6, 136, 100, "#000", 2, 'opacity=".35" filter="url(#blur4)"') + rect(0, 0, 136, 100, "#ffd95e", 2)
        note += rect(0, 0, 136, 15, "#ecbd3f", 2)
        for i, line in enumerate(lines):
            note += (f'<text x="68" y="{39 + i * 24}" font-size="15" fill="{"#b3261e" if i == 2 else "#5a3a12"}" text-anchor="middle" '
                     f'font-family="Segoe Print, Comic Sans MS, cursive" font-weight="bold">{line}</text>')
        o += group(note, f"translate({x},{y}) rotate({r})")
    # PM from behind, rim-lit
    o += '<g transform="translate(52,30)">'
    back = "M196,450 C200,402 246,378 306,368 L434,368 C494,378 540,402 544,450Z"
    o += path(back, "#6d2b1e", GREEN, 5) + path(back, "none", INK, 1.5)
    o += path("M336,318 C337,340 335,356 326,372 L416,372 C407,356 405,340 406,318Z", SKIN_SHADE, GREEN, 3)
    # Hood, hanging down his back
    o += path("M298,376 C314,350 428,350 444,376 C462,404 432,452 371,458 C310,452 280,404 298,376Z", HOODIE, INK, 3)
    o += path("M306,376 C330,398 412,398 436,376 C420,362 322,362 306,376Z", "#5e2318", INK, 2)
    for s in (-1, 1):
        o += oval(370 + 60 * s, 296, 11, 18, SKIN_SHADE, f'stroke="{GREEN}" stroke-width="3"')
    # Hair, trimmed to a soft, rounded line at the nape as in side_head()
    o += path("M310,292 C298,222 330,195 371,195 C412,195 444,222 432,292 C430,314 421,328 406,333 C384,339 358,339 336,333 "
              "C321,328 312,314 310,292Z", HAIR, GREEN, 4)
    o += path("M334,230 C325,256 326,286 335,312 M368,214 C363,246 363,286 367,320 M403,226 C412,254 411,286 402,312",
              stroke=HAIR_LIGHT, width=4, extra='opacity=".7"')
    return o + "</g>"


def panel3():
    """Close on PM's face, lit from below by the screen he is staring into."""
    o = rect(0, 0, W, H, "#1b1a3c") + rect(0, 0, W, H, "url(#wall)", 0, 'opacity=".55"')
    room = night_window(40, 26, 210, 190, None, 9) + clock(610, 74, "01:52")
    o += group(room, extra='opacity=".75" style="filter:blur(1.6px)"')
    o += glow(400, 430, 470, 330, "gGreen", .75)
    # Shoulders, hunched, with the hood lying behind his neck
    o += path("M272,350 C244,292 290,258 340,254 L460,254 C510,258 556,292 528,350Z", HOODIE, INK, 4)
    o += path("M300,350 C274,300 306,276 340,272 L460,272 C494,276 526,300 500,350Z", "#5e2318")
    o += path("M120,460 C130,372 200,342 300,326 L500,326 C600,342 670,372 680,460Z", HOODIE, INK, 4)
    o += path("M120,460 C130,372 200,342 300,326 L336,340 C230,360 170,400 164,460Z M680,460 C670,372 600,342 500,326 L464,340 C570,360 630,400 636,460Z",
              HOODIE_SHADE)
    o += path("M344,250 L342,350 Q400,384 458,350 L456,250Z", SKIN_SHADE, INK, 3)
    o += limb("M338,336 C350,386 450,386 462,336", 13, HOODIE_LIGHT, ink=3.5)
    o += path("M374,378 L370,440 M426,378 L430,440", stroke="#f0dccb", width=6)
    # The light: strongest on the chin and cheeks, gone by the hairline
    lights = (rect(-60, -150, 120, 160, "url(#faceDark)")
              + rect(-60, -110, 120, 120, "url(#faceLight)"))
    for s in (-1, 1):  # the screen, reflected in both eyes
        lights += rect(18.5 * s - 3.6, -58.5, 7.2, 3.4, "#c9ffe0", .8, 'opacity=".95"')
    grads = ('<linearGradient id="faceDark" x1="0" y1="0" x2="0" y2="1"><stop offset=".15" stop-color="#1d1a4a" stop-opacity=".62"/><stop offset=".75" stop-color="#1d1a4a" stop-opacity="0"/></linearGradient>'
             '<linearGradient id="faceLight" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#bdf6ff" stop-opacity="0"/><stop offset=".45" stop-color="#bdf6ff" stop-opacity=".14"/><stop offset="1" stop-color="#bdf6ff" stop-opacity=".34"/></linearGradient>')
    o += grads + group(front_head("tired", "c", lights), "translate(400,330) rotate(-4) scale(2.08)")
    # The desk between us and him, with his coffee on it
    o += rect(-10, 398, W + 20, 60, "url(#wood)", 0, f'stroke="{INK}" stroke-width="4"')
    o += path("M0,404 H800", stroke="#d79a70", width=3, extra='opacity=".5"')
    o += oval(712, 430, 70, 9, INK, 'opacity=".5" filter="url(#blur4)"')
    for w, c in ((24, INK), (16, "#cfc8de")):
        o += path("M746,340 C798,330 798,406 742,396", stroke=c, width=w)
    o += path("M656,318 L750,318 L746,414 Q744,430 728,430 L678,430 Q662,430 660,414Z", "#e9e4f2", INK, 4)
    o += path("M722,322 L746,322 L742,412 Q740,426 728,426 L712,426 Q722,400 722,322Z", "#b5acc8")
    o += oval(703, 318, 47, 10, "#f7f4fb", f'stroke="{INK}" stroke-width="4"') + oval(703, 319, 38, 6, "#4a2a1c")
    o += path("M688,300 q-14,-18 0,-36 q14,-18 0,-36 M716,300 q-12,-16 0,-32 q12,-16 0,-30", stroke="#fff", width=6, extra='opacity=".22"')
    # Top edge of the monitor, seen from behind
    o += path("M170,470 L186,408 Q190,394 206,394 L594,394 Q610,394 614,408 L630,470Z", "#14132b", GREEN, 4)
    o += path("M196,400 L604,400", stroke="#e2fff0", width=3, extra='filter="url(#blur4)"')
    for x in range(330, 480, 20):
        o += path(f"M{x},418 V440", stroke="#2b2950", width=6)
    o += glow(400, 400, 330, 90, "gGreen", .55)
    return o + rect(0, 0, W, H, "url(#vignette)")


def panel4():
    screen = path("M523,159 L585,153 L585,254 L523,250Z", "#8ff6ff") + path("M534,172 L575,168 L575,242 L534,239Z", "#fff", extra='filter="url(#blur4)"')
    o = office("03:07", None) + rect(0, 0, W, H, "#0a0a30", 0, 'opacity=".5"')
    o += glow(530, 226, 310, 230, "gCyan", .75)
    o += corner() + desk() + terminal(screen) + chair() + seated_legs()
    # The night's coffee, left wherever each cup was finished
    o += mug(530, 257) + "".join(group(mug(0, 0), f"translate({x},257) scale(-1,1)") for x in (622, 671))
    # Slumped over the desk, head on his arm, face to us
    o += path("M290,312 C282,262 300,222 344,212 C390,206 424,226 420,284 L372,312Z", HOODIE, INK, 3)
    o += path("M292,310 C284,262 302,226 340,214 C318,240 318,280 326,311Z", HOODIE_SHADE)
    # Hood, fallen on his back
    o += path("M402,234 C410,206 388,186 360,190 C336,194 326,212 338,224 C356,234 382,240 402,234Z", HOODIE, INK, 3)
    o += path("M392,226 C388,208 370,202 350,210", stroke=HOODIE_SHADE, width=5)
    o += group(front_head("asleep", "s", oval(0, -130, 70, 90, "url(#gCyan)", 'opacity=".6"')), "translate(394,240) rotate(76) scale(.66)")
    o += hand("asleep", 464, 268, 0.3)
    o += limb("M352,250 C362,272 380,273 402,273 L446,271", 27, HOODIE, HOODIE_SHADE)
    o += cuff(458, 270, 9)
    for x, y, s in ((392, 158, 18), (366, 120, 25), (330, 72, 34)):
        o += path(f"M{x},{y} h{s} l{-s},{s} h{s}", stroke="#dff6ff", width=s / 6)
    # Pieces of light coming out of the screen for him
    rng = random.Random(3)
    bits = ""
    for _ in range(64):
        t = rng.random()
        x, y = 528 - 104 * t, 222 - 44 * math.sin(t * 3) + rng.uniform(-26, 26) * (1 - t * .5)
        s = rng.uniform(2, 7) * (1 - t * .4)
        bits += rect(round(x, 1), round(y, 1), round(s, 1), round(s, 1), rng.choice((CYAN, "#e4ffff", "#4aa8ff")), 1)
    o += group(bits, extra='filter="url(#blur4)"') + bits
    o += glow(549, 227, 120, 112, "gCyan", .9)
    return o + rect(0, 0, W, H, "url(#vignette)")


# --- Inside the machine -----------------------------------------------------


def traces(points, color, width=4):
    x, y = points[-1]
    d = "M" + " L".join(f"{a},{b}" for a, b in points)
    return path(d, stroke=color, width=width) + oval(x, y, width * 1.6, width * 1.6, color)


def inside_computer(chips, seed):
    """The world inside the machine: chips like towers, on a circuit board floor."""
    rng = random.Random(seed)
    o = ('<linearGradient id="deep" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#050a26"/><stop offset="1" stop-color="#0e5a78"/></linearGradient>'
         '<linearGradient id="chip" x1="0" y1="0" x2="1" y2="0"><stop offset="0" stop-color="#26456b"/><stop offset="1" stop-color="#131f3e"/></linearGradient>'
         '<linearGradient id="board" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#0f7a66"/><stop offset="1" stop-color="#063a38"/></linearGradient>')
    o += rect(0, 0, W, 340, "url(#deep)")
    for _ in range(50):
        x, y = rng.randrange(4, W, 16), rng.randint(-30, 230)
        for i in range(rng.randint(3, 8)):
            o += text(x, y + i * 16, rng.choice("01"), 15, "#3fd8d0", f'opacity="{.08 + i * .06:.2f}"')
    o += glow(400, 330, 480, 160, "gCyan", .5)
    for x, top, w in chips:
        for y in range(top + 20, 320, 20):
            o += rect(x - 9, y, w + 18, 7, "#a9b8c9", 2, f'stroke="{INK}" stroke-width="1.5"')
        o += rect(x, top, w, 340 - top, "url(#chip)", 5, f'stroke="{INK}" stroke-width="3"') + rect(x + 4, top + 4, w - 8, 5, "#5fd6e6", 2, 'opacity=".7"')
        for y in range(top + 22, 316, 20):
            if rng.random() < .8:
                o += rect(rng.randint(x + 10, x + w - 26), y, 14, 5, rng.choice((GREEN, CYAN, "#ffc857")), 2)
    o += rect(0, 328, W, 112, "url(#board)")
    grid = "".join(f"M{400 + i * 26},328 L{400 + i * 96},440" for i in range(-17, 18)) + "".join(f"M0,{y} H{W}" for y in (328, 337, 350, 369, 396, 430))
    o += path(grid, stroke="#3fd0a8", width=1.8, extra='opacity=".5"')
    return o


def panel5():
    o = inside_computer(((108, 164, 84), (204, 214, 62), (548, 198, 66), (626, 140, 90), (-30, 82, 128), (728, 58, 130)), 21)
    o += traces([(0, 412), (146, 412), (190, 384), (296, 384)], "#ffc857", 5) + traces([(800, 418), (650, 418), (606, 382), (510, 382)], "#ffc857", 5)

    # The way out: his own office, from the wrong side of the glass
    o += glow(400, 74, 220, 150, "gCyan", .8)
    view = rect(330, 38, 140, 108, "url(#wall)") + rect(346, 52, 40, 34, "url(#sky)", 2, 'stroke="#8570a0" stroke-width="4"')
    view += path("M366,52 V86", stroke="#8570a0", width=3)
    for i, c in enumerate(("#b8504a", "#3f8a9c", "#c2953f", "#7e5aa6")):
        view += rect(418 + i * 8, 58, 6, 18, c, 1)
    view += rect(412, 76, 44, 4, "#a96b48") + rect(384, 88, 32, 46, "#4d4872", 8, f'stroke="{INK}" stroke-width="2"') + rect(330, 130, 140, 16, "url(#wood)")
    o += '<g transform="translate(0,-18)">' + group(view + path("M330,120 L400,38 H436 L330,146Z", "#fff", extra='opacity=".1"')) + rect(330, 38, 140, 108, "none", 6, 'stroke="#c9fbff" stroke-width="6"') + "</g>"

    for x, y in ((58, 304), (150, 312), (586, 310), (672, 300), (770, 308)):  # something is watching
        for s in (-1, 1):
            o += oval(x + 9 * s, y, 13, 9, RED, 'opacity=".35" filter="url(#blur4)"')
            o += path(f"M{x + 3 * s},{y + 3} L{x + 15 * s},{y - 4} Q{x + 14 * s},{y + 5} {x + 3 * s},{y + 3}Z", "#ff8a7a")
    o += oval(400, 412, 72, 12, "#02211f", 'opacity=".6"')
    return o + group(civilian_body() + front_head("worried", "w"), "translate(400,226) scale(.46)") + rect(0, 0, W, H, "url(#vignette)")


def beetle(x, y, flip, size=1.0):
    """A bug with its feet at (x, y), facing right unless flipped."""
    o = oval(2, 0, 58, 7, "#02211f", 'opacity=".6"')
    o += "".join(path(f"M{lx},-24 l8,12 l-3,9", stroke="#3a0f1c", width=5) for lx in (-26, -8, 12))  # far legs
    o += "".join(path(f"M{lx},-22 l-9,14 l-7,8", stroke=INK, width=6) for lx in (-18, 0, 18))
    o += path("M36,-42 Q52,-62 64,-50 M38,-36 Q58,-44 66,-33", stroke=INK, width=4.5)
    o += path("M-42,-20 C-46,-66 22,-74 30,-20Z", "#c43a3a", INK, 3) + path("M-34,-34 C-28,-54 -10,-58 2,-56", stroke="#ff8f7a", width=5)
    o += path("M-41,-22 C-20,-30 10,-30 29,-22Z", "#7c2230", extra='opacity=".7"')
    o += path("M-6,-58 L-10,-20", stroke=INK, width=2.5)
    o += path("M40,-22 l11,2 l-6,6 M36,-20 l7,5 l-7,4", stroke=INK, width=3.5)  # jaws
    o += oval(33, -31, 14, 13, "#7c2230", f'stroke="{INK}" stroke-width="3"')
    o += oval(38, -33, 11, 9, "#fff36b", 'opacity=".5" filter="url(#blur4)"')
    o += oval(37, -33, 4.5, 5, "#fff36b") + path("M28,-42 L44,-35", stroke=INK, width=3.5)
    return group(o, f"translate({x},{y}) scale({-size if flip else size},{size})")


def panel6():
    o = inside_computer(((96, 176, 76), (420, 214, 58), (504, 172, 72), (612, 120, 92), (-34, 96, 118), (730, 66, 130)), 8)
    # His power lights the place up behind him
    rays = ""
    for i in range(0, 32, 2):
        a, b = math.tau * (i + .5) / 32, math.tau * (i + 1.5) / 32
        rays += f"M270,200 L{270 + 800 * math.cos(a):.0f},{200 + 800 * math.sin(a):.0f} L{270 + 800 * math.cos(b):.0f},{200 + 800 * math.sin(b):.0f}Z"
    o += '<clipPath id="above"><rect width="800" height="328"/></clipPath>' + path(rays, "#7fe4ff", extra='opacity=".08" clip-path="url(#above)"')
    o += glow(270, 215, 270, 250, "gCyan", .95)
    o += traces([(0, 418), (70, 418), (104, 392), (166, 392)], "#ffc857", 5) + traces([(800, 354), (700, 354), (664, 372), (452, 372)], "#ffc857", 4)
    o += glow(720, 370, 260, 110, "gRed", .55)
    o += oval(270, 411, 112, 12, "#02211f", 'opacity=".6"')
    o += group(hero_body() + hero_head(), "translate(270,120) scale(.73)")
    # The swarm, far to near
    for x, y, s in ((540, 345, .3), (624, 347, .32), (716, 349, .35), (478, 358, .42), (580, 368, .52), (764, 374, .62), (508, 404, .85), (668, 427, 1.25)):
        o += beetle(x, y, True, s)
    return o + rect(0, 0, W, H, "url(#vignette)")


# --- Rendering --------------------------------------------------------------


def find_browser():
    for name in (os.environ.get("BROWSER"), *BROWSERS):
        found = name and (name if os.path.isfile(name) else shutil.which(name))
        if found:
            return found
    sys.exit("Chrome or Edge is needed to render the panels; set BROWSER to its path.")


def main():
    panels = [p() for p in (panel1, panel2, panel3, panel4, panel5, panel6)]
    blur1 = '<filter id="blur1"><feGaussianBlur stdDeviation="2"/></filter>'
    page = f'<!DOCTYPE html><meta charset="utf-8"><style>body{{margin:0;background:#000}}svg{{display:block;isolation:isolate}}</style><svg width="0" height="0" style="position:absolute"><defs>{DEFS}{blur1}</defs></svg>'
    page += "".join(f'<svg width="{W}" height="{H}" viewBox="0 0 {W} {H}" xmlns="http://www.w3.org/2000/svg">{p}</svg>' for p in panels)

    # One tall page, one browser start, in a throwaway profile.
    with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as tmp:
        html, shot = os.path.join(tmp, "panels.html"), os.path.join(tmp, "panels.png")
        with open(html, "w", encoding="utf-8") as f:
            f.write(page)
        subprocess.run([find_browser(), "--headless=new", "--disable-gpu", "--hide-scrollbars", f"--user-data-dir={tmp}/profile",
                        f"--force-device-scale-factor={SCALE}", f"--window-size={W},{H * len(panels)}",
                        f"--screenshot={shot}", "file:///" + html.replace("\\", "/")],
                       check=True, timeout=50, stderr=subprocess.DEVNULL)
        sheet = Image.open(shot).convert("RGB")
    assert sheet.width == W * SCALE and sheet.height >= H * SCALE * len(panels), sheet.size
    for i in range(len(panels)):
        top = i * H * SCALE
        sheet.crop((0, top, W * SCALE, top + H * SCALE)).save(OUT.format(i + 1), optimize=True)
        print("wrote", OUT.format(i + 1))


if __name__ == "__main__":
    main()
