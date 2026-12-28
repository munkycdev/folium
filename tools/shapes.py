"""Makes the shapes of the offline map from the files of Natural Earth.

  python3 -B tools/shapes.py FOLDER      FOLDER holds these files of the folder geojson of
                                         github.com/nvkelso/natural-earth-vector, version 5.1.2:
                                         land, lakes and admin_0_boundary_lines_land at 10m and
                                         50m, and admin_1_states_provinces_lines at 10m

Natural Earth is in the public domain. The result is crates/folium-catalog/src/atlas/shapes.bin, which
shapes.rs describes and reads.
"""
from __future__ import annotations

import json
import os
import struct
import sys
from collections import defaultdict

TREE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RESULT = os.path.join(TREE, "crates/folium-catalog/src/atlas/shapes.bin")

LAND, WATER, SHORE, BORDER, REGION = range(5)
# Degrees of a cell, and the files for its shapes.
LEVELS = [
    (30, {LAND: "ne_50m_land", WATER: "ne_50m_lakes", BORDER: "ne_50m_admin_0_boundary_lines_land"}),
    (5, {LAND: "ne_10m_land", WATER: "ne_10m_lakes", BORDER: "ne_10m_admin_0_boundary_lines_land",
         REGION: "ne_10m_admin_1_states_provinces_lines"}),
]


def shapes(folder, name):
    """Every ring or line of a file."""
    with open(os.path.join(folder, name + ".geojson"), encoding="utf-8") as f:
        for feature in json.load(f)["features"]:
            geometry = feature["geometry"] or {"type": "None"}
            parts = geometry.get("coordinates", [])
            kind = geometry["type"]
            if kind == "LineString":
                yield parts
            elif kind in ("MultiLineString", "Polygon"):
                yield from parts
            elif kind == "MultiPolygon":
                for polygon in parts:
                    yield from polygon


def between(a, b, axis, at):
    share = (at - a[axis]) / (b[axis] - a[axis])
    point = [a[0] + share * (b[0] - a[0]), a[1] + share * (b[1] - a[1])]
    point[axis] = at
    return point


def half(points, axis, at, below, closed):
    """The parts of a ring or a line on one side. A ring stays one ring."""
    inside = (lambda p: p[axis] <= at) if below else (lambda p: p[axis] >= at)
    if closed:
        found = []
        for a, b in zip([points[-1]] + points[:-1], points):
            if inside(a) != inside(b):
                found.append(between(a, b, axis, at))
            if inside(b):
                found.append(b)
        return [found] if len(found) > 2 else []
    parts, part = [], [points[0]] if inside(points[0]) else []
    for a, b in zip(points, points[1:]):
        if inside(a) != inside(b):
            part.append(between(a, b, axis, at))
        if inside(b):
            part.append(b)
        elif part:
            parts.append(part)
            part = []
    return parts + ([part] if part else [])


def cut(points, closed, size, columns, rows, put):
    """Cuts a shape until each part is in one cell."""
    if not points:
        return
    (left, right), (bottom, top) = columns, rows
    if right - left == 1 and top - bottom == 1:
        put(left, bottom, points)
        return
    axis = 0 if right - left >= top - bottom else 1
    first, last = columns if axis == 0 else rows
    middle = (first + last) // 2
    at = middle * size - (180 if axis == 0 else 90)
    least, most = min(p[axis] for p in points), max(p[axis] for p in points)
    for below in (True, False):
        side = (first, middle) if below else (middle, last)
        inner = (side, rows) if axis == 0 else (columns, side)
        if (least >= at) if below else (most <= at):
            continue
        whole = most <= at if below else least >= at
        for part in [points] if whole else half(points, axis, at, below, closed):
            cut(part, closed, size, *inner, put)


def is_edge(a, b):
    """The ends of the world are no shore."""
    return abs(a[0]) > 179.99 and abs(b[0]) > 179.99 or a[1] < -89.9 and b[1] < -89.9


def shores(ring):
    line = [ring[0]]
    for a, b in zip(ring, ring[1:]):
        if is_edge(a, b):
            if len(line) > 1:
                yield line
            line = [b]
        else:
            line.append(b)
    if len(line) > 1:
        yield line


def level(folder, size, files):
    wide, high = 360 // size, 180 // size
    cells = defaultdict(bytes)

    def add(kind, points, closed):
        def put(column, row, part):
            west, south = column * size - 180, row * size - 90
            fine = []
            for x, y in part:
                point = tuple(min(65535, max(0, round((value - start) / size * 65535)))
                              for value, start in ((x, west), (y, south)))
                if not fine or fine[-1] != point:
                    fine.append(point)
            if len(fine) > (2 if closed else 1):
                # A count has two bytes, and a longer line continues where it was cut.
                step = len(fine) if closed else 60000
                assert not closed or step < 65536
                for start in range(0, len(fine), step):
                    piece = fine[max(0, start - 1):start + step]
                    cells[row * wide + column] += struct.pack("<BH", kind, len(piece))
                    cells[row * wide + column] += b"".join(struct.pack("<HH", *p) for p in piece)
        cut(points, closed, size, (0, wide), (0, high), put)

    for kind, name in files.items():
        for shape in shapes(folder, name):
            shape = [p[:2] for p in shape]
            if kind in (LAND, WATER):
                add(kind, shape[:-1], True)
            else:
                add(kind, shape, False)
            if kind == LAND:
                for line in shores(shape):
                    add(SHORE, line, False)
    starts, body = [], bytearray()
    for cell in range(wide * high):
        starts.append(len(body))
        body += cells.get(cell, b"")
    return struct.pack("<%dI" % (len(starts) + 1), *starts, len(body)) + bytes(body)


def main():
    parts = [level(sys.argv[1], size, files) for size, files in LEVELS]
    with open(RESULT, "wb") as f:
        f.write(struct.pack("<4s2I", b"FSH1", *(len(part) for part in parts)) + b"".join(parts))
    print("%.1f MB" % (os.path.getsize(RESULT) / 1e6))


if __name__ == "__main__":
    main()
