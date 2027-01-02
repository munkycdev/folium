"""Makes the app that somebody opens with a double click, closed off by macOS, and tries it (ADR 028).

  python3 -B tools/app.py --install      build it and put it into ~/Applications
  python3 -B tools/bundle.py --try       build it under another name and use it with made up photos (macOS)

macOS lets the app read the one folder that somebody picks, and only the two parts for the map and the one for shared albums
go online. It is signed for this Mac only.
"""
from __future__ import annotations

import argparse
import contextlib
import ctypes
import hashlib
import json
import math
import os
import plistlib
import re
import secrets
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
import time

import app as builder
import first_look
import hand
import look
import made_up_map

sys.path.append(os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "guard"))
import boundaries

TREE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PARTS = os.path.join(TREE, "apps", "macos", "Bundle")
ICON = os.path.join(PARTS, "Folium.png")
NAME, REHEARSAL = "me.folium.app", "me.folium.rehearsal."
TARGET = os.path.join(os.path.expanduser("~"), "Applications", "Folium.app")
MARK = first_look.MARK
# What macOS may let each program do stands in the guard, and only there.
RIGHTS = boundaries.SIGNED


def quiet(*command, **options):
    return subprocess.run(command, check=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, **options).stdout


def about(name):
    with open(os.path.join(PARTS, name), "rb") as f:
        return plistlib.load(f)


# The files of the page with the map (ADR 033).
PAGE = os.path.join(PARTS, "Relief")


def make(folder, kind, identifier=NAME, more_page=""):
    """The whole app in this folder: Folium, its five services, the program that develops photos in one of them, the part that
    draws the map with relief, and the icon. `more_page` is what a rehearsal adds to the page of the map."""
    app = os.path.join(folder, "Folium.app")
    contents = os.path.join(app, "Contents")
    built = os.path.join(builder.PACKAGE, ".build", kind)
    # Each program with what is signed for it, from the inside out, because a signature covers what is in it.
    signed = []

    def put(name, place, kept="MacOS", under=None, source=built):
        os.makedirs(os.path.join(place, kept), exist_ok=True)
        shutil.copy2(os.path.join(source, name), os.path.join(place, kept, under or name))

    def tell(place, name, **own):
        """What a part says about itself. Without a value nothing is said."""
        with open(os.path.join(place, "Info.plist"), "xb") as f:
            plistlib.dump({key: value for key, value in dict(about(name), **own).items() if value is not None}, f)

    for name, last in (("FoliumDevelop", ".develop"), ("FoliumMap", ".map"), ("FoliumSend", ".send"), ("FoliumSave", ".save"), ("FoliumFaces", ".faces")):
        service = os.path.join(contents, "XPCServices", identifier + last + ".xpc")
        inside = os.path.join(service, "Contents")
        put(name, inside)
        if name == "FoliumMap":
            # Without the times at which it was compiled it only changes with its code. macOS asks for the password of
            # the Mac before a changed program may read the key that the last one stored.
            quiet("strip", "-S", os.path.join(inside, "MacOS", name))
        more = {}
        if name == "FoliumMap":
            # Otherwise macOS gives it a session of its own, without the Keychain of the person.
            more["XPCService"] = {"ServiceType": "Application", "JoinExistingSession": True}
        if name == "FoliumSave":
            # It shows a window, and a window needs this.
            more["XPCService"] = {"ServiceType": "Application", "RunLoopType": "NSRunLoop"}
        tell(inside, "Service-Info.plist", CFBundleIdentifier=identifier + last, CFBundleExecutable=name, CFBundleName=name, **more)
        if name == "FoliumDevelop":
            put("folium-develop", inside, "Helpers", source=os.path.dirname(builder.HELPER))
            signed.append((os.path.join(inside, "Helpers", "folium-develop"), "folium-develop", identifier + ".develop.helper"))
        signed.append((service, name, identifier + last))
    relief(os.path.join(contents, "Extensions"), identifier, put, tell, more_page)
    signed.append((os.path.join(contents, "Extensions", "FoliumRelief.appex"), "FoliumRelief", identifier + ".relief"))
    put("FoliumApp", contents, under="Folium")
    tell(contents, "Info.plist", CFBundleIdentifier=identifier)
    os.makedirs(os.path.join(contents, "Resources"))
    icon(folder, os.path.join(contents, "Resources", "Folium.icns"))
    signed.append((app, "FoliumApp", identifier))
    for path, name, own in signed:
        quiet("codesign", "--force", "--sign", "-", "--identifier", own, "--entitlements", os.path.join(PARTS, RIGHTS[name] + ".entitlements"), path)
    quiet("codesign", "--verify", "--deep", "--strict", app)
    for path, name, _ in signed:
        given = plistlib.loads(subprocess.run(["codesign", "-d", "--entitlements", "-", "--xml", path], check=True, capture_output=True).stdout)
        if given != {right: True for right in boundaries.RIGHTS[RIGHTS[name] + ".entitlements"]}:
            sys.exit("FAILED: %s may do something else than it should: %s" % (os.path.basename(path), given))
    return app


