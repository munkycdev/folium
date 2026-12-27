"""Makes the list of place names inside the app from the files of GeoNames.

  python3 -B tools/places.py FOLDER      FOLDER holds allCountries.zip, admin1CodesASCII.txt and
                                         countryInfo.txt of https://download.geonames.org/export/dump/

GeoNames gives its data under CC BY 4.0, and the app names it in About. The result is
crates/folium-catalog/src/places/list.bin, which places.rs describes and reads. A newer list
changes names, so it is made only on purpose (ADR 025).
"""
from __future__ import annotations

import io
import os
import struct
import sys
import zipfile
from collections import defaultdict

TREE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RESULT = os.path.join(TREE, "crates/folium-catalog/src/places/list.bin")

# The kinds that places.rs has a reach for, by their number there.
KINDS = {code: number for number, codes in {
    1: "BCH BCHS", 2: "FLLS OVF", 3: "LK", 4: "ISL", 5: "CAPE", 6: "BAY", 7: "FJD", 8: "MT PK VLC",
    9: "RDGE PASS", 10: "GLCR CNYN", 11: "DSRT", 12: "FRST", 13: "PRK RESN",
    14: "CSTL RUIN ANS ARCH MNMT RK", 15: "ZOO GDN AMUS",
}.items() for code in codes.split()}
# Settlements begin here, one number for each step of inhabitants.
SETTLEMENT = 32
STEPS = [1, 1_000, 10_000, 50_000, 200_000, 1_000_000]
TOWNS = set("PPL PPLA PPLA2 PPLA3 PPLA4 PPLC PPLG PPLS PPLL".split())
# Where every settlement without a known number of inhabitants is kept. Elsewhere there are
# millions, and one stands for a quarter of a degree.
FULL = {"US", "CA"}
# Of these there are most, and few that anybody knows. Of neighbours within a twentieth of a
# degree the one with the most names in other languages stays.
CROWDED = {KINDS["LK"], KINDS["ISL"], KINDS["MT"], KINDS["FRST"]}


def read(folder):
    with zipfile.ZipFile(os.path.join(folder, "allCountries.zip")) as archive:
        with archive.open("allCountries.txt") as raw:
            for line in io.TextIOWrapper(raw, "utf-8"):
                row = line.split("\t")
                if row[7] in KINDS or row[7] in TOWNS:
                    yield row


def tidy(name):
    for start in ("City of ", "Town of ", "Village of "):
        if name.startswith(start):
            name = name[len(start):]
    return name


def choose(folder):
    """Latitude, longitude, kind, country, region and name of all that is kept."""
    kept, unknown, crowd = [], [], {}
    settled = set()
    for row in read(folder):
        name = tidy(row[1])
        if not name or "(historical)" in name or len(name.encode()) > 80:
            continue
        latitude, longitude, country = float(row[4]), float(row[5]), row[8]
        region = "%s.%s" % (country, row[10])
        if row[7] in KINDS:
            kind = KINDS[row[7]]
            entry = (latitude, longitude, kind, country, region, name)
            if kind in CROWDED:
                cell = (kind, round(latitude * 20), round(longitude * 20))
                known = row[3].count(",") + bool(row[3])
                if cell not in crowd or (known, entry) > crowd[cell]:
                    crowd[cell] = (known, entry)
            else:
                kept.append(entry)
            continue
        people = int(row[14] or 0)
        entry = (latitude, longitude, SETTLEMENT + sum(people >= s for s in STEPS), country, region, name)
        if people or country in FULL:
            kept.append(entry)
            settled.add((round(latitude * 4), round(longitude * 4)))
        else:
            unknown.append(entry)
    for entry in sorted(unknown):
        cell = (round(entry[0] * 4), round(entry[1] * 4))
        if cell not in settled:
            settled.add(cell)
            kept.append(entry)
    return kept + [entry for _known, entry in crowd.values()]


def main():
    folder = sys.argv[1]
    kept = choose(folder)
    countries, regions = {}, {}
    with open(os.path.join(folder, "countryInfo.txt"), encoding="utf-8") as f:
        for line in f:
            if not line.startswith("#"):
                row = line.split("\t")
                countries[row[0]] = row[4]
    with open(os.path.join(folder, "admin1CodesASCII.txt"), encoding="utf-8") as f:
        for line in f:
            row = line.split("\t")
            regions[row[0]] = row[1]
    areas, numbers = [("", "")], {}
    cells = defaultdict(list)
    for latitude, longitude, kind, country, region, name in kept:
        area = (regions.get(region, ""), countries.get(country, ""))
        if area not in numbers:
            numbers[area] = len(areas)
            areas.append(area)
        north, east = min(int(latitude + 90), 179), min(int(longitude + 180), 359)
        fine = [min(int((value % 1) * 65536), 65535) if whole < top else 65535 for value, whole, top in
                [(latitude + 90, int(latitude + 90), 180), (longitude + 180, int(longitude + 180), 360)]]
        text = name.encode()
        cells[north * 360 + east].append(struct.pack("<HHHBB", *fine, numbers[area], kind, len(text)) + text)
    body, starts = bytearray(), []
    for cell in range(180 * 360):
        starts.append(len(body))
        for record in sorted(cells.get(cell, [])):
            body += record
    starts.append(len(body))
    names = bytearray()
    for region, country in areas:
        for text in (region.encode(), country.encode()):
            names += bytes([len(text)]) + text
    head = struct.pack("<4sII", b"FPL1", len(areas), len(names))
    with open(RESULT, "wb") as f:
        f.write(head + names + struct.pack("<%dI" % len(starts), *starts) + body)
    print("%d places in %.1f MB" % (len(kept), os.path.getsize(RESULT) / 1e6))


if __name__ == "__main__":
    main()
