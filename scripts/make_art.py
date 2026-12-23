#!/usr/bin/env python3
"""Draws the textures in Media/ from scratch: QuestKompas' own art, nothing traced or copied.

Usage: python3 scripts/make_art.py          (needs Pillow and numpy)

It is only what the game has no art for: the direction arrow, and dots, chevrons and the edge of a
place on the maps. All of it is white or grey so the addon can tint it with SetVertexColor; what must
stay dark (outlines, shadows) is black, which a tint does not change. The files are uncompressed
32-bit TGA with sides that are powers of two, the format every client version reads.
"""
import math
import pathlib

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

OUT = pathlib.Path(__file__).resolve().parent.parent / "QuestKompas" / "Media"
SS = 8  # drawn this much larger, then scaled down


def save(name, image):
    """Bottom-up 32-bit TGA. Transparent pixels keep their neighbours' colour, so edges stay clean."""
    rgba = np.asarray(image.convert("RGBA"), dtype=np.uint8)
    height, width = rgba.shape[:2]
    header = bytes([0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, width & 255, width >> 8, height & 255, height >> 8, 32, 8])
    (OUT / f"{name}.tga").write_bytes(header + rgba[::-1][:, :, [2, 1, 0, 3]].tobytes())


def tinted(alpha, shade=None):
    """A white (or grey, from `shade`) image with the given alpha channel."""
    alpha = np.asarray(alpha, dtype=np.uint8)
    grey = np.full_like(alpha, 255) if shade is None else np.asarray(shade, dtype=np.uint8)
    return Image.fromarray(np.dstack([grey, grey, grey, alpha]), "RGBA")


def mask(size, draw, blur=0):
    """An antialiased mask: `draw` gets an ImageDraw and works in units of the final pixels."""
    height, width = size if isinstance(size, tuple) else (size, size)
    big = Image.new("L", (width * SS, height * SS), 0)
    draw(Pen(ImageDraw.Draw(big)))
    small = big.resize((width, height), Image.LANCZOS)
    return small.filter(ImageFilter.GaussianBlur(blur)) if blur else small


class Pen:
    """ImageDraw in final pixels, with round caps and joints on strokes."""

    def __init__(self, draw):
        self.draw = draw

    def polygon(self, points, fill=255):
        self.draw.polygon([(x * SS, y * SS) for x, y in points], fill=fill)

    def disc(self, x, y, radius, fill=255):
        self.draw.ellipse([(x - radius) * SS, (y - radius) * SS, (x + radius) * SS, (y + radius) * SS], fill=fill)

    def ring(self, x, y, radius, width, fill=255):
        self.disc(x, y, radius, fill)
        self.disc(x, y, radius - width, 0)

    def stroke(self, points, width, fill=255):
        for (ax, ay), (bx, by) in zip(points, points[1:]):
            self.draw.line([ax * SS, ay * SS, bx * SS, by * SS], fill=fill, width=round(width * SS))
        for x, y in points:
            self.disc(x, y, width / 2, fill)

    def rounded(self, left, top, right, bottom, radius, fill=255):
        self.draw.rounded_rectangle([left * SS, top * SS, right * SS - 1, bottom * SS - 1], radius * SS, fill=fill)


def over(bottom, top):
    return Image.alpha_composite(bottom, top)


def black(alpha, strength=1.0):
    alpha = (np.asarray(alpha, dtype=np.float32) * strength).astype(np.uint8)
    zero = np.zeros_like(alpha)
    return Image.fromarray(np.dstack([zero, zero, zero, alpha]), "RGBA")


# Panels: nine-slice art. The corners keep their size, the middle stretches. ------------------

def map_art():
    save("Dot", over(black(mask(32, lambda p: p.disc(16, 16, 15)), 0.75), tinted(mask(32, lambda p: p.disc(16, 16, 10)))))
    y, x = np.mgrid[0:128, 0:128]
    distance = np.hypot(x - 63.5, y - 63.5) / 62
    edge = np.clip(1 - np.abs(distance - 0.965) / 0.035, 0, 1) * 255
    fill = (distance < 0.95) * 34
    save("Area", tinted(np.maximum(edge * 0.9, fill)))

    line = [(9, 21), (16, 11), (23, 21)]
    outline = black(mask(32, lambda p: p.stroke(line, 9)), 0.8)
    save("Chevron", over(outline, tinted(mask(32, lambda p: p.stroke(line, 5)))))


# The direction arrow -------------------------------------------------------------------------------
#
# A solid arrow lying flat, seen from behind and above, at FRAMES directions counter-clockwise from
# straight ahead. UI/Arrow.lua has the same numbers.

FRAMES, COLUMNS, SHEET = 108, 9, 1024
CELL = (112, 84)
OUTLINE = [(0, 1.0), (0.80, 0.02), (0.33, 0.02), (0.33, -0.86), (-0.33, -0.86), (-0.33, 0.02), (-0.80, 0.02)]
SIDE, TOP, BEVEL = 0.20, 0.31, 0.10                 # heights of the edge and the top, and its slope inwards
ELEVATION, DISTANCE, ZOOM = math.radians(47), 6.5, 257  # of the camera
LIGHT = np.array([-0.45, -0.25, 0.86])              # from the left, a little behind the viewer
FINE = 3                                             # drawn this much larger, then scaled down