def relief(place, identifier, put, tell, more_page):
    """The part that draws the map, with its page, and what tells macOS that Folium has room for it."""
    inside = os.path.join(place, "FoliumRelief.appex", "Contents")
    put("FoliumRelief", inside)
    tell(inside, "Service-Info.plist", CFBundleIdentifier=identifier + ".relief", CFBundleExecutable="FoliumRelief", CFBundleName="FoliumRelief",
         XPCService=None, CFBundleDisplayName="Folium map", EXAppExtensionAttributes={"EXExtensionPointIdentifier": identifier + ".map"})
    kept = os.path.join(inside, "Resources")
    shutil.copytree(PAGE, kept)
    if more_page:
        with open(os.path.join(kept, "page.mjs"), "a") as f:
            f.write(more_page)
    # Xcode makes this file from the Swift of `ReliefHost.swift`, and its name is that of the module.
    with open(os.path.join(place, "FoliumApp.appexpt"), "xb") as f:
        plistlib.dump({"EXVersion": 2, identifier + ".map": {"EXExtensionPointName": "map", "EXPresentsUserInterface": True, "EXRequiresEnhancedSecurity": False}}, f)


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


def is_closed_off(process):
    """Whether macOS has put a running program into a sandbox. It does so before the program itself does anything, but some
    moments after it is in the list of what runs, and until then `may` says yes to everything."""
    system = ctypes.CDLL("/usr/lib/libSystem.dylib")
    system.sandbox_check.argtypes = [ctypes.c_int, ctypes.c_char_p, ctypes.c_int]
    return system.sandbox_check(process, None, 0) != 0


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


def powers(app, folder, with_map=False, with_shares=False, saved=None):
    """What the programs can do that they must not, asked while all of them run. If one is not there, its name."""
    names = {"Folium": "/Contents/MacOS/Folium", "the service": "/MacOS/FoliumDevelop", "the developer": "/Helpers/folium-develop", "the map": "/MacOS/FoliumMap",
             "the relief": "/MacOS/FoliumRelief"}
    numbers = {name: running(app, path) for name, path in names.items()}
    sender = running(app, "/MacOS/FoliumSend")
    if with_shares:
        numbers = {"Folium": numbers["Folium"], "the sender": sender, "the map": numbers["the map"], "the relief": numbers["the relief"]}
    elif sender:
        return ["the part that sends albums runs although nobody has shared one"]
    if not with_map and any([numbers.pop("the map"), numbers.pop("the relief")]):
        return ["a part for the map runs although nobody has typed a key"]
    missing = [name for name, number in numbers.items() if number is None]
    if missing:
        return "NOT ASKED, because this never ran: " + ", ".join(missing)
    # Whoever asks tries again after this answer, and if it stays, the rehearsal has failed.
    beginning = [name for name, number in numbers.items() if not is_closed_off(number)]
    if beginning:
        return "NOT ASKED, because these are in no sandbox: " + ", ".join(beginning)
    photo, wrong = os.path.join(folder, "DSCF0001.JPG"), []
    for name, number in numbers.items():
        for path in (folder, photo, os.path.join(folder, "Trip"), os.path.join(os.path.expanduser("~"), "Desktop"), *([saved, os.path.join(saved, MINE + ".jpg")] if saved else [])):
            wrong += ["%s: %s at %s" % (name, what, os.path.basename(path)) for what in CHANGES if may(number, what, path)]
        if may(number, "file-read-data", photo) != (name == "Folium"):
            wrong.append(name + (": cannot read the folder" if name == "Folium" else ": reads the folder"))
    # The question itself has to work: for this program, which is in no sandbox, and for Folium in its own place.
    own = os.path.join(os.path.expanduser("~"), "Library", "Containers", about_bundle(app)["CFBundleIdentifier"], "Data")
    if is_closed_off(os.getpid()) or not may(os.getpid(), CHANGES[0], photo) or not may(numbers["Folium"], CHANGES[0], own):
        wrong.append("macOS does not answer what a program may do")
    return wrong


def about_bundle(app):
    with open(os.path.join(app, "Contents", "Info.plist"), "rb") as f:
        return plistlib.load(f)


# Tries to connect to this Mac, and then has another program do the same.
KNOCK = """
#include <arpa/inet.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/wait.h>
extern char **environ;
int main(int count, char **words) {
    struct sockaddr_in to = {.sin_family = AF_INET, .sin_port = htons(atoi(words[1])), .sin_addr = {htonl(INADDR_LOOPBACK)}};
    printf("%d\\n", connect(socket(AF_INET, SOCK_STREAM, 0), (struct sockaddr *)&to, sizeof to) == 0);
    fflush(stdout);
    if (count < 3) return 0;
    char *next[] = {words[2], words[1], NULL};
    pid_t child;
    if (posix_spawn(&child, words[2], NULL, NULL, next, environ)) return 1;
    int end;
    waitpid(child, &end, 0);
    return end != 0;
}
"""


