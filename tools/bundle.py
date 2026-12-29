"""Makes the app that somebody opens with a double click, closed off by macOS, and tries it (ADR 028).

  python3 -B tools/app.py --install      build it and put it into ~/Applications
  python3 -B tools/bundle.py --try       build it under another name and use it with made up photos (macOS)

macOS lets the app read the one folder that somebody picks. It is signed for this Mac only.
"""
from __future__ import annotations

import argparse
import ctypes
import hashlib
import json
import os
import plistlib
import secrets
import shutil
import subprocess
import sys
import tempfile
import time

import app as builder
import first_look
import hand

TREE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PARTS = os.path.join(TREE, "apps", "macos", "Bundle")
ICON = os.path.join(PARTS, "Folium.png")
NAME, REHEARSAL = "me.folium.app", "me.folium.rehearsal."
TARGET = os.path.join(os.path.expanduser("~"), "Applications", "Folium.app")
MARK = first_look.MARK


def quiet(*command, **options):
    return subprocess.run(command, check=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, **options).stdout


def about(name):
    with open(os.path.join(PARTS, name), "rb") as f:
        return plistlib.load(f)


def make(folder, kind, identifier=NAME):
    """The whole app in this folder: Folium, the service that starts the developer, the developer, and the icon."""
    app = os.path.join(folder, "Folium.app")
    contents = os.path.join(app, "Contents")
    service = os.path.join(contents, "XPCServices", identifier + ".develop.xpc")
    inside = os.path.join(service, "Contents")
    for place in ("MacOS", "Resources"):
        os.makedirs(os.path.join(contents, place))
    for place in ("MacOS", "Helpers"):
        os.makedirs(os.path.join(inside, place))
    built = os.path.join(builder.PACKAGE, ".build", kind)
    helper = os.path.join(inside, "Helpers", "folium-develop")
    shutil.copy2(os.path.join(built, "FoliumApp"), os.path.join(contents, "MacOS", "Folium"))
    shutil.copy2(os.path.join(built, "FoliumDevelop"), os.path.join(inside, "MacOS", "FoliumDevelop"))
    shutil.copy2(builder.HELPER, helper)
    for name, place, own in (("Info.plist", contents, identifier), ("Service-Info.plist", inside, identifier + ".develop")):
        with open(os.path.join(place, "Info.plist"), "xb") as f:
            plistlib.dump(dict(about(name), CFBundleIdentifier=own), f)
    icon(folder, os.path.join(contents, "Resources", "Folium.icns"))
    # From the inside out, because each signature covers what is in it.
    for path, rights, own in ((helper, "Helper", identifier + ".develop.helper"), (service, "Service", identifier + ".develop"), (app, "Folium", identifier)):
        quiet("codesign", "--force", "--sign", "-", "--identifier", own, "--entitlements", os.path.join(PARTS, rights + ".entitlements"), path)
    quiet("codesign", "--verify", "--deep", "--strict", app)
    for path, rights in ((helper, "Helper"), (service, "Service"), (app, "Folium")):
        given = plistlib.loads(subprocess.run(["codesign", "-d", "--entitlements", "-", "--xml", path], check=True, capture_output=True).stdout)
        if given != about(rights + ".entitlements"):
            sys.exit("FAILED: %s may do something else than it should: %s" % (os.path.basename(path), given))
    return app


def icon(folder, path):
    shapes = os.path.join(folder, "Folium.iconset")
    os.mkdir(shapes)
    for size in (16, 32, 128, 256, 512):
        for scale, more in ((1, ""), (2, "@2x")):
            quiet("sips", "-z", str(size * scale), str(size * scale), ICON, "--out", os.path.join(shapes, "icon_%dx%d%s.png" % (size, size, more)))
    quiet("iconutil", "-c", "icns", shapes, "-o", path)
    shutil.rmtree(shapes)


def install(kind):
    """Puts the app into the Applications of this person. What Folium keeps is elsewhere, and stays."""
    if os.path.lexists(TARGET):
        try:
            with open(os.path.join(TARGET, "Contents", "Info.plist"), "rb") as f:
                owner = plistlib.load(f).get("CFBundleIdentifier")
        except (OSError, plistlib.InvalidFileException):
            owner = None
        if owner != NAME:
            sys.exit("FAILED: %s is another app, so it stays. Move it away and try again." % TARGET)
        if subprocess.run(["pgrep", "-f", os.path.join(TARGET, "Contents", "MacOS")], stdout=subprocess.DEVNULL).returncode == 0:
            sys.exit("FAILED: Folium is open. Quit it with Command-Q and try again.")
    os.makedirs(os.path.dirname(TARGET), exist_ok=True)
    # On the same disk, so that the old app makes way at once and only for a whole new one.
    with tempfile.TemporaryDirectory(prefix=".folium-", dir=os.path.dirname(TARGET)) as work:
        new = make(work, kind)
        if os.path.lexists(TARGET):
            os.rename(TARGET, os.path.join(work, "before.app"))
        try:
            os.rename(new, TARGET)
        except OSError:
            if os.path.lexists(os.path.join(work, "before.app")):
                os.rename(os.path.join(work, "before.app"), TARGET)
            raise
    print("Folium is in %s. Open it with a double click." % TARGET)


