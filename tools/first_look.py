"""Lets Folium read up to 500 copies of photos, and makes sure that nothing can change them (ADR 024).

  python3 -B tools/first_look.py FOLDER        a first look at the copies in this folder
  python3 -B tools/first_look.py --lens FOLDER whether Folium reads rightly what Sony and Fujifilm note about a lens (ADR 040)
  python3 -B tools/first_look.py --synthetic   the same with files that are made here, and every way to change one is tried

The copies are only read: once to note their checksums, once to make a disk image, and once more at the end to compare. macOS
mounts the image read-only, and Folium sees the image and never the folder. The image, the catalog and all that is noted stay in
a new folder below `~/Folium First Look`. None of it is deleted: when you no longer need that folder, remove it by hand.

What is printed holds only numbers and fixed words. Everything else, such as file names, stays below `~/Folium First Look`.
"""
from __future__ import annotations

import argparse
import contextlib
import datetime
import hashlib
import os
import shutil
import struct
import subprocess
import sys
import tempfile
import threading
import time
import traceback

import app as builder

TREE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
KIT = os.path.join(TREE, "crates", "folium-testkit", "src")
MARK = ".folium-synthetic"
MOST_FILES, MOST_BYTES = 500, 20_000_000_000
# The content is still in a cloud, and reading it would fetch it.
SF_DATALESS = 0x40000000
# Folders that show as one file and belong to a program.
PACKAGES = (".app", ".aplibrary", ".bundle", ".fcpbundle", ".imovielibrary", ".lrdata", ".lrlibrary", ".migratedphotolibrary",
            ".musiclibrary", ".photolibrary", ".photoslibrary", ".plugin", ".rtfd", ".tvlibrary")


BELOW = os.path.join(os.path.expanduser("~"), "Folium First Look")


class Refused(Exception):
    """Why nothing was done, in words that name no file. Which file it was is kept apart."""

    def __init__(self, why, path=None):
        super().__init__(why)
        self.path = path


# MARK: The folder

def look(folder, stat=os.lstat, home=None, below=BELOW):
    """What `survey` says, and what macOS does not allow is a refusal like the others."""
    try:
        return survey(folder, stat, home, below)
    except OSError as error:
        # Its own words hold the path.
        raise Refused("macOS does not let this window read a file or folder there, or it has just gone. If macOS asked whether "
                      "Terminal may use the folder, allow it, or put the copies into a new folder in your home folder.",
                      str(error.filename)) from None