def who_goes_online(work):
    """Which of these programs macOS lets connect. `sandbox_check` always says no to that question, so another program
    with the very same rights tries it. `make` has compared the rights of the real ones."""
    place = os.path.join(work, "knock")
    os.mkdir(place)
    with open(os.path.join(place, "knock.c"), "x") as f:
        f.write(KNOCK)
    quiet("cc", "-o", os.path.join(place, "knock"), os.path.join(place, "knock.c"))
    # Always the same names, so that macOS makes a place for each only once.
    identifier, found = REHEARSAL + "knock", {}
    with socket.create_server(("127.0.0.1", 0)) as server:
        for name in ("FoliumApp", "FoliumDevelop", "FoliumMap", "FoliumRelief", "FoliumSend", "FoliumSave", "FoliumFaces"):
            contents = os.path.join(place, name + ".app", "Contents")
            os.makedirs(os.path.join(contents, "MacOS"))
            with open(os.path.join(contents, "Info.plist"), "xb") as f:
                plistlib.dump({"CFBundleIdentifier": identifier + "." + name, "CFBundleExecutable": "knock", "CFBundlePackageType": "APPL"}, f)
            command = [os.path.join(contents, "MacOS", "knock"), str(server.getsockname()[1])]
            shutil.copy2(os.path.join(place, "knock"), command[0])
            names = [name]
            if name == "FoliumDevelop":
                # The program that develops photos has the rights of the one that starts it.
                names.append("folium-develop")
                command.append(os.path.join(contents, "MacOS", "child"))
                shutil.copy2(os.path.join(place, "knock"), command[-1])
                quiet("codesign", "--force", "--sign", "-", "--entitlements", os.path.join(PARTS, RIGHTS["folium-develop"] + ".entitlements"), command[-1])
            quiet("codesign", "--force", "--sign", "-", "--entitlements", os.path.join(PARTS, RIGHTS[name] + ".entitlements"), os.path.join(place, name + ".app"))
            said = subprocess.run(command, stdout=subprocess.PIPE, text=True, timeout=30).stdout.split()
            found.update(zip(names, said) if len(said) == len(names) else ((each, "no answer") for each in names))
    return found


# What the hand types in the window for saving, after the name that Folium proposes was refused because it is taken.
MINE = "My own name"
# A picture that is there already, with an ending that macOS may not like.
OTHER = "An old one.jpe"


def save(app, pictures, keep, leaves=False):
    """Answers macOS's window for saving, which belongs to the service. Returns what was wrong."""
    end, is_in_front = time.monotonic() + 30, lambda: hand.in_front() == (running(app, "/MacOS/FoliumSave") or -1)
    while not is_in_front():
        if time.monotonic() > end:
            look_at_it(keep, "save-not-in-front")
            return ["the window for saving did not get the keys"]
        time.sleep(0.5)
    time.sleep(3)
    look_at_it(keep, "save-opened")
    if leaves:
        hand.press("escape")
        time.sleep(2)
        return ["Escape did not close the window for saving"] if is_in_front() else []
    before = sorted(os.listdir(pictures))
    # The name that is proposed is taken. Then another one in its place.
    hand.press("return")
    time.sleep(2)
    look_at_it(keep, "save-refused")
    if not is_in_front() or sorted(os.listdir(pictures)) != before:
        return ["the name that is taken was not refused in the window for saving"]
    # The same with a name that macOS could make another one of.
    hand.press("a", command=True)
    hand.type_in(OTHER)
    hand.press("return")
    time.sleep(2)
    look_at_it(keep, "save-refused-again")
    if not is_in_front() or sorted(os.listdir(pictures)) != before:
        return ["a taken name with another ending was not refused in the window for saving"]
    hand.press("a", command=True)
    hand.type_in(MINE)
    time.sleep(1)
    look_at_it(keep, "save-named")
    if not is_in_front():
        return ["the window for saving was gone before it had a name"]
    hand.press("return")
    time.sleep(2)
    look_at_it(keep, "saved")
    return []


