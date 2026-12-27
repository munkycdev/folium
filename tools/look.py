"""Holds the running Mac app to docs/acceptance: where things are, their colours,
and what real clicks and key presses do.

  python3 -B tools/look.py               every screen
  python3 -B tools/look.py --only sort   some checks, by their names
  python3 -B tools/look.py --reached rules/save   checks by their full names, and every screen opened once
  python3 -B tools/look.py --part 2/3    every third check, when several Macs share them
  python3 -B tools/look.py --behind      leave the front to somebody who is working
  python3 -B tools/look.py --keep D      keep what each check ends with in the new folder D

The app reports what is on its screen and never judges itself. This file judges.
Nothing here passes unless the app ran, so on another system it says UI NOT VERIFIED.

Folium comes to the front for each check, as it does for a person. With --behind only
those with drags and hovering do, which macOS passes on to nobody else. A locked screen
has no front. A check that could not be done there counts as NOT VERIFIED.
"""
from __future__ import annotations

import argparse
import base64
import json
import os
import plistlib
import shutil
import struct
import subprocess
import sys
import tempfile
import zlib

import hand
import reach

TREE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
APP = os.path.join(TREE, "apps", "macos", ".build", "debug", "FoliumApp")
NEAR, TEXT_NEAR, SHADE = 2.0, 9.0, 6
# With a mouse attached, scroll bars take room from the photos. The mockup has none.
CALM = ["-AppleShowScrollBars", "WhenScrolling"]
# On a runner the pointer rests on the menu bar, where no window gets it.
if os.environ.get("CI"):
    # AppKit reads options in pairs. One without a value would make a file name of the next.
    CALM += ["--pointer", "moves"]
SECONDS = 90


NEEDS_FRONT = {"drag", "drag-across", "drag-by", "drag-hold", "hover"}
NOT_DONE = "NOT VERIFIED: "
NOT_IN_FRONT = "Folium was not in front"
BEHIND = False
KEEP = None


def in_front(options):
    """Runs the app as a person starts it. Only a bundle that `open` starts comes to the front."""
    with tempfile.TemporaryDirectory(prefix="folium-look-") as work:
        contents = os.path.join(work, "Folium.app", "Contents")
        os.makedirs(os.path.join(contents, "MacOS"))
        shutil.copy2(APP, os.path.join(contents, "MacOS", "FoliumApp"))
        with open(os.path.join(contents, "Info.plist"), "wb") as f:
            plistlib.dump({"CFBundleExecutable": "FoliumApp", "CFBundleIdentifier": "folium.look",
                           "CFBundlePackageType": "APPL", "NSHighResolutionCapable": True}, f)
        said = os.path.join(work, "said")
        try:
            command = ["open", "-n", "-W", "--stdout", said, os.path.dirname(contents), "--args"] + options
            if os.environ.get("CI") and hand.is_allowed():
                done = os.path.join(work, "done")
                open(done, "x").close()
                app = subprocess.Popen(command + ["--hand", done])
                hand.lend(app, said, done, SECONDS)
                if app.returncode:
                    raise subprocess.CalledProcessError(app.returncode, command)
            else:
                subprocess.run(command, check=True, timeout=SECONDS)
        except subprocess.TimeoutExpired:
            # `open` ends, but the app that it started does not.
            subprocess.run(["pkill", "-f", os.path.join(contents, "MacOS", "FoliumApp")])
            return "FOLIUM-PROBLEM the app did not finish within %d seconds" % SECONDS
        with open(said) as f:
            return f.read()


def ask(screen, steps):
    """Like `once`. When something else took the front for a moment, it is done again."""
    answer = once(screen, steps)
    return once(screen, steps) if any(NOT_IN_FRONT in problem for problem in answer[2]) else answer


def once(screen, steps):
    """Runs the app once and returns its reports, its picture and its problems."""
    options = CALM + ["--show", screen, "--accept", json.dumps(steps)]
    needs_front = any(step[0] in NEEDS_FRONT for step in steps)
    is_front = needs_front or not BEHIND
    if is_front and is_locked():
        if needs_front:
            return [], [], [NOT_DONE + "the screen is locked"]
        is_front = False
    import time
    began = time.time()
    if is_front:
        said = in_front(options)
    else:
        try:
            said = subprocess.run([APP] + options, text=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                                  timeout=90).stdout
        except subprocess.TimeoutExpired:
            said = "FOLIUM-PROBLEM the app did not finish within 90 seconds"
    ended, at = time.time(), began
    stamps = [line.split()[1:] for line in said.splitlines() if line.startswith("FOLIUM-TIME ")]
    parts = []
    for name, when in stamps + [["ended", ended]]:
        parts.append("%s %.2f" % (name, float(when) - at)); at = float(when)
    print("      TIME %.2f: %s" % (ended - began, ", ".join(parts)), flush=True)
    tagged = [line.split(" ", 1) for line in said.splitlines()
              if line.startswith("FOLIUM-") and " " in line]
    problems = [text for tag, text in tagged if tag == "FOLIUM-PROBLEM"]
    if not any(tag == "FOLIUM-DONE" for tag, _ in tagged) and not problems:
        # What it said last can be cut off.
        problems.append("the app stopped before it had finished")
        tagged = tagged[:-1]
    reports = [json.loads(text) for tag, text in tagged if tag == "FOLIUM-REPORT"]
    pictures = [base64.b64decode(text) for tag, text in tagged if tag == "FOLIUM-SNAPSHOT"]
    if not reports:
        problems.append("the app did not report")
    if is_front and not problems and not all(report["front"] for report in reports):
        problems = [NOT_DONE + NOT_IN_FRONT + " (%s)" % "; ".join(
            sorted({report["in-front"] for report in reports if not report["front"]}))]
    return reports, pictures, problems