# MARK: Trying it

def may(process, what, path=None):
    """Whether macOS would let a running program do this. Nothing is done."""
    system = ctypes.CDLL("/usr/lib/libSystem.dylib")
    system.sandbox_check.argtypes = [ctypes.c_int, ctypes.c_char_p, ctypes.c_int]
    # 1 stands for a path, and the high bit for not writing the question into the log of the Mac.
    kind = 0x40000000 | (1 if path else 0)
    more = [ctypes.c_char_p(os.path.realpath(path).encode())] if path else []
    return system.sandbox_check(process, what.encode(), kind, *more) == 0


def running(app, program="/Contents/MacOS/Folium"):
    """The number of a program of this app that runs, by the file that macOS started. `pgrep` misses the one of a service."""
    system = ctypes.CDLL("/usr/lib/libproc.dylib")
    numbers, path = (ctypes.c_int * 8192)(), ctypes.create_string_buffer(4096)
    for number in numbers[:system.proc_listallpids(numbers, ctypes.sizeof(numbers))]:
        if system.proc_pidpath(number, path, len(path)) > 0:
            of = os.fsdecode(path.value)
            if of.startswith(app + "/") and of.endswith(program):
                return number
    return None


CHANGES = ("file-write-data", "file-write-create", "file-write-unlink", "file-write-mode", "file-write-times", "file-write-xattr", "file-write-flags")


def powers(app, folder):
    """What the three programs can do that they must not, asked while all of them run. If one is not there, its name."""
    names = {"Folium": "/Contents/MacOS/Folium", "the service": "/MacOS/FoliumDevelop", "the developer": "/Helpers/folium-develop"}
    numbers = {name: running(app, path) for name, path in names.items()}
    missing = [name for name, number in numbers.items() if number is None]
    if missing:
        return "NOT ASKED, because this never ran: " + ", ".join(missing)
    photo, wrong = os.path.join(folder, "DSCF0001.JPG"), []
    for name, number in numbers.items():
        for path in (folder, photo, os.path.join(folder, "Trip"), os.path.join(os.path.expanduser("~"), "Desktop")):
            wrong += ["%s: %s at %s" % (name, what, os.path.basename(path)) for what in CHANGES if may(number, what, path)]
        if may(number, "network-outbound"):
            wrong.append(name + ": goes online")
        if may(number, "file-read-data", photo) != (name == "Folium"):
            wrong.append(name + (": cannot read the folder" if name == "Folium" else ": reads the folder"))
    # The question itself has to work. This program is in no sandbox.
    if not may(os.getpid(), CHANGES[0], photo):
        wrong.append("macOS does not answer what a program may do")
    return wrong


def use(app, folder, steps, picks, keep=None):
    """Opens the app like somebody who double clicks it, answers its folder dialog, and returns what it said."""
    with tempfile.TemporaryDirectory(prefix="folium-said-") as work:
        unseen = []
        said, asked, wrong, end = os.path.join(work, "said"), False, "", time.monotonic() + 150
        opened = subprocess.Popen(["open", "-n", "-W", "--stdout", said, "--stderr", os.path.join(work, "errors"), app, "--args", "--accept", json.dumps(steps)])
        try:
            while opened.poll() is None and time.monotonic() < end:
                text = open(said, errors="replace").read() if os.path.exists(said) else ""
                if picks and not asked and "FOLIUM-PICKS" in text:
                    asked = True
                    if not answer(folder, running(app), keep):
                        unseen = ["Folium was not in front, so nobody answered its folder dialog"]
                        break
                if isinstance(wrong, str):
                    wrong = powers(app, folder)
                time.sleep(0.1)
        finally:
            number = running(app)
            if number:
                look_at_it(keep, "stuck")
                os.kill(number, 9)
            opened.wait(timeout=20)
        text = open(said, errors="replace").read() if os.path.exists(said) else ""
        with open(os.path.join(work, "errors"), errors="replace") as f:
            errors = f.read().strip()
    reports = [json.loads(line.split(" ", 1)[1]) for line in text.splitlines() if line.startswith("FOLIUM-REPORT ")]
    problems = [line for line in text.splitlines() if line.startswith("FOLIUM-PROBLEM")]
    problems += unseen
    if "FOLIUM-DONE" not in text:
        problems.append("it did not get to the end. " + errors[-600:])
    return reports, problems, wrong