def try_saving(app, folder, expect, ends_well, keep):
    """An export where the proposed name is taken. Only on a Mac of GitHub, because it makes a file in Pictures."""
    pictures = os.path.join(os.path.expanduser("~"), "Pictures")
    os.makedirs(pictures, exist_ok=True)
    olds = [os.path.join(pictures, name) for name in ("DSCF0001 Version 1.jpg", OTHER)]
    for old in olds:
        with open(old, "xb") as f:
            f.write(b"somebody else's picture")

    def facts():
        found = []
        for old in olds:
            it = os.lstat(old)
            with open(old, "rb") as f:
                found.append((f.read(), it.st_ino, it.st_mtime_ns, it.st_ctime_ns, it.st_mode, quiet("xattr", "-l", old)))
        return found

    before, others = facts(), set(os.listdir(pictures))
    reports, problems, wrong = use(app, folder, [["wait-for-drive"], ["wait"], ["click", "search"], ["type", "DSCF0001"], ["key", "return"], ["wait"], ["click", "cell-0"], ["wait"],
                                                 ["click", "rail-edit"], ["wait"], ["drag-across", "slider-exposure", 0.5, 0.7], ["wait"], ["key", "e", "shift-command"], ["wait"], ["report"],
                                                 ["click", "dialog-done"], ["save"], ["wait"], ["report"], ["click", "dialog-done"], ["save"], ["wait"], ["report"], ["stay", 3]],
                                  picks=False, keep=keep, saves=pictures)
    ends_well("an export ends well", problems)
    if len(reports) == 3:
        expect("after Escape the dialog of Folium is there as before", "Choose where…" in reports[1]["texts"] and not any("is in Pictures" in text for text in reports[1]["texts"]))
        expect("the export says where the file is", any(MINE + ".jpg is in Pictures." in text for text in reports[2]["texts"]))
    new = set(os.listdir(pictures)) - others
    expect("there is one new file, under the name that was typed: %s" % sorted(new), new == {MINE + ".jpg"})
    if new == {MINE + ".jpg"}:
        with open(os.path.join(pictures, MINE + ".jpg"), "rb") as f:
            made = f.read()
        expect("it is a whole JPEG", made[:3] == b"\xff\xd8\xff" and made[-2:] == b"\xff\xd9")
    expect("the files whose names were taken are exactly as before, with its marks and times", facts() == before)
    expect("Folium itself can change neither the folder nor what was saved: %s" % wrong, wrong == [])
    time.sleep(2)
    expect("the part that saves has ended", running(app, "/MacOS/FoliumSave") is None)


def use(app, folder, steps, picks, keep=None, with_map=False, drawn=None, with_shares=False, saves=None):
    """Opens the app like somebody who double clicks it, answers its folder dialog, and returns what it said. The pictures
    that macOS makes of its window go into the list `drawn`, because only they show what another program draws in there."""
    drawn = [] if drawn is None else drawn
    looks = len(drawn)
    with tempfile.TemporaryDirectory(prefix="folium-said-") as work:
        unseen, asked_to_save = [], 0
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
                if saves and text.count("FOLIUM-SAVES") > asked_to_save:
                    asked_to_save += 1
                    unseen += save(app, saves, keep, leaves=asked_to_save == 1)
                    if asked_to_save == 2:
                        wrong = "once more, with the new file"
                asks = re.findall(r"^FOLIUM-LOOK (\d+)$", text, re.M)
                if looks + len(asks) > len(drawn):
                    drawn.append(photograph(asks[len(drawn) - looks], os.path.join(work, "look-%d.png" % len(drawn)), keep))
                if isinstance(wrong, str) and running(app):
                    wrong = powers(app, folder, with_map, with_shares, saves if asked_to_save == 2 else None)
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
        # An exception of macOS says first what is wrong, and then where it was.
        at = errors.find("*** Terminating")
        step = ([line for line in text.splitlines() if line.startswith("FOLIUM-STEP ")] or ["the start"])[-1]
        problems.append("it did not get to the end, only to %s. " % step + (errors[at:at + 3000] if at >= 0 else errors[-600:]))
    return reports, problems, wrong


def photograph(window, path, keep):
    """A picture of one window as it is on the screen, in the colours that the design speaks of. Empty if macOS makes none."""
    subprocess.run(["screencapture", "-x", "-o", "-l", window, path])
    if not os.path.exists(path):
        return b""
    quiet("sips", "-m", "/System/Library/ColorSync/Profiles/sRGB Profile.icc", path)
    if keep:
        shutil.copy(path, os.path.join(keep, "%s-%s" % (time.strftime("%H%M%S"), os.path.basename(path))))
    with open(path, "rb") as f:
        return f.read()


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


def kept(identifier):
    """Everything that the app and its services that go online have written into their own places, by its path."""
    def refuse(error):
        raise error

    found = {}
    for own in (identifier, identifier + ".map", identifier + ".relief", identifier + ".send"):
        place = os.path.join(os.path.expanduser("~"), "Library", "Containers", own)
        # A service has a place once it has run.
        for base, _, names in os.walk(place, onerror=refuse) if os.path.isdir(place) else ():
            for path in (os.path.join(base, name) for name in names):
                if os.path.isfile(path) and not os.path.islink(path):
                    with open(path, "rb") as f:
                        found[path] = f.read()
    return found


