"""Draws every picture that folium.munkyc.dev shows, apart from the windows of Folium itself.

  python3 -B web/art/landscapes.py [album] [dusk] [dusk-tall]     needs numpy and Pillow

Nobody took these pictures and no place looks like this, so they can be public. The same numbers
always give the same picture.
"""
from __future__ import annotations

import os
import sys

import numpy as np
from PIL import Image, ImageOps

WEB = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PUBLIC = os.path.join(WEB, "src/Folium.Web/wwwroot/pictures")


def colour(text):
    return np.array([int(text[i:i + 2], 16) for i in (1, 3, 5)], float) / 255


def line(rng, width, waves, rough):
    """A ridge from 0 to 1: smooth noise, each octave twice as fine and `rough` times as high."""
    x, total, height = np.arange(width) / width, np.zeros(width), 1.0
    for _ in range(7):
        points = rng.random(int(waves) + 3)
        at = x * waves + rng.random()
        cell = at.astype(int)
        part = at - cell
        part = part * part * (3 - 2 * part)
        total += height * (points[cell] * (1 - part) + points[cell + 1] * part)
        waves, height = waves * 2, height * rough
    return (total - total.min()) / (total.max() - total.min())


def trees(rng, width, size, gap):
    """How far the tops of a row of firs rise above the ground, for each column."""
    top, x = np.zeros(width), np.arange(width)
    at = -size
    while at < width + size:
        tall = size * rng.uniform(.45, 1.15)
        half = tall * rng.uniform(.2, .27)
        near = np.abs(x - at)
        # Branches: the outline steps in and out on its way to the top.
        fir = tall * (1 - near / half) + tall * .045 * np.sin(near * 9.5 / half * 2 + at)
        top = np.maximum(top, np.where(near < half, fir, 0))
        at += gap * size * rng.uniform(.25, 1.5)
    return top