def look_at_it(keep, name):
    """A picture of the whole screen. Only where nobody works, because it shows everything."""
    if keep:
        subprocess.run(["screencapture", "-x", os.path.join(keep, "%s-%s.png" % (time.strftime("%H%M%S"), name))])


def answer(folder, process, keep):
    """Types the path into the dialog of macOS. Go to Folder opens with Shift-Command-G. Returns whether it could.
    A key goes to whatever is in front, and that could be a message that somebody is writing."""
    for number, (pause, act) in enumerate(((2, lambda: hand.press("g", shift=True, command=True)), (1.5, lambda: hand.type_in(folder)),
                       (1.5, lambda: hand.press("return")), (1.5, lambda: hand.press("return")))):
        time.sleep(pause)
        look_at_it(keep, "key-%d" % number)
        if process is None or hand.in_front() != process:
            return False
        act()
    time.sleep(2 if keep else 0)
    look_at_it(keep, "answered")
    return True


def checksums(folder):
    found = {}
    for base, _, names in os.walk(folder):
        for name in names:
            path = os.path.join(base, name)
            state = os.lstat(path)
            with open(path, "rb") as f:
                found[path] = hashlib.sha256(f.read()).hexdigest(), state.st_mtime_ns, state.st_mode
    return found


def rehearse(kind, keep=None):
    """The first start, everything that is promised about it, and the second start. All photos are made here."""
    if not hand.is_allowed():
        sys.exit("NOT VERIFIED: nobody lets this program press keys, so it cannot answer the folder dialog.")
    failed = []

    def expect(what, is_so):
        print("  %-9s %s" % ("ok" if is_so else "FAILED", what), flush=True)
        if not is_so:
            failed.append(what)

    with tempfile.TemporaryDirectory(prefix="folium-rehearsal-") as work:
        work = os.path.realpath(work)
        folder = os.path.join(work, "Holidays")
        os.mkdir(folder)
        first_look.make_up(folder)
        open(os.path.join(folder, MARK), "xb").close()
        # Folium waits with a file that has just changed.
        for base, _, names in os.walk(folder):
            for name in names:
                os.utime(os.path.join(base, name), (1_790_000_000, 1_790_000_000))
        before = checksums(folder)
        app = make(work, kind, REHEARSAL + secrets.token_hex(4))
        find = [["click", "search"], ["type", "DSCF0004"], ["key", "return"], ["wait"], ["click", "cell-0"], ["wait"]]
        reports, problems, wrong = use(app, folder, [["wait-for-drive"], ["wait"], ["report"], *find, ["key", "4"], ["wait"],
                                                     ["click", "rail-edit"], ["wait"], ["report"], ["stay", 6]], picks=True, keep=keep)
        expect("the first start ends well" + "".join("\n            " + problem for problem in problems), not problems)
        if len(reports) == 2:
            expect("all 10 photos of the picked folder are there, and the folder has its name", reports[0]["total"] == 10 and "Holidays" in reports[0]["texts"])
            expect("a RAW file is developed by the program behind the service", reports[1].get("edit-state") == "ready")
            expect("no word says that a photo is archived", not any("erified" in text or "Archive" in text for text in reports[0]["texts"]))
        expect("Folium can only read the folder, and the other two cannot even do that: %s"
               % ("nothing else was allowed" if wrong == [] else wrong), wrong == [])
        reports, problems, _ = use(app, folder, [["wait-for-drive"], ["wait"], *find, ["report"]], picks=False, keep=keep)
        expect("the second start opens the folder by itself" + "".join("\n            " + problem for problem in problems), not problems)
        if len(reports) == 1:
            expect("the stars are still there", reports[0].get("lead-rating") == 4)
        expect("the folder is the same, byte for byte, with its dates", checksums(folder) == before)
    if failed:
        sys.exit("FAILED: %d of what the app promises" % len(failed))
    print("The app did what it promises, with made up photos.")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--try", action="store_true", dest="tries")
    parser.add_argument("--release", action="store_true", help="as it is built for real photos")
    parser.add_argument("--kept-helper", action="store_true", help="take the helper that is there")
    parser.add_argument("--keep", help="put pictures of the whole screen into this folder. Only where nobody works")
    args = parser.parse_args()
    if not args.tries:
        parser.error("--try, or python3 -B tools/app.py --install")
    if sys.platform != "darwin":
        sys.exit("NOT VERIFIED: this needs a Mac.")
    kind = "release" if args.release else "debug"
    builder.build(args.kept_helper, args.release)
    builder.build_window(kind)
    if args.keep:
        os.makedirs(args.keep, exist_ok=True)
    rehearse(kind, args.keep)


if __name__ == "__main__":
    try:
        main()
    except subprocess.CalledProcessError as error:
        sys.exit("FAILED: %s\n%s" % (" ".join(error.cmd), error.stdout or ""))