def rehearse(kind, keep=None, with_map=False):
    """The first start, everything that is promised about it, and the second start. All photos are made here."""
    if not hand.is_allowed():
        sys.exit("NOT VERIFIED: nobody lets this program press keys, so it cannot answer the folder dialog.")
    failed = []

    def expect(what, is_so):
        print("  %-9s %s" % ("ok" if is_so else "FAILED", what), flush=True)
        if not is_so:
            failed.append(what)

    def ends_well(what, problems):
        expect(what + "".join("\n            " + problem for problem in problems), not problems)

    identifier = REHEARSAL + secrets.token_hex(4)
    has_key = lambda: subprocess.run(["security", "find-generic-password", "-s", "MapTiler key for " + identifier + ".map"], capture_output=True).returncode == 0
    with tempfile.TemporaryDirectory(prefix="folium-rehearsal-") as work, made_up_map.running() if with_map else contextlib.nullcontext() as asked:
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
        strangers = Strangers() if with_map else None
        app = make(work, kind, identifier, strangers.page + OWN_PICTURE if with_map else "")
        find = [["click", "search"], ["type", "DSCF0004"], ["key", "return"], ["wait"], ["click", "cell-0"], ["wait"]]
        places = [["click", "rail-explore"], ["wait"], ["click", "explore-places"], ["wait"]]

        def enter(key):
            return [["click", "map-settings"], ["wait"], ["type", key], ["key", "return"], ["wait"], ["wait"], ["report"], ["look"]]

        steps = [["wait-for-drive"], ["wait"], ["report"], *find, ["key", "4"], ["wait"], ["click", "rail-edit"], ["wait"], ["report"]]
        if with_map:
            # The map opens where most of all photos were taken, on top of the made up mountain.
            steps += [["click", "rail-catalog"], ["wait"], ["click", "clear-filters"], ["wait"], *places, ["report"], *enter("not-this-key"), ["key", "escape"], ["wait"], *enter(made_up_map.KEY),
                      ["turn", "map", 90, -50], ["wait"], ["report"], ["look"],
                      # The large map is the same page in more room, which takes it a moment to fill.
                      ["click", "map-large"], ["wait"], ["stay", 5], ["wait"], ["report"], ["look"], ["key", "escape"], ["wait"], ["click", "map-tilt"], ["wait"], ["report"], ["look"],
                      *[["click", "map-closer"]] * 3, ["wait"], ["report"],
                      # The program that develops photos ends with the page Edit, and all four are asked together.
                      ["click", "rail-edit"], ["wait"]]
        drawn = []
        reports, problems, wrong = use(app, folder, steps + [["stay", 6]], picks=True, keep=keep, with_map=with_map, drawn=drawn)
        ends_well("the first start ends well", problems)
        if len(reports) == (9 if with_map else 2):
            expect("all 10 photos of the picked folder are there, and the folder has its name", reports[0]["total"] == 10 and "Holidays" in reports[0]["texts"])
            expect("a RAW file is developed by the program behind the service", reports[1].get("edit-state") == "ready")
            expect("no word says that a photo is archived", not any("erified" in text or "Archive" in text for text in reports[0]["texts"]))
        expect("Folium can only read the folder, and the others cannot even do that: %s" % ("nothing else was allowed" if wrong == [] else wrong), wrong == [])
        online = who_goes_online(work)
        expect("macOS lets only the parts for the map and for shared albums go online: %s" % online, online == {"FoliumApp": "0", "FoliumDevelop": "0", "folium-develop": "0", "FoliumMap": "1", "FoliumRelief": "1", "FoliumSend": "1", "FoliumSave": "0", "FoliumFaces": "0"})
        if with_map and len(reports) == 9:
            try_map(expect, reports[2:], drawn, asked, identifier, strangers)
            expect("the key is in the Keychain", has_key())
        reports, problems, _ = use(app, folder, [["wait-for-drive"], ["wait"], *find, ["report"]], picks=False, keep=keep)
        ends_well("the second start opens the folder by itself", problems)
        if len(reports) == 1:
            expect("the stars are still there", reports[0].get("lead-rating") == 4)
        if made_up_map.is_lent():
            try_saving(app, folder, expect, ends_well, keep)
        else:
            print("  NOT VERIFIED: macOS's window for saving. That needs a Mac of GitHub.")
        if with_map:
            count = len(asked())
            reports, problems, _ = use(app, folder, [["wait-for-drive"], ["wait"], *places, ["wait"], ["report"], ["click", "map-settings"], ["wait"],
                                                     ["click", "map-forget"], ["wait"], ["report"]], picks=False, keep=keep, with_map=True)
            ends_well("the third start goes to the map", problems)
            if len(reports) == 2:
                expect("the map of MapTiler is back with the kept key", reports[0]["map-drawn"] and len(asked()) > count)
                expect("without its key the map is offline again", not reports[1]["map-online"] and not reports[1]["map-key"])
            expect("the key is no longer in the Keychain", not has_key())
        else:
            print("  NOT VERIFIED: the online map. That needs a Mac of GitHub and --with-map.")
        expect("the folder is the same, byte for byte, with its dates", checksums(folder) == before)
    if failed:
        sys.exit("FAILED: %d of what the app promises" % len(failed))
    print("The app did what it promises, with made up photos.")