def draw(seed, size, sky, far, close, sun=None, glow="#FFE3B0", glows=1.0, layers=6, horizon=.42, reach=.16,
         mist=.35, firs=(0, 0), stars=0, lake=None, moon=False, snow=False, rough=.46):
    width, height = size
    rng = np.random.default_rng(seed)
    ys, xs = np.mgrid[0:height, 0:width].astype(np.float32)
    down = ys / height
    stops = np.linspace(0, horizon + reach * .8, len(sky))
    image = np.stack([np.interp(down, stops, [colour(c)[i] for c in sky]) for i in range(3)], -1)
    if stars:
        for _ in range(stars):
            x, y, light = rng.integers(2, width - 2), int(rng.random() ** 1.4 * height * horizon), rng.random() ** 3
            image[y:y + 2, x:x + 2] += .25 + .7 * light
    if sun:
        away = np.hypot(xs - sun[0] * width, ys - sun[1] * height) / height
        wide = (np.exp(-(away / .30) ** 1.15) * .62 * glows)[..., None]
        image = image * (1 - wide) + colour(glow) * wide
        edge = np.clip((sun[2] - away) * height / 1.6 + .5, 0, 1)[..., None]
        body = colour(glow) * .35 + .65
        image = image * (1 - edge) + body * edge
        if moon:
            for dx, dy, r in ((-.3, -.2, .34), (.25, .3, .25), (.1, -.45, .16)):
                spot = np.hypot(xs / height - sun[0] * width / height - dx * sun[2],
                                ys / height - sun[1] - dy * sun[2]) / (r * sun[2])
                image -= (np.clip(1.4 - spot, 0, 1) * .07)[..., None] * edge
    # Thin clouds, wider than high.
    cloud = sum(line(rng, width, 3, .5)[None, :] * np.exp(-((down - y) / .012) ** 2)
                for y in rng.uniform(.06, horizon * .9, 5))
    image += (cloud * .055)[..., None] * (colour(glow) if sun else 1)

    fog = image[int(height * min(horizon + .02, .99)), :, :].mean(0)
    for n in range(layers):
        depth = n / max(layers - 1, 1)
        base = horizon + (1.02 - horizon) * depth ** 1.25 * .82
        ridge = (base - line(rng, width, 2.2 + 1.6 * depth, rough) * reach * (1 - .35 * depth)) * height
        if firs[0] and n >= layers - firs[1]:
            ridge -= trees(rng, width, firs[0] * height * (.45 + .55 * (n - layers + firs[1] + 1) / firs[1]), .23)
        cover = np.clip(ys - ridge[None, :] + .5, 0, 1)[..., None]
        tone = colour(far) * (1 - depth) + colour(close) * depth
        below = (ys - ridge[None, :]) / height
        # Air lies in the valleys, and light catches the edge that faces the sun.
        air = np.clip(below / (.20 + .1 * depth), 0, 1)[..., None] * mist * (1 - depth) ** 1.1
        body = tone * (1 - air) + fog * air
        if sun:
            wide = width // 40 * 2 + 1
            slope = np.gradient(np.convolve(np.pad(ridge, wide // 2, "edge"), np.hanning(wide + 2)[1:-1], "valid"))
            slope *= 2 / (wide + 1)
            side = np.clip(slope * np.tanh((xs[0] / width - sun[0]) * 9) * -1.1 + .35, 0, 1)
            near = np.exp(-np.abs(xs[0] / width - sun[0]) * 2.1)
            edge = np.exp(-np.clip(below, 0, 1) / .022) * (side * near)[None, :] * (1 - .55 * depth)
            body = body + (colour(glow) - body) * (edge * .33 * glows)[..., None]
        if snow and n < 2:
            fall = line(rng, width, 40, .7)[None, :] * .05 + .035
            cap = np.clip((fall - below) * 60, 0, 1)[..., None] * (.75 - .25 * n)
            body = body * (1 - cap) + (colour("#EEF3F6") * .8 + fog * .2) * cap
        image = image * (1 - cover) + body * cover
        if lake is not None and n == layers - 1 - lake[1]:
            shore = int(height * lake[0])
            deep = height - shore
            rows = np.clip(shore - 1 - (np.arange(deep) * .92).astype(int), 0, height - 1)
            image[shore:] = image[rows] * .74 + colour(close) * .16
            shake = rng.normal(0, 1, (deep, 1)) * np.linspace(.6, 7, deep)[:, None] * width / 2000
            columns = np.clip(np.arange(width)[None, :] + shake.astype(int), 0, width - 1)
            image[shore:] = np.take_along_axis(image[shore:], columns[..., None].repeat(3, -1), 1)
            image[shore:shore + max(2, height // 500)] += .06
    image += rng.normal(0, .0085, (height, width, 1))
    return Image.fromarray((np.clip(image, 0, 1) * 255).astype(np.uint8))


WIDE = (2000, 1333)
# The four of "Shared albums are coming", in their order.
ALBUM = {
    "noon": dict(seed=23, size=WIDE, sky=["#5C86B8", "#A9C6DC", "#E5E6DC"], far="#7FA0B8", close="#16302F",
                  sun=(.25, .2, .03), glow="#FFF6DC", glows=.7, snow=True, reach=.24, firs=(.12, 2), rough=.55),
    "mist": dict(seed=41, size=WIDE, sky=["#7E9C9E", "#B4C6C0", "#DCE2D6"], far="#8FA9A6", close="#1C302C",
                  sun=(.55, .26, .03), glow="#F8FAEE", glows=.8, mist=.7, firs=(.17, 3)),
    "sunset": dict(seed=11, size=WIDE, sky=["#3B4A6B", "#B9727A", "#F2A66B"], far="#A55C5C", close="#1F1A24",
                  sun=(.68, .36, .042), glow="#FFD9A0", firs=(.10, 2)),
    "moon": dict(seed=62, size=WIDE, sky=["#070B18", "#16233F", "#34506E"], far="#2B4059", close="#070B10",
                  sun=(.74, .2, .045), glow="#DCE8F5", glows=.55, stars=420, moon=True, firs=(.13, 2)),
}
OPEN = {
    # The dusk behind the first words of the page, and its shape on a phone.
    "dusk": dict(seed=208, size=(2560, 1440), sky=["#0F1C1C", "#234443", "#7F9A86", "#F0BC86"], far="#5F7C70", close="#141716",
                 sun=(.73, .46, .030), glow="#FFD3A0", glows=.95, stars=130, firs=(.10, 3), horizon=.50, reach=.17, layers=7),
    "dusk-tall": dict(seed=211, size=(1080, 1920), sky=["#0F1C1C", "#234443", "#7F9A86", "#F0BC86"], far="#5F7C70", close="#141716",
                      sun=(.72, .60, .020), glow="#FFD3A0", glows=.9, stars=90, firs=(.055, 3), horizon=.63, reach=.10, layers=7),
}


def side_by_side(pictures, gap=10, width=1200, height=900):
    """Four pictures as one, each cut to its part from the middle."""
    whole = Image.new("RGB", (width, height), "#24352D")
    wide, high = (width - gap) // 2, (height - gap) // 2
    for n, picture in enumerate(pictures):
        part = ImageOps.fit(picture, (wide, high), Image.LANCZOS, centering=(.8 if n == 3 else .5, .5)) # with the moon
        whole.paste(part, (n % 2 * (wide + gap), n // 2 * (high + gap)))
    return whole


def main():
    wanted = set(sys.argv[1:])
    os.makedirs(PUBLIC, exist_ok=True)
    if not wanted or "album" in wanted:
        side_by_side([draw(**how) for how in ALBUM.values()]).save(os.path.join(PUBLIC, "album.webp"), quality=84, method=6)
    for name, how in OPEN.items():
        if not wanted or name in wanted:
            draw(**how).save(os.path.join(PUBLIC, name + ".webp"), quality=82, method=6)


if __name__ == "__main__":
    main()