def inset(points, amount):
    """The outline moved inwards, corners kept sharp. Points run clockwise."""
    result = []
    for index, point in enumerate(points):
        before, here, after = (np.array(points[(index + step) % len(points)]) for step in (-1, 0, 1))
        one, two = (here - before) / np.hypot(*(here - before)), (after - here) / np.hypot(*(after - here))
        inward = [np.array([d[1], -d[0]]) for d in (one, two)]
        result.append(tuple(np.linalg.solve(np.array(inward), [n @ here + amount for n in inward])))
    return result


def solid():
    """The arrow's faces as triangles in space, each with the way it faces."""
    top = inset(OUTLINE, BEVEL)
    faces = []
    rings = [[(*p, 0) for p in OUTLINE], [(*p, SIDE) for p in OUTLINE], [(*p, TOP) for p in top]]
    for low, high in zip(rings, rings[1:]):
        for index in range(len(low)):
            following = (index + 1) % len(low)
            faces += [(low[index], low[following], high[following]), (low[index], high[following], high[index])]
    tip, right, neck_right, end_right, end_left, neck_left, left = rings[2]
    faces += [(tip, right, neck_right), (tip, neck_right, neck_left), (tip, neck_left, left),
              (neck_right, end_right, end_left), (neck_right, end_left, neck_left)]
    result = []
    for face in faces:
        a, b, c = (np.array(corner, float) for corner in face)
        normal = np.cross(b - a, c - a)
        if normal @ ((a + b + c) / 3 - [0, 0, 0.1]) < 0 or (normal[2] < 0):
            normal = -normal
        result.append((np.array([a, b, c]), normal / np.linalg.norm(normal)))
    return result


def frame(faces, angle):
    """One direction as a grey picture with its outline, drawn triangle by triangle, the nearest on top."""
    width, height = CELL[0] * FINE, CELL[1] * FINE
    turn = np.array([[math.cos(angle), -math.sin(angle), 0], [math.sin(angle), math.cos(angle), 0], [0, 0, 1]])
    sine, cosine = math.sin(ELEVATION), math.cos(ELEVATION)
    light = LIGHT / np.linalg.norm(LIGHT)
    shade, depth = np.zeros((height, width)), np.full((height, width), np.inf)
    y, x = np.mgrid[0:height, 0:width] + 0.5
    for corners, normal in faces:
        spots = corners @ turn.T - [0, 0, 0.12]
        away = DISTANCE + spots[:, 1] * cosine - spots[:, 2] * sine
        across = width / 2 + spots[:, 0] / away * ZOOM * FINE
        down = height / 2 - (spots[:, 1] * sine + spots[:, 2] * cosine) / away * ZOOM * FINE
        (x0, x1, x2), (y0, y1, y2) = across, down
        area = (x1 - x0) * (y2 - y0) - (x2 - x0) * (y1 - y0)
        if abs(area) < 1e-6:
            continue
        w1 = ((x - x0) * (y2 - y0) - (x2 - x0) * (y - y0)) / area
        w2 = ((x1 - x0) * (y - y0) - (x - x0) * (y1 - y0)) / area
        far = away[0] + w1 * (away[1] - away[0]) + w2 * (away[2] - away[0])
        inside = (w1 >= 0) & (w2 >= 0) & (w1 + w2 <= 1) & (far < depth)
        lit = 0.30 + 0.72 * max(0.0, float((turn @ normal) @ light)) ** 1.3
        if normal[2] > 0.99:                          # the flat top is a little brighter towards the light
            lit = lit * (0.93 + 0.10 * np.clip((width * 0.62 - x) / width + (y - height * 0.4) / height, -1, 1))
        shade = np.where(inside, lit, shade)
        depth = np.where(inside, far, depth)
    drawn = Image.fromarray((np.isfinite(depth) * 255).astype(np.uint8))
    rim = drawn.filter(ImageFilter.MaxFilter(2 * FINE + 1))
    small = [layer.resize(CELL, Image.LANCZOS) for layer in
             (drawn, rim, Image.fromarray((shade.clip(0, 1) * 255).astype(np.uint8)))]
    return over(black(small[1], 0.9), tinted(small[0], small[2]))


def arrow():
    sheet = Image.new("RGBA", (SHEET, SHEET), (0, 0, 0, 0))
    faces = solid()
    for index in range(FRAMES):
        spot = (index % COLUMNS * CELL[0], index // COLUMNS * CELL[1])
        sheet.paste(frame(faces, index / FRAMES * 2 * math.pi), spot)
    save("Arrow", sheet)


if __name__ == "__main__":
    OUT.mkdir(exist_ok=True)
    map_art()
    arrow()