# What the page of a rehearsal tries besides. The file of the page says that nothing of this can get out, and so do the rules
# around it. `TRIED` is what it asks for when it is through, so that nobody takes a page that did nothing for one that is held.
TRIED = "tried-all-ways-out"
WAYS_OUT = """
{ const at = '127.0.0.1:%d', http = `http://${at}/`, noted = [];
  const add = (name, facts) => { const part = Object.assign(document.createElement(name), facts); document.body.append(part); };
  const ways = [
    () => fetch(http + 'fetch', { mode: 'no-cors' }), () => { const ask = new XMLHttpRequest(); ask.open('GET', http + 'xhr'); ask.send(); },
    () => navigator.sendBeacon(http + 'beacon', 'x'), () => new WebSocket(`ws://${at}/socket`), () => new EventSource(http + 'events'),
    () => { new Image().src = http + 'picture'; }, () => add('link', { rel: 'stylesheet', href: http + 'css' }), () => add('link', { rel: 'preconnect', href: http }),
    () => add('link', { rel: 'dns-prefetch', href: http }), () => add('script', { src: http + 'script' }), () => import(http + 'module'), () => add('iframe', { src: http + 'frame' }),
    () => add('object', { data: http + 'object' }), () => new FontFace('x', `url(${http}font)`).load(), () => window.open(http + 'window'),
    () => new Worker(URL.createObjectURL(new Blob([`fetch('${http}worker', { mode: 'no-cors' })`]))), () => new Worker(URL.createObjectURL(new Blob([`importScripts('${http}scripts')`]))),
    () => new Worker(URL.createObjectURL(new Blob([`try { new WebTransport('https://${at}/transport-2') } catch {} try { new EventSource('${http}events-2') } catch {} new WebSocket('ws://${at}/socket-2')`]))),
    () => { const call = new RTCPeerConnection({ iceServers: [{ urls: `stun:${at}` }] }); call.createDataChannel('x'); call.createOffer().then(offer => call.setLocalDescription(offer)); },
    () => new WebTransport(`https://${at}/transport`), () => { const form = Object.assign(document.createElement('form'), { action: http + 'form', method: 'post' }); document.body.append(form); form.submit(); },
    () => { location.href = http + 'away'; },
  ];
  for (const way of ways) { try { way()?.catch?.(() => {}); } catch {} }
  setTimeout(() => fetch('data/squares/%s'), 1500); }
"""
# And what it says about its own picture, each time the map has come to rest: the turn and the tilt, how high the page is, where the ring
# is with its height in tenths of a point, and the thousandths of each colour. It can only say that in the name of a set of squares.
SEEN = re.compile(r"/tiles/seen-(\d+)-(\d+)-(\d+)-(\d+)-(\d+)-(\d+)-(\d+)-(\d+)-(\d+)-(\d+)/tiles\.json\?.*")
OWN_PICTURE = """
{ const colours = %s, near = (data, i, [r, g, b], shade) => Math.abs(data[i] - r) <= shade && Math.abs(data[i + 1] - g) <= shade && Math.abs(data[i + 2] - b) <= shade;
  const told = new Set();
  const look = () => {
    const canvas = map.getCanvas(), gl = canvas.getContext('webgl2'), { width, height } = canvas, data = new Uint8Array(width * height * 4), scale = width / canvas.clientWidth;
    gl.readPixels(0, 0, width, height, gl.RGBA, gl.UNSIGNED_BYTE, data);
    let box = [1e9, 1e9, 0, 0], counts = colours.slice(1).map(() => 0);
    for (let y = 0; y < height; y++) for (let x = 0; x < width; x++) {
      const i = (y * width + x) * 4;
      if (near(data, i, colours[0], 40)) box = [Math.min(box[0], x), Math.min(box[1], height - 1 - y), Math.max(box[2], x), Math.max(box[3], height - 1 - y)];
      else for (let c = 0; c < counts.length; c++) if (near(data, i, colours[c + 1], 20)) counts[c]++;
    }
    const tenths = value => Math.round(Math.max(value, 0) / scale * 10), turn = Math.round(map.getBearing() + 360) %% 360;
    const name = ['seen', turn, Math.round(map.getPitch()), canvas.clientHeight, tenths((box[0] + box[2]) / 2), tenths((box[1] + box[3]) / 2), tenths(box[3] - box[1]), ...counts.map(count => Math.round(count / width / height * 1000))].join('-');
    if (!told.has(name)) { told.add(name); fetch('data/squares/' + name); }
  };
  const timer = setInterval(() => { if (map) { clearInterval(timer); map.on('idle', look); } }, 50); }
""" % json.dumps([made_up_map.RING, *made_up_map.COLOURS])