def pixels(png):
    """The colours of a PNG with 8 bits a channel, by position."""
    at, packed = 8, b""
    while at < len(png):
        size, kind = struct.unpack(">I4s", png[at:at + 8])
        data = png[at + 8:at + 8 + size]
        if kind == b"IHDR":
            width, height, depth, colour, _, _, interlaced = struct.unpack(">IIBBBBB", data)
            if depth != 8 or colour not in (2, 6) or interlaced:
                raise ValueError("an unexpected kind of PNG")
        elif kind == b"IDAT":
            packed += data
        at += size + 12
    channels = 3 if colour == 2 else 4
    stride, raw = width * channels, zlib.decompress(packed)
    rows, before = [], bytearray(stride)
    for y in range(height):
        start = y * (stride + 1)
        row = bytearray(raw[start + 1:start + 1 + stride])
        for i in range(stride):
            left = row[i - channels] if i >= channels else 0
            corner = before[i - channels] if i >= channels else 0
            up, how = before[i], raw[start]
            if how == 1:
                row[i] = (row[i] + left) & 255
            elif how == 2:
                row[i] = (row[i] + up) & 255
            elif how == 3:
                row[i] = (row[i] + (left + up) // 2) & 255
            elif how == 4:
                guess = left + up - corner
                _, _, value = min((abs(guess - left), 0, left), (abs(guess - up), 1, up),
                                  (abs(guess - corner), 2, corner))
                row[i] = (row[i] + value) & 255
        rows.append(row)
        before = row
    return width, height, lambda x, y: tuple(rows[y][x * channels:x * channels + 3])


def misplaced(spec, report):
    parts = report.get("parts", {})
    for name, wanted in spec["parts"].items():
        found = parts.get(name)
        # The width of a text depends on the font, and what follows it moves along.
        near = [TEXT_NEAR, NEAR, TEXT_NEAR, NEAR] if name in spec["text"] else [NEAR] * 4
        if not found:
            yield "%s is not there" % name
        elif any(abs(a - b) > n for a, b, n in zip(found, wanted, near)):
            yield "%s is at %s, not at %s" % (name, found, wanted)


def miscoloured(spec, picture):
    import time
    began = time.time()
    width, height, colour = pixels(picture)
    print("      PIXELS %dx%d %.2f" % (width, height, time.time() - began), flush=True)
    scale = width / spec["window"][0]
    if height < spec["window"][1] * scale:
        yield "the picture is cut off at %d of %d" % (height / scale, spec["window"][1])
        return
    for name, (x, y, wanted) in spec["colours"].items():
        # A screen with one pixel for each point can draw a thin line one row further.
        rows = (0, 1, -1) if name == "rule" and scale < 2 else (0,)
        drawn = [colour(int(x * scale), int(y * scale) + row) for row in rows]
        found = drawn[0]
        if all(any(abs(a - int(wanted[i:i + 2], 16)) > SHADE for a, i in zip(one, (1, 3, 5))) for one in drawn):
            yield "%s is #%02X%02X%02X, not %s" % ((name,) + found + (wanted,))


def surprises(expected, state, start):
    """What differs from an expectation. `part:` asks whether something is on screen, `at:`
    where it is, `y:` how far down, and `text:` whether anything says these words. `null` stands for any number."""
    for name, wanted in expected.items():
        kind, _, part = name.partition(":")
        if kind == "part":
            found = part in state["parts"]
        elif kind in ("at", "y"):
            found = state["parts"].get(part)
            wanted = wanted if kind == "at" else [None, wanted, None, None]
            if not found or any(w is not None and abs(f - w) > NEAR for f, w in zip(found, wanted)):
                yield "%s is at %s, not at %s" % (part, found, wanted)
            continue
        elif kind == "text":
            found = any(part in text for text in state["texts"])
        elif kind == "width":
            found = state["parts"].get(part, [0, 0, 0, 0])[2]
        else:
            found = state.get(name)
        if isinstance(wanted, dict):
            (how, value), = wanted.items()
            base = start.get(name)
            if how == "same-as":
                good, wanted = found == state.get(value), state.get(value)
            elif found is None or how != "at-least" and base is None:
                good = False
            elif how == "at-least":
                good = found >= value
            elif how == "fewer-by-at-least":
                good = found <= base - value
            elif how == "more-by-at-least":
                good = found >= base + value
            else:
                good = found - base == {"more-by": value, "less-by": -value}[how]
        else:
            good = found == wanted
        if not good:
            yield "%s is %s, not %s" % (name, json.dumps(found), json.dumps(wanted))


def keep(name, pictures):
    """Numbers can all be right while a page looks wrong, so somebody has to see it too."""
    if KEEP and pictures:
        with open(os.path.join(KEEP, name + ".png"), "xb") as f:
            f.write(pictures[-1])


def behaviour(name, spec, check):
    steps = [step for step in check["do"] if step[0] != "expect"]
    # One report before the first step, and one wherever something is expected.
    plan, wanted = [["report"]], []
    for step in check["do"] + [["expect", check["expect"]]]:
        plan.append(["report"] if step[0] == "expect" else step)
        if step[0] == "expect":
            wanted.append(step[1])
    if "colours" in check or KEEP:
        plan.append(["picture"])
    reports, pictures, problems = ask(check.get("screen", spec["screen"]), plan)
    keep(name + "-" + check["id"], pictures)
    if "colours" in check:
        problems += (list(miscoloured({"window": spec["window"], "colours": check["colours"]}, pictures[0]))
                     if pictures else ["nothing was drawn"])
    if len(reports) == len(wanted) + 1:
        for expected, state in zip(wanted, reports[1:]):
            problems += surprises(expected, state, reports[0])
    elif not problems:
        problems.append("%d of %d steps were done" % (len(reports) - 1, len(steps)))
    return problems


def judge(name, spec, check):
    """Does one thing: opens the screen and compares it with the mockup, or does one of its checks."""
    if check:
        return [tell(name, check["id"], behaviour(name, spec, check))]
    reports, pictures, problems = ask(spec["screen"], [["report"], ["picture"]])
    keep(name, pictures)
    report = reports[0] if reports else {}
    window = report.get("window")
    if window != spec["window"]:
        problems.append("the window is %s, not %s" % (window, spec["window"]))
    return [tell(name, "places", problems + list(misplaced(spec, report))),
            tell(name, "colours", list(miscoloured(spec, pictures[0])) if pictures else ["nothing was drawn"])]


def tell(name, title, problems):
    said = "pass" if not problems else "NOT VERIFIED" if undone(problems) else "FAIL"
    print("  %-28s %s" % (name + "/" + title, said), flush=True)
    for problem in problems:
        print("      " + problem, flush=True)
    return problems


def undone(problems):
    return any(problem.startswith(NOT_DONE) for problem in problems)


def is_locked():
    """macOS passes on no drags and no hovering while the screen is locked."""
    session = subprocess.run(["ioreg", "-n", "Root", "-d1"], text=True, stdout=subprocess.PIPE)
    return '"CGSSessionScreenIsLocked"=Yes' in session.stdout.replace(" ", "")


def main():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--only", metavar="CHECK", nargs="+")
    parser.add_argument("--reached", metavar="SCREEN/CHECK", nargs="*")
    parser.add_argument("--part", metavar="I/N", default="1/1")
    parser.add_argument("--behind", action="store_true")
    parser.add_argument("--keep", metavar="FOLDER")
    args = parser.parse_args()
    global BEHIND, KEEP
    BEHIND, KEEP = args.behind, args.keep
    if KEEP and sys.platform == "darwin":
        os.makedirs(KEEP)
    if sys.platform != "darwin":
        print("UI NOT VERIFIED. This needs macOS.")
        return
    specs = reach.specs()
    unknown = set(args.reached or []) - {reach.id_of(unit) for unit in reach.units(specs)}
    if unknown:
        sys.exit("UI NOT VERIFIED. No such check: " + " ".join(sorted(unknown)))
    # The names of all checks, where the first look at a screen goes by "places" or "colours".
    todo = [(name, check) for name, check in reach.units(specs, args.reached)
            if args.only is None or set(args.only) & ({check["id"]} if check else {"places", "colours"})]
    results = [problems for name, check in reach.share(todo, args.part)
               for problems in judge(name, specs[name], check)]
    missed = sum(1 for problems in results if undone(problems))
    failed = sum(1 for problems in results if problems) - missed
    if not results:
        sys.exit("UI NOT VERIFIED. No such check.")
    if failed:
        sys.exit("UI DOES NOT MATCH: %d of %d checks fail, and %d could not be done"
                 % (failed, len(results), missed))
    if missed:
        sys.exit("UI NOT VERIFIED: %d of %d checks could not be done" % (missed, len(results)))
    whole = "" if len(todo) == len(reach.units(specs)) else ", of those that were asked for only"
    print("UI VERIFIED%s: %d checks pass%s"
          % ("" if args.part == "1/1" else " in part " + args.part, len(results), whole))


if __name__ == "__main__":
    main()
