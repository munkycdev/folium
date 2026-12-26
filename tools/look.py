"""Holds the running Mac app to docs/acceptance: where things are, their colours,
and what real clicks and key presses do.

  python3 -B tools/look.py               every screen
  python3 -B tools/look.py --only sort   some checks, by their names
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
import glob
import json
import os
import plistlib
import shutil
import struct
import subprocess
import sys
import tempfile
import zlib

TREE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
APP = os.path.join(TREE, "apps", "macos", ".build", "debug", "FoliumApp")
SPECS = os.path.join(TREE, "docs", "acceptance", "*.json")
NEAR, TEXT_NEAR, SHADE = 2.0, 9.0, 6
# With a mouse attached, scroll bars take room from the photos. The mockup has none.
CALM = ["-AppleShowScrollBars", "WhenScrolling"]
# On a runner the pointer rests on the menu bar, where no window gets it.
if os.environ.get("CI"):
    # AppKit reads options in pairs. One without a value would make a file name of the next.
    CALM += ["--pointer", "moves"]


NEEDS_FRONT = {"drag", "drag-across", "drag-by", "drag-hold", "hover"}
NOT_DONE = "NOT VERIFIED: "
NOT_IN_FRONT = "Folium was not in front"
BEHIND = False
KEEP = None


def lend_hands(app, said, done):
    import ctypes, ctypes.util, time
    G = ctypes.CDLL(ctypes.util.find_library("ApplicationServices"))
    class Point(ctypes.Structure): _fields_ = [("x", ctypes.c_double), ("y", ctypes.c_double)]
    G.CGEventCreateMouseEvent.restype = ctypes.c_void_p
    G.CGEventCreateMouseEvent.argtypes = [ctypes.c_void_p, ctypes.c_uint32, Point, ctypes.c_uint32]
    G.CGEventPost.argtypes = [ctypes.c_uint32, ctypes.c_void_p]
    G.CGEventSetFlags.argtypes = [ctypes.c_void_p, ctypes.c_uint64]
    G.CGEventSetIntegerValueField.argtypes = [ctypes.c_void_p, ctypes.c_uint32, ctypes.c_int64]
    G.CFRelease.argtypes = [ctypes.c_void_p]
    G.CGPreflightPostEventAccess.restype = ctypes.c_bool
    if not getattr(lend_hands, "told", False):
        print("HANDS allowed:", G.CGPreflightPostEventAccess(), flush=True); lend_hands.told = True
    end, at, rest = time.time() + 90, 0, ""
    while app.poll() is None:
        if time.time() > end:
            app.kill()
            raise subprocess.TimeoutExpired("open", 90)
        if os.path.exists(said):
            with open(said, errors="replace") as f:
                f.seek(at); new = f.read(); at = f.tell()
            lines = (rest + new).split("\n"); rest = lines.pop()
            for line in lines:
                if line.startswith("FOLIUM-HAND "):
                    kind, x, y, count, control = line.split()[1:]
                    event = G.CGEventCreateMouseEvent(None, int(kind), Point(float(x), float(y)), 1 if kind in "34" else 0)
                    G.CGEventSetIntegerValueField(event, 1, int(count))
                    if control == "1": G.CGEventSetFlags(event, 0x40000)
                    G.CGEventPost(0, event); G.CFRelease(event)
                    with open(done, "a") as f: f.write(".")
        time.sleep(0.003)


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
            done = os.path.join(work, "done")
            open(done, "w").close()
            app = subprocess.Popen(["open", "-n", "-W", "--stdout", said, os.path.dirname(contents), "--args"] + options + ["--hands", done])
            lend_hands(app, said, done)
        except subprocess.TimeoutExpired:
            # `open` ends, but the app that it started does not.
            subprocess.run(["pkill", "-f", os.path.join(contents, "MacOS", "FoliumApp")])
            return "FOLIUM-PROBLEM the app did not finish within 90 seconds"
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
    if is_front:
        said = in_front(options)
    else:
        try:
            said = subprocess.run([APP] + options, text=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                                  timeout=90).stdout
        except subprocess.TimeoutExpired:
            said = "FOLIUM-PROBLEM the app did not finish within 90 seconds"
    tagged = [line.split(" ", 1) for line in said.splitlines()
              if line.startswith("FOLIUM-") and " " in line]
    problems = [text for tag, text in tagged if tag == "FOLIUM-PROBLEM"]
    for tag, text in tagged:
        if tag == "FOLIUM-TRACE":
            print("        | " + text)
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
    width, height, colour = pixels(picture)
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


def judge(path, only):
    with open(path) as f:
        spec = json.load(f)
    name = os.path.splitext(os.path.basename(path))[0]
    results = {}

    def tell(title, problems):
        results[title] = problems
        said = "pass" if not problems else "NOT VERIFIED" if undone(problems) else "FAIL"
        print("  %-28s %s" % (name + "/" + title, said), flush=True)
        for problem in problems:
            print("      " + problem, flush=True)

    if only is None or {"places", "colours"} & set(only):
        reports, pictures, problems = ask(spec["screen"], [["report"], ["picture"]])
        keep(name, pictures)
        report = reports[0] if reports else {}
        window = report.get("window")
        if window != spec["window"]:
            problems.append("the window is %s, not %s" % (window, spec["window"]))
        tell("places", problems + list(misplaced(spec, report)))
        tell("colours", list(miscoloured(spec, pictures[0])) if pictures else ["nothing was drawn"])
    for check in spec["checks"]:
        if only is None or check["id"] in only:
            tell(check["id"], behaviour(name, spec, check))
    return results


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
    results = [problems for path in sorted(glob.glob(SPECS))
               for problems in judge(path, args.only).values()]
    missed = sum(1 for problems in results if undone(problems))
    failed = sum(1 for problems in results if problems) - missed
    if not results:
        sys.exit("UI NOT VERIFIED. No such check.")
    if failed:
        sys.exit("UI DOES NOT MATCH: %d of %d checks fail, and %d could not be done"
                 % (failed, len(results), missed))
    if missed:
        sys.exit("UI NOT VERIFIED: %d of %d checks could not be done" % (missed, len(results)))
    print("UI VERIFIED: %d checks pass" % len(results))


if __name__ == "__main__":
    main()