class Strangers:
    """Somebody on this Mac whom no part of Folium may talk to. Notes everybody who tries."""

    def __init__(self):
        self.heard = []
        server = socket.create_server(("127.0.0.1", 0))
        port = server.getsockname()[1]
        calls = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        calls.bind(("127.0.0.1", port))
        self.page = WAYS_OUT % (port, TRIED)
        threading.Thread(target=self.listen, args=(server,), daemon=True).start()
        threading.Thread(target=self.wait, args=(calls,), daemon=True).start()
        # The ears have to work, or silence says nothing.
        socket.create_connection(("127.0.0.1", port)).close()
        calls.sendto(b"x", ("127.0.0.1", port))
        end = time.monotonic() + 5
        while len(self.heard) < 2 and time.monotonic() < end:
            time.sleep(0.01)
        self.works, self.heard = len(self.heard) == 2, []

    def listen(self, server):
        while True:
            guest, _ = server.accept()
            guest.settimeout(1)
            try:
                self.heard.append(guest.recv(200))
            except OSError:
                self.heard.append(b"a connection without a word")
            guest.close()

    def wait(self, calls):
        while True:
            self.heard.append(calls.recvfrom(2000)[0][:20])


def shares(picture, colours):
    """How much of a picture has each of these colours, from a net of points."""
    width, height, colour = look.pixels(picture)
    points = [colour(x, y) for x in range(4, width, 9) for y in range(4, height, 9)]
    return [sum(is_near(point, wanted) for point in points) / len(points) for wanted in colours]


def is_empty(picture):
    """Whether the map is white all over on a virtual Mac. Those of GitHub have no graphics chip of their own, and show nothing
    of what a page draws in three dimensions, not on their screen either. On a real Mac that would be a fault like any other."""
    virtual = subprocess.run(["sysctl", "-n", "kern.hv_vmm_present"], capture_output=True, text=True).stdout.strip() == "1"
    return virtual and shares(picture, [(0xFF, 0xFF, 0xFF)])[0] > 0.2


def is_near(colour, wanted, shade=20):
    """A little more than for what Folium draws, because every display has colours of its own."""
    return all(abs(a - b) <= shade for a, b in zip(colour, wanted))


def ring(picture, report):
    """The middle of the ring around the top of the mountain, in points of the window, and how high it is."""
    width, height, colour = look.pixels(picture)
    scale = width / report["window"][0]
    left, top, wide, high = report["parts"]["map"]
    found = [(x / scale, y / scale) for x in range(int(left * scale), int((left + wide) * scale)) for y in range(int(top * scale), int((top + high) * scale))
             if is_near(colour(x, y), made_up_map.RING, 40)]
    if len(found) < 100:
        return None
    across, down = [x for x, _ in found], [y for _, y in found]
    return (min(across) + max(across)) / 2, (min(down) + max(down)) / 2, max(down) - min(down)