def survey(folder, stat, home, below):
    """Every file below a folder, by its path from there. Refuses before anything is read that must not be."""
    folder = os.path.realpath(folder)
    home = os.path.realpath(home or os.path.expanduser("~"))
    if not os.path.isdir(folder):
        raise Refused("There is no such folder.")
    if (folder + os.sep).lower().startswith(os.path.realpath(below).lower() + os.sep):
        raise Refused("This is the folder of an earlier first look. Name the one with your copies.")
    if os.path.commonpath([folder, home]) == folder:
        raise Refused("This folder holds more than copies for a trial.")
    if stat(folder).st_dev != stat(home).st_dev:
        raise Refused("The folder is on another disk. Put the copies on this Mac.")
    parts = folder.split(os.sep)
    # macOS takes `library` for the same folder.
    if folder.lower().startswith((os.path.join(home, "Library").lower() + os.sep, "/library/", "/system/")):
        raise Refused("The folder is inside Library, where programs keep their files.")
    if any(part.lower().endswith(PACKAGES) for part in parts):
        raise Refused("The folder is inside a library of a program.")
    found, todo, size = {}, [folder], 0
    while todo:
        here = todo.pop()
        # Asked before it is listed, because listing can fetch it as well.
        allow(stat(here), here)
        for name in sorted(os.listdir(here)):
            path = os.path.join(here, name)
            about = stat(path)
            if os.path.islink(path):
                raise Refused("The folder holds a link. Put copies in it, and no links.", path)
            if os.path.isdir(path):
                if name.lower().endswith(PACKAGES):
                    raise Refused("The folder holds a library of a program. Put copies of single files in it.", path)
                todo.append(path)
                continue
            allow(about, path)
            if name == MARK:
                raise Refused("The folder holds the mark of made up files.", path)
            if not os.path.isfile(path):
                raise Refused("The folder holds something that is no file.", path)
            size += about.st_size
            # Finder rewrites its own hidden files whenever it likes, so these are neither counted nor compared.
            if not hidden(os.path.relpath(path, folder)):
                found[os.path.relpath(path, folder)] = about.st_size
            if len(found) > MOST_FILES or size > MOST_BYTES:
                raise Refused("The folder holds more than %d files or %d GB." % (MOST_FILES, MOST_BYTES // 10**9))
    if not found:
        raise Refused("The folder is empty.")
    return folder, found


def allow(about, path):
    if getattr(about, "st_flags", 0) & SF_DATALESS:
        raise Refused("A file or folder is still in a cloud. Reading it would download it, so nothing was read.", path)
    # Otherwise macOS would ask for a password to copy it.
    if about.st_uid != os.getuid() or not os.access(path, os.R_OK):
        raise Refused("A file or folder belongs to somebody else or cannot be read.", path)


def hidden(path):
    return any(part.startswith(".") for part in path.split(os.sep))


def checksums(folder, paths):
    sums = {}
    for path in paths:
        digest = hashlib.sha256()
        with open(os.path.join(folder, path), "rb") as f:
            for part in iter(lambda: f.read(1 << 20), b""):
                digest.update(part)
        sums[path] = digest.hexdigest()
    return sums


# MARK: The image

class Trial:
    """The new folder of one first look."""

    def __init__(self, below=None):
        below = below or BELOW
        os.makedirs(below, exist_ok=True)
        now = datetime.datetime.now().strftime("%Y-%m-%d %H.%M.%S")
        self.path = os.path.join(os.path.realpath(below), now)
        os.mkdir(self.path)
        self.image, self.mount = os.path.join(self.path, "copies.dmg"), os.path.join(self.path, "image")
        os.mkdir(self.mount)

    def note(self, name, text):
        """Keeps something here that must not be printed."""
        with open(os.path.join(self.path, name + ".txt"), "a", encoding="utf-8") as f:
            f.write(text + "\n")

    def run(self, *command):
        # There is nobody to type a password, so macOS cannot ask for one here.
        done = subprocess.run(command, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        self.note("what macOS said", " ".join(command[:2]) + "\n" + done.stdout)
        return done.returncode == 0

    def make(self, folder):
        # Without `-ov` it replaces no file. The format is one that nobody can write to.
        if not self.run("hdiutil", "create", "-srcfolder", folder, "-format", "UDRO", "-fs", "APFS",
                        "-volname", "First look", self.image):
            raise Refused("macOS could not make the disk image.")

    def attach(self, image=None):
        if not self.run("hdiutil", "attach", "-readonly", "-nobrowse", "-noautoopen", "-mountpoint", self.mount, image or self.image):
            raise Refused("macOS could not open the disk image.")
        if not os.path.ismount(self.mount) or not os.statvfs(self.mount).f_flag & os.ST_RDONLY:
            raise Refused("The disk image is not read-only, so Folium does not see it.")

    def detach(self):
        """Whether the image is not mounted any more. It may never have been."""
        for wait in (0, 2, 4):
            # A program that has just ended may still hold a file.
            time.sleep(wait)
            if not os.path.ismount(self.mount) or self.run("hdiutil", "detach", self.mount):
                return True
        return False

    def is_unchanged(self, folder, sums):
        """Whether folder and image are as they were. A file that is gone or cannot be read is a difference too."""
        try:
            return self.holds(sums) and checksums(folder, sums) == sums
        except OSError:
            self.note("what went wrong", traceback.format_exc())
            return False

    def holds(self, sums):
        """Whether the image has every copy, byte for byte. macOS may have added hidden files of its own."""
        found = [os.path.relpath(os.path.join(here, name), self.mount)
                 for here, _, names in os.walk(self.mount) for name in names]
        return checksums(self.mount, sums) == sums and all(hidden(path) for path in set(found) - set(sums))


# MARK: Made up files

def exif(date, upright, place):
    """What a camera writes in front of a JPEG, made here and not by Folium, so that both can be compared."""
    def text(tag, words):
        return tag, 2, len(words) + 1, words.encode() + b"\0"

    def ratios(tag, *numbers):
        return tag, 5, len(numbers), b"".join(struct.pack(">II", round(n * 10000), 10000) for n in numbers)

    def short(tag, number):
        return tag, 3, 1, struct.pack(">HH", number, 0)

    def folder(entries, at):
        """A list of entries, and behind it what does not fit into one."""
        head, tail = struct.pack(">H", len(entries)), b""
        behind = at + 2 + 12 * len(entries) + 4
        for tag, kind, count, data in sorted(entries):
            if len(data) > 4:
                head += struct.pack(">HHII", tag, kind, count, behind + len(tail))
                tail += data + b"\0" * (len(data) % 2)
            else:
                head += struct.pack(">HHI", tag, kind, count) + data.ljust(4, b"\0")
        return head + b"\0" * 4 + tail

    def degrees(value):
        value = abs(value)
        return int(value), int(value * 60 % 60), value * 3600 % 60

    north, east = place
    main = [text(0x010F, "FUJIFILM"), text(0x0110, "X-T5"), short(0x0112, 6 if upright else 1)]
    # Two more entries say where the others are, so their lengths are known before their places.
    length = len(folder(main + [(0x8769, 4, 1, b"\0" * 4), (0x8825, 4, 1, b"\0" * 4)], 8))
    shot = folder([text(0x9003, date), text(0xA434, "XF16-55mmF2.8 R LM WR")], 8 + length)
    where = folder([text(1, "N" if north >= 0 else "S"), ratios(2, *degrees(north)),
                    text(3, "E" if east >= 0 else "W"), ratios(4, *degrees(east))], 8 + length + len(shot))
    main += [(0x8769, 4, 1, struct.pack(">I", 8 + length)), (0x8825, 4, 1, struct.pack(">I", 8 + length + len(shot)))]
    whole = b"Exif\0\0MM\0*\0\0\0\x08" + folder(main, 8) + shot + where
    return b"\xff\xe1" + struct.pack(">H", len(whole) + 2) + whole


def make_up(folder):
    """Files like those of a camera and a phone, for a first look that shows nothing real."""
    def put(name, content):
        with open(os.path.join(folder, name), "xb") as f:
            f.write(content)

    def scene(number, *facts):
        with open(os.path.join(KIT, "scenes", "%02d.jpg" % number), "rb") as f:
            plain = f.read()
        return plain[:2] + exif(*facts) + plain[2:]

    os.mkdir(os.path.join(folder, "Trip"))
    os.mkdir(os.path.join(folder, "Empty"))
    put("DSCF0001.JPG", scene(0, "2026:12:20 07:15:00", False, (48.057, -123.81)))
    put("DSCF0002.JPG", scene(1, "2026:12:20 07:16:00", True, (-25.3444, 131.0369)))
    put("Trip/DSCF0003.JPG", scene(2, "2025:03:01 18:00:00", False, (48.8566, 2.3522)))
    for source, name in (("scenes/ramp.dng", "DSCF0004.DNG"), ("scenes/clip.mov", "IMG_0005.MOV"), ("types/png.png", "Drawing.png"),
                         ("types/webp.webp", "Saved.webp")):
        with open(os.path.join(KIT, source), "rb") as f:
            put(name, f.read())
    # A RAW file of a camera that nobody knows, held on its side. Only the picture that lies inside it can be shown.
    with open(os.path.join(KIT, "scenes", "04.jpg"), "rb") as f:
        inside = f.read()
    block = exif("2024:05:01 12:00:00", True, (48.057, -123.81))[10:]
    after = 10 + 12 * int.from_bytes(block[8:10], "big")
    more = struct.pack(">HHHIIHHIII", 2, 0x0201, 4, 1, len(block) + 30, 0x0202, 4, 1, len(inside), 0)
    put("DSC00007.ARW", block[:after] + struct.pack(">I", len(block)) + block[after + 4:] + more + inside)
    # One that begins with a stamp of 16 by 12 pixels without a lens, as Nikon's do. The photo lies behind it.
    with open(os.path.join(KIT, "scenes", "05.jpg"), "rb") as f:
        inside = f.read()
    stamp = bytes(range(192)) * 3
    second = 10 + 12 * 14 + 4 + 6
    entries = [(0x00FE, 4, 1), (0x0100, 4, 16), (0x0101, 4, 12), (0x0102, 3, 0), (0x0103, 3, 1), (0x0106, 3, 2), (0x010F, 2, 0), (0x0111, 4, second + 30),
               (0x0112, 3, 1), (0x0115, 3, 3), (0x0116, 4, 12), (0x0117, 4, len(stamp)), (0x011C, 3, 1), (0x014A, 4, second)]
    head = b"MM\0*\0\0\0\x08" + struct.pack(">H", len(entries))
    for tag, kind, number in entries:
        if tag == 0x0102:
            head += struct.pack(">HHII", tag, kind, 3, second - 6)
        elif tag == 0x010F:
            head += struct.pack(">HHI", tag, kind, 4) + b"NIK\0"
        else:
            head += struct.pack(">HHI", tag, kind, 1) + (struct.pack(">HH", number, 0) if kind == 3 else struct.pack(">I", number))
    head += b"\0" * 4 + struct.pack(">HHH", 8, 8, 8)
    head += struct.pack(">HHHIIHHIII", 2, 0x0201, 4, 1, second + 30 + len(stamp), 0x0202, 4, 1, len(inside), 0)
    put("DSC_0008.NEF", head + stamp + inside)
    put("notes.txt", b"Made up.")
    if sys.platform == "darwin":
        subprocess.run(["sips", "-s", "format", "heic", os.path.join(folder, "DSCF0002.JPG"), "--out", os.path.join(folder, "IMG_0006.HEIC")],
                       check=True, stdout=subprocess.DEVNULL)


def attempts(mount):
    """Every way to change a file of the image. The files are made up, and all of these must fail."""
    def at(name):
        return os.path.join(mount, name)

    photo = at("DSCF0001.JPG")
    ways = {
        "make a file": lambda: open(at("new.jpg"), "xb").close(),
        "make a folder": lambda: os.mkdir(at("new")),
        "make a link": lambda: os.symlink(photo, at("link.jpg")),
        "make a second name": lambda: os.link(photo, at("second.jpg")),
        "write into a photo": lambda: open(photo, "r+b").close(),
        "add to a photo": lambda: open(photo, "ab").close(),
        "empty a photo": lambda: os.truncate(photo, 0),
        "change its date": lambda: os.utime(photo, (0, 0)),
        "change who may read it": lambda: os.chmod(photo, 0o600),
        "rename a photo": lambda: os.rename(at("Drawing.png"), at("Other.png")),
        "move a photo to another folder": lambda: os.rename(at("Saved.webp"), at("Trip/Saved.webp")),
        "put another in its place": lambda: os.replace(at("DSCF0002.JPG"), photo),
        "remove a photo": lambda: os.unlink(at("Trip/DSCF0003.JPG")),
        "remove a folder": lambda: os.rmdir(at("Empty")),
    }
    done = []
    for name, way in ways.items():
        try:
            way()
            done.append(name)
        except OSError:
            pass
    return len(ways), done


def make_patiently(trial, folder, keep, waits=(0, 3, 10)):
    """A busy Mac now and then refuses an image and makes it a moment later. Each try has a name of its own."""
    for wait in waits:
        time.sleep(wait)
        trial.image = os.path.join(keep, "copies-%d.dmg" % wait)
        try:
            return trial.make(folder)
        except Refused:
            print("      macOS did not make the disk image after %d seconds" % wait, flush=True)
    with open(os.path.join(trial.path, "what macOS said.txt"), encoding="utf-8") as said:
        raise Refused("macOS could not make the disk image: " + said.read())


@contextlib.contextmanager
def made_up():
    """The folder of a trial with made up photos, for the window checks. The image is made once and used again."""
    with tempfile.TemporaryDirectory(prefix="folium-first-look-") as work:
        trial = Trial(work)
        if not MADE:
            keep = tempfile.mkdtemp(prefix="folium-made-up-")
            folder = os.path.join(keep, "copies")
            os.mkdir(folder)
            make_up(folder)
            open(os.path.join(folder, MARK), "xb").close()
            make_patiently(trial, folder, keep)
            MADE.append(trial.image)
        trial.attach(MADE[0])
        try:
            yield trial.path
        finally:
            trial.detach()


MADE = []


# MARK: Folium

def start(trial, program, wait):
    """Starts Folium on the image and prints its table as soon as it is there. Returns whether it came."""
    app = subprocess.Popen([program, "--first-look", trial.path], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                           stderr=open(os.path.join(trial.path, "what Folium said.txt"), "ab"), text=True, errors="replace")
    is_complete = False
    # Nobody sits in front of a check, so it ends by itself.
    end = threading.Timer(300, app.kill)
    end.daemon = True
    if not wait:
        end.start()
    for line in app.stdout:
        if line.startswith("FOLIUM-FIRST-LOOK-DONE"):
            is_complete = True
            if wait:
                print(EYES, flush=True)
            else:
                app.terminate()
        elif line.startswith("FOLIUM-FIRST-LOOK-AT "):
            done, of = (int(word) for word in line.split()[1:3])
            if done % 10 == 0:
                print("  %d of %d" % (done, of), flush=True)
        elif line.startswith("FOLIUM-FIRST-LOOK "):
            words = line.rstrip("\n").split(" ", 1)[1]
            trial.note("table", words)
            print(words, flush=True)
        else:
            trial.note("what Folium said", line.rstrip("\n"))
    app.wait()
    end.cancel()
    return is_complete


def build_lens():
    """Builds the program that measures how far a lens bends. It opens no window and writes nothing."""
    place = os.path.join(TREE, "develop")
    builder.find_cargo()
    builder.run(["cargo", "build", "--release", "--locked", "--example", "lens"], cwd=place)
    return os.path.join(place, "target", "release", "examples", "lens")


def measure(trial, program, found):
    """Lets it measure up to 25 files of each kind and prints its numbers. Returns whether it came to the end."""
    chosen = []
    for kind in (".arw", ".raf"):
        all_ = sorted(path for path in found if path.lower().endswith(kind))
        chosen += all_[::max(1, -(-len(all_) // 25))]
    if not chosen:
        raise Refused("There is no RAW file of a Sony or a Fujifilm camera in this folder.")
    print("Measuring %d files. Each takes some seconds.\n" % len(chosen), flush=True)
    for number, path in enumerate(chosen, 1):
        trial.note("files that were measured", "%d  %s" % (number, path))
        with open(os.path.join(trial.path, "what Folium said.txt"), "ab") as said:
            done = subprocess.run([program, os.path.join(trial.mount, path)], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                  stderr=said, text=True, errors="replace")
        words = done.stdout.strip().replace("File 1: ", "", 1) if done.returncode == 0 else "the program stopped"
        trial.note("lenses", "%d: %s" % (number, words))
        print("%d: %s" % (number, words), flush=True)
    return True


@contextlib.contextmanager
def kept(path):
    """Everything that is printed meanwhile goes to a file, also by the programs that are started. It could hold names."""
    sys.stdout.flush()
    before = os.dup(1), os.dup(2)
    with open(path, "ab") as f:
        os.dup2(f.fileno(), 1)
        os.dup2(f.fileno(), 2)
        try:
            yield
        finally:
            sys.stdout.flush()
            for number, old in zip((1, 2), before):
                os.dup2(old, number)
                os.close(old)


BEFORE = """
The copies take %.1f GB, and the disk image as much again. The catalog holds small pictures of them, and where they were taken
if the files say so. Folium does not encrypt it. Backups of this Mac include all of that until you remove the folder by hand:
  ~/Folium First Look/%s
"""
BEFORE_LENS = """
The copies take %.1f GB, and the disk image as much again. What is noted beside it holds file names and numbers, in
  ~/Folium First Look/%s
"""
EYES = """
The table is complete. It does not see what only you can see. Please look in the window at:
  - a RAW file beside its JPEG: select the photo and press Shift-C. An edited JPEG may look different
  - a RAW file without a JPEG: Space shows the picture that the camera has put into it, and E what Folium develops. Folium
    starts neutral, so they differ a little. Grey and skin have no cast
  - pictures that you took upright: none stands on its side or on its head
  - a video: select it, press Space and then Return. It plays, with its sound, and the line can be dragged
  - a Live Photo, if there is one: the same keys play it once

When you have seen enough, quit Folium with Command-Q. Then the copies are compared once more.
"""


def first_look(folder, is_synthetic=False, kept_helper=False, kind="release", is_lens=False):
    folder, found = look(folder)
    size = sum(found.values())
    if shutil.disk_usage(os.path.expanduser("~")).free < 2 * size + 5 * 10**9:
        raise Refused("There is not enough room on this Mac for a second set of these copies.")
    trial = Trial()
    print((BEFORE_LENS if is_lens else BEFORE) % (size / 10**9, os.path.basename(trial.path)), flush=True)
    try:
        print("Building Folium. The first time that takes a while, because it compiles the program that develops RAW files.", flush=True)
        with kept(os.path.join(trial.path, "building.txt")):
            if is_lens:
                program = build_lens()
            else:
                builder.build(kept_helper, release=kind == "release")
                program = builder.build_window(kind)
        print("Reading the copies and making the disk image.", flush=True)
        # Somebody may have added a file meanwhile, and that one must be looked at as well.
        folder, found = look(folder)
        before = checksums(folder, found)
        trial.note("checksums before", "\n".join("%s  %s" % (digest, path) for path, digest in before.items()))
        if is_synthetic:
            open(os.path.join(folder, MARK), "xb").close()
        trial.make(folder)
        try:
            trial.attach()
            if not trial.holds(before):
                raise Refused("The disk image does not hold the same as the folder, so Folium does not see it.")
            print("The image is read-only and holds %d files, byte for byte." % len(before), flush=True)
            if is_synthetic:
                count, done = attempts(trial.mount)
                print("%d ways to change it were tried, and %d worked. %s" % (count, len(done), ", ".join(done)), flush=True)
                if done:
                    raise Refused("The image can be changed.")
            if not is_lens:
                print("Folium opens now and reads every file. After that it develops up to 12 of each kind, which takes some minutes.\n"
                      "Leave it open until the table is complete.\n", flush=True)
            is_complete = measure(trial, program, before) if is_lens else start(trial, program, wait=not is_synthetic)
            is_same = trial.is_unchanged(folder, before)
        finally:
            if not trial.detach():
                print("The disk image is still open. Close it with this, or restart the Mac:\n"
                      "  hdiutil detach \"$HOME/Folium First Look/%s/image\"" % os.path.basename(trial.path))
    except Refused:
        raise
    except KeyboardInterrupt:
        raise Refused("You stopped it, so the copies were not compared at the end.") from None
    except (Exception, SystemExit):
        trial.note("what went wrong", traceback.format_exc())
        raise Refused("Something went wrong. What it was is in the new folder.") from None
    print("\nThe copies and the image are the same as before, byte for byte." if is_same
          else "\nTHE COPIES OR THE IMAGE ARE NOT WHAT THEY WERE. Please keep both.")
    if not is_complete:
        raise Refused("Folium did not get to the end of its table.")
    return is_same


# MARK: Self-test

def self_test():
    """Tries folders that must be refused. Each one is made here."""
    home = os.path.realpath(os.path.expanduser("~"))

    def said(folder, stat=os.lstat, home=home, below=BELOW):
        try:
            return "read %d files" % len(look(folder, stat, home, below)[1])
        except Refused as why:
            return str(why)

    def seen(wanted, **changes):
        """macOS says something else about one path, which no test can bring about."""
        def stat(path):
            about = os.lstat(path)
            facts = {name: getattr(about, name) for name in ("st_dev", "st_uid", "st_size", "st_mode")}
            facts.update({"st_flags": 0}, **(changes if os.path.basename(path) == wanted else {}))
            return argparse.Namespace(**facts)
        return stat

    with tempfile.TemporaryDirectory(prefix="folium-self-test-", dir=home) as work:
        def folder(name, *files):
            os.makedirs(os.path.join(work, name))
            for file in files:
                os.makedirs(os.path.dirname(os.path.join(work, name, file)), exist_ok=True)
                open(os.path.join(work, name, file), "xb").close()
            return os.path.join(work, name)

        good = folder("good", "a.jpg", "in/b.jpg", ".DS_Store")
        many = folder("many", *["%d.jpg" % n for n in range(MOST_FILES)] + [".DS_Store"])
        linked = folder("linked", "a.jpg")
        os.symlink(good, os.path.join(linked, "in"))
        vanishing = folder("vanishing", "Anna.jpg")

        def gone(path):
            if path.endswith("Anna.jpg"):
                raise FileNotFoundError(2, "gone", path)
            return os.lstat(path)

        up = folder("up")
        make_up(up)
        wrong = [
            ("a good folder, without hidden files", said(good), "read 2 files"),
            ("as many as there may be", said(many), "read %d files" % MOST_FILES),
            ("one more", said(folder("more", *["%d.jpg" % n for n in range(MOST_FILES + 1)])), "more than"),
            ("too large", said(good, seen("a.jpg", st_size=MOST_BYTES + 1)), "more than"),
            ("the home folder", said(home), "more than copies"),
            ("the folder above it", said(os.path.dirname(home)), "more than copies"),
            ("none", said(os.path.join(work, "none")), "no such folder"),
            ("an empty one", said(folder("empty", ".DS_Store")), "is empty"),
            ("a folder that vanishes", said(vanishing, gone), "does not let"),
            ("a link in it", said(linked), "holds a link"),
            ("a library in it", said(folder("holds", "a.jpg", "My.photoslibrary/b.jpg")), "library of a program"),
            ("a folder in a library", said(folder("My.photoslibrary/originals", "b.jpg")), "inside a library"),
            ("Library", said(folder("Library/OneDrive", "a.jpg"), home=work), "inside Library"),
            ("Library in small letters", said(folder("home/library/OneDrive", "a.jpg"), home=os.path.join(work, "home")), "inside Library"),
            ("another disk", said(good, seen("good", st_dev=-1)), "another disk"),
            ("a file in a cloud", said(good, seen("a.jpg", st_flags=SF_DATALESS)), "in a cloud"),
            ("a folder in a cloud", said(good, seen("in", st_flags=SF_DATALESS)), "in a cloud"),
            ("somebody else's file", said(good, seen("b.jpg", st_uid=-1)), "somebody else"),
            ("the mark of made up files", said(folder("marked", "a.jpg", MARK)), "made up"),
            ("the files that are made up", said(up)[:4], "read"),
        ]
        # Nothing of what programs print while Folium is built may be seen, because it holds the name of the home folder.
        with kept(os.path.join(work, "said.txt")):
            # Python may keep this back until the end, so the order is not known.
            print("python")
            subprocess.run(["echo", "program"], check=True)
        with open(os.path.join(work, "said.txt")) as f:
            wrong.append(("what is printed meanwhile", " ".join(sorted(f.read().split())), "program python"))
        # A wrong command may hold the name of a folder, and argparse would print it.
        said_so = subprocess.run([sys.executable, "-B", os.path.abspath(__file__), "/x/Photos", "of", "Anna"], stdout=subprocess.PIPE,
                                 stderr=subprocess.STDOUT, text=True).stdout
        wrong.append(("a name without quotation marks", "kept" if "Anna" not in said_so and "quotation" in said_so else said_so, "kept"))
        # A copy that is gone is a difference, and no reason to stop with an error.
        trial = Trial(os.path.join(work, "trials"))
        lost = trial.is_unchanged(good, {"gone.jpg": ""})
        os.rmdir(trial.mount)
        trial.mount = good
        sums = checksums(good, look(good)[1])
        wrong.append(("a copy that is gone", str([lost, trial.is_unchanged(good, sums), trial.is_unchanged(up, sums)]), "[False, True, False]"))
        wrong.append(("an earlier first look", said(trial.path, below=work), "earlier first look"))
        # A way to change a file that works must be noticed. This folder is not read-only.
        count, done = attempts(up)
        wrong.append(("ways to change a file", "%d of %d" % (len(done), count), "%d of %d" % (count, count)))
    failed = [name for name, found, wanted in wrong if wanted not in found]
    for name, found, wanted in wrong:
        print("  %-28s %s" % (name, "ok" if name not in failed else "FAIL: %s, not %s" % (found, wanted)))
    if failed:
        sys.exit("FIRST LOOK: SELF-TEST FAILED")
    print("FIRST LOOK: SELF-TEST PASSED")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    # Its own words would repeat what was typed, and that can hold a name.
    parser.error = lambda _: sys.exit("NOT DONE. Name one folder with copies, in quotation marks, or --synthetic.")
    parser.add_argument("folder", nargs="?")
    parser.add_argument("--synthetic", action="store_true")
    parser.add_argument("--lens", action="store_true", help="measure only what the camera noted about its lens")
    parser.add_argument("--kept-helper", action="store_true", help="take the helper that is there")
    parser.add_argument("--build", choices=["debug", "release"], default="release", help="a check takes what it has built already")
    parser.add_argument("--self-test", action="store_true", help="whether the wrong folders are refused, on any computer")
    args = parser.parse_args()
    if args.self_test:
        return self_test()
    if bool(args.folder) == args.synthetic:
        parser.error("")
    if sys.platform != "darwin":
        sys.exit("NOT DONE. This needs macOS.")
    try:
        if not args.synthetic:
            sys.exit(0 if first_look(args.folder, False, args.kept_helper, args.build, args.lens) else 1)
        # Among the temporary files, because nobody needs these again.
        with tempfile.TemporaryDirectory(prefix="folium-made-up-") as folder:
            make_up(folder)
            sys.exit(0 if first_look(folder, True, args.kept_helper, args.build, args.lens) else 1)
    except Refused as why:
        where = ""
        if why.path:
            os.makedirs(BELOW, exist_ok=True)
            with open(os.path.join(BELOW, "not done.txt"), "a", encoding="utf-8", errors="replace") as f:
                f.write("%s\n%s\n\n" % (why, why.path))
            where = " Which one it was is in ~/Folium First Look/not done.txt."
        sys.exit("NOT DONE. " + str(why) + where)
    except KeyboardInterrupt:
        sys.exit("NOT DONE. You stopped it.")


if __name__ == "__main__":
    main()