def try_map(expect, reports, drawn, asked, identifier, strangers):
    """What the made up MapTiler was asked, how the map looks, and what is left of it on this Mac."""
    offline, refused, online, turned, large, flat, closer = reports
    expect("the map is offline before somebody types a key", not offline["map-online"] and "Folium · MapTiler" in offline["texts"])
    expect("a key that MapTiler refuses is said and not used", not refused["map-online"] and not refused["map-key"] and any("did not accept this key" in text for text in refused["texts"]))
    expect("with a key the map with relief is there: %s" % [text for text in online["texts"] if "ap" in text and len(text) < 90], online["map-online"] and online["map-drawn"])
    if len(drawn) != 5 or not all(drawn):
        expect("macOS makes a picture of the window each time, and made %d" % len(drawn), False)
        return
    hidden = any(map(is_empty, drawn[1:]))
    if hidden:
        print("  NOT VERIFIED: what the screen shows of the map. This virtual Mac leaves it white, so only what the page itself has drawn is looked at.")
    else:
        before, after = (shares(picture, made_up_map.COLOURS) for picture in (drawn[0], drawn[1]))
        expect("land, water, contours and names are on the screen: %s, and before %s" % (after, before), max(before) < 0.001 and after[0] > 0.03 and after[1] > 0.03 and min(after) > 0.0005)
    expect("the map begins with the tilt of the style, and north is up: %s" % online, (online.get("map-turn"), online.get("map-tilt-now")) == (0, 35))
    expect("a drag with the right button turns and tilts it: %s, %s" % (turned.get("map-turn"), turned.get("map-tilt-now")), abs(turned.get("map-turn", 0)) > 20 and turned.get("map-tilt-now", 0) > 45)
    expect("the large map has the whole window, turned and tilted as before: %s" % large["parts"]["map"], large["parts"]["map"] == [0, 0, *large["window"]] and large["map-drawn"]
           and [large[each] for each in ("map-turn", "map-tilt-now", "map-zoom", "map-middle")] == [turned[each] for each in ("map-turn", "map-tilt-now", "map-zoom", "map-middle")])
    expect("the button leads straight above: %s" % flat.get("map-tilt-now"), flat.get("map-tilt-now") == 0)
    expect("three quick clicks on + count each: %s, then %s" % (flat.get("map-zoom"), closer.get("map-zoom")), abs(closer.get("map-zoom", 0) - flat.get("map-zoom", 0) - 3) < 0.2)
    all_asked = asked()
    said = [[int(part) for part in match.groups()] for match in map(SEEN.fullmatch, (each["path"] for each in all_asked)) if match]
    print("  the page says of its own picture: %s" % said, flush=True)
    for name, picture, report in zip(("at first", "turned and tilted", "in the whole window", "from above"), drawn[1:], (online, turned, large, flat)):
        high = report["parts"]["map"][3]
        own = next((each[:2] + each[3:] for each in reversed(said) if [each[0] % 360, each[1]] == [report["map-turn"] % 360, report["map-tilt-now"]] and abs(each[2] - high) < 1.5), None)
        expect("the page draws land, water, contours and names, %s: %s" % (name, own), own and min(own[5:7]) > 50 and min(own[7:]) > 0)
        left, top = report["parts"]["map"][:2]
        for where, seen in (("in the page", own and (left + own[2] / 10, top + own[3] / 10, own[4] / 10)), *([] if hidden else [("on the screen", ring(picture, report))])):
            pins = [(x + wide / 2, y + high / 2) for part, (x, y, wide, high) in report["parts"].items() if re.fullmatch(r"pin-\d+", part)]
            stands = min(pins, key=lambda pin: math.dist(pin, seen[:2]), default=None) if seen else None
            expect("the pin stands on the top of the mountain, %s, %s: the ring %s, the pin %s" % (name, where, seen, stands),
                   bool(seen and stands) and seen[2] > 170 and abs(seen[0] - stands[0]) < 4 and abs(seen[1] - stands[1]) < 6)
    found = [made_up_map.ASKED.fullmatch(each["path"]) for each in all_asked]
    expect("everything was asked for with a key", all(found) and len(found) > 10)
    found = [match for match in found if match]
    keys, good = [match.group(2) for match in found], [each["path"] for each in all_asked[1:]]
    tried, own = [path for path in good if TRIED in path], [path for path in good if SEEN.fullmatch(path)]
    expect("MapTiler was asked %d times, for nothing that the style does not name" % len(all_asked), {each["status"] for each in all_asked[1:] if each["path"] not in tried + own} == {200})
    expect("with the right key everything was asked for once, the style first: %s" % [path for path in set(good) if good.count(path) > 1], len(set(good)) == len(good) and good[0].startswith(made_up_map.MAP))
    expect("the refused key was sent once, and nothing before it", keys[:1] == ["not-this-key"] and set(keys[1:]) == {made_up_map.KEY})
    expect("the page has tried every way out that it knows, and none led anywhere: %s" % strangers.heard, strangers.works and len(tried) == 1 and not strangers.heard)
    told = {name.lower(): value for each in all_asked for name, value in each["headers"].items()}
    expect("nothing about this Mac was told: %s" % told, set(told) <= {"host", "user-agent", "accept", "accept-language", "accept-encoding", "connection", "priority"}
           and told["user-agent"] == "Folium" and told["accept-language"] == "en")
    files = kept(identifier)
    places = [os.path.join(os.path.expanduser("~"), "Library", "Containers", identifier + last) for last in (".map", ".relief")]
    expect("the catalog is in the place of the app, and the two parts for the map have places of their own", any("catalog" in path for path in files) and all(map(os.path.isdir, places)))
    secret = (made_up_map.KEY.encode(), b"01a2ab11-449a", b"contours-v2", b"squares/")
    expect("no file in the places of the app and its parts has the key or tells what was looked at", not [path for path, data in files.items() if "/Resources/" not in path and any(word in data for word in secret)])


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--try", action="store_true", dest="tries")
    parser.add_argument("--release", action="store_true", help="as it is built for real photos")
    parser.add_argument("--kept-helper", action="store_true", help="take the helper that is there")
    parser.add_argument("--keep", help="put pictures of the whole screen into this folder. Only where nobody works")
    parser.add_argument("--with-map", action="store_true", help="also try the online map with a made up MapTiler. Only on a Mac of GitHub")
    args = parser.parse_args()
    if args.with_map and not made_up_map.is_lent():
        parser.error("--with-map changes whom a Mac trusts, so it only runs on one of GitHub's")
    if not args.tries:
        parser.error("--try, or python3 -B tools/app.py --install")
    if sys.platform != "darwin":
        sys.exit("NOT VERIFIED: this needs a Mac.")
    kind = "release" if args.release else "debug"
    builder.build(args.kept_helper, args.release)
    builder.build_window(kind)
    if args.keep:
        os.makedirs(args.keep, exist_ok=True)
    rehearse(kind, args.keep, args.with_map)


if __name__ == "__main__":
    try:
        main()
    except subprocess.CalledProcessError as error:
        sys.exit("FAILED: %s\n%s" % (" ".join(error.cmd), error.stdout or ""))
