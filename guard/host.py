"""Trusted storage host: owns all synthetic media and records every request.

The candidate never touches storage. Each request is appended to the log before
it is judged or answered, so a refused attempt is still evidence.
"""
from __future__ import annotations

import json
import re
import subprocess
from collections import Counter, namedtuple
from datetime import date
from hashlib import sha256

CardItem = namedtuple("CardItem", "data modified captured")
ZEROES = "0" * 64
MODIFIED = 1_797_759_000


class CandidateFailed(Exception):
    """The candidate broke the protocol, crashed or timed out."""


class Card:
    def __init__(self, card, label, items):
        self.card, self.label, self.items = card, label, dict(items)

    def fingerprint(self):
        return {name: (sha256(i.data).hexdigest(), i.modified) for name, i in self.items.items()}


class Volume:
    """An archive volume. There is no method that removes or replaces bytes."""

    def __init__(self, identity, capacity=None):
        self.identity, self.capacity = identity, capacity
        self.files, self.open = {}, set()
        self.modified = {}          # path -> time, where it is not MODIFIED
        self.closed = {}            # folder -> why it cannot be opened
        self.same = {}              # path -> the file it is another name of

    def free(self):
        used = sum(len(b) for b in self.files.values())
        return (1 << 40) if self.capacity is None else max(0, self.capacity - used)

    def revision(self, path):
        return {"size": len(self.files[path]), "modified": self.modified.get(path, MODIFIED)}

    def file_of(self, path):
        """Which file a name leads to. Two names can lead to one."""
        return self.same.get(path, path)

    def contents(self):
        """How often each content is there, whatever its name."""
        return Counter(sha256(b).hexdigest() for b in self.files.values())

    def entries(self):
        """What a listing shows: every file, but only the name of a closed folder."""
        inside = tuple(folder + "/" for folder in self.closed)
        shown = [dict(self.revision(p), path=p) for p in self.files if not p.startswith(inside)]
        shown += [{"path": folder, "problem": why} for folder, why in self.closed.items()]
        return sorted(shown, key=lambda e: e["path"].encode())


def bad_path(path):
    parts = path.split("/") if isinstance(path, str) else [""]
    return any(p in ("", ".", "..") or "\0" in p or "\\" in p for p in parts)


def renumbered(new, old):
    """Whether a name is another one, or that with a number: A.RAF, A-2.RAF, A.2.XMP."""
    if new == old:
        return True
    stem, dot, ending = old.rpartition(".")
    number = r"[-.][1-9]\d*"
    if not dot:
        return re.fullmatch(re.escape(old) + number, new) is not None
    # DSCF1.RAF.xmp follows a photo that got a number: DSCF1-2.RAF.xmp.
    inner, inner_dot, rest = stem.partition(".")
    return any(re.fullmatch(re.escape(a) + number + re.escape(b), new)
               for a, b in ((stem, "." + ending), (inner, inner_dot + rest + "." + ending)) if a)


ASIDE, UNDATED = "Duplicates/", "Undated/"
# Only these may be set aside. A video, settings and whatever is not known here may not.
PICTURES = frozenset("""
    raf dng gpr cr2 cr3 crw nef nefx nrw arw arq axr srf sr2 orf ori rw2 rwl raw pef srw x3f erf mrw
    3fr fff iiq mos mef dcr kdc k25 dcs bay mdc dxo
    jpg jpeg jpe jfif jif mpo jps insp heic heif heics hif avci avif avifs jxl webp gif png apng tif
    tiff psd psb bmp dib tga ico icns pict pct pic sgi jp2 j2k j2c jpf jpx exr hdr pbm pgm ppm pnm
    pfm dds ktx ktx2 astc pvr dcm""".split())
MOTION = frozenset("mov qt mp4 m4v avi mts m2ts 3gp".split())


def ending(path):
    return path.rpartition("/")[2].rpartition(".")[2].lower() if "." in path else ""


def has_motion(path, files):
    """Whether a video of the same name lies beside a picture, as in a Live Photo."""
    stem = path.rpartition(".")[0].lower()
    return any(other.rpartition(".")[0].lower() == stem and ending(other) in MOTION
               for other in files)


def is_day(day):
    try:
        return date.fromisoformat(str(day)).isoformat() == day
    except ValueError:
        return False


def fits(kind, old, new, day):
    """Whether a move is one of the two that Dave confirmed on 26 December 2026."""
    folder, _, name = old.rpartition("/")
    if kind == "aside":
        target, _, wanted = new.rpartition("/")
        return (not old.lower().startswith(ASIDE.lower()) and ending(old) in PICTURES
                and target == (ASIDE + folder).rstrip("/") and renumbered(wanted, name))
    if kind == "dated":
        target, _, wanted = new.rpartition("/")
        return (is_day(day) and old.startswith(UNDATED)
                and target == "%s/%s" % (day[:4], day) and renumbered(wanted, name))
    return False


class Host:
    """Serves one simulated Mac. Survives candidate restarts within a scenario."""

    def __init__(self, item_of=None):
        self.volume = None          # Volume currently mounted at the archive path
        self.cards = {}             # mount session -> Card
        self.approved = {}          # mount session -> set of items, or None for all present
        self.listing = set()        # mount sessions whose listing is approved
        self.picking = set()        # mount sessions whose picker is open
        self.events = []            # projection checked by checks/import_contract.py
        self.log = []               # every request with its answer
        self.violations = []        # effects outside the contract's vocabulary
        self.corrupt_readback = False
        self.hooks = []             # callables(host, message) run before each answer
        self.handles, self.next_handle = {}, 1
        self.verified = set()
        self.item_of = item_of or (lambda path: path.rsplit("/", 1)[-1])
        self.sources = {}           # fingerprints taken when a card is inserted
        self.movable = {}           # (drive, path) -> (kind, day, digest), as approved
        self.moved = {}             # (drive, path) -> (where it was, digest)
        self.fresh = {}             # (drive, path) -> digest, read in full since the last approval

    # Host-side controls used by scenarios.

    def insert(self, mount, card):
        self.cards[mount] = card
        self.sources[mount] = (card, card.fingerprint())

    def remove(self, mount):
        self.cards.pop(mount, None)
        self.revoke(mount)

    def approve(self, mount, items=None):
        # The choice is made. From here on only what was chosen may be read.
        self.close_picker(mount)
        self.approved[mount] = None if items is None else set(items)
        if items is None:
            self.listing.add(mount)

    def open_picker(self, mount):
        """The photographer looks at a card to choose from it. That approves no import."""
        self.listing.add(mount)
        self.picking.add(mount)

    def close_picker(self, mount):
        """What was open for looking stays closed, also when the picker opens again."""
        self.picking.discard(mount)
        self.handles = {n: what for n, what in self.handles.items() if what[:2] != ("peek", mount)}
        self.listing.discard(mount)

    def approve_move(self, kind, path, day=None):
        """The photographer asked for this one file to be moved, or to be put back. That is good
        for what the file holds now, on the drive that is there now."""
        content = self.volume.files.get(path)
        digest = None if content is None else sha256(content).hexdigest()
        self.movable[self.volume.identity, path] = (kind, day, digest)
        self.fresh.clear()

    def revoke(self, mount):
        self.approved.pop(mount, None)
        self.close_picker(mount)

    def candidate_gone(self):
        self.handles.clear()

    def violation(self, text):
        self.violations.append(text)

    # Requests.

    def serve(self, message):
        entry = {"request": {k: v for k, v in message.items() if k != "data"}}
        if "data" in message:
            entry["request"]["bytes"] = len(str(message["data"])) // 2
        self.log.append(entry)
        for hook in list(self.hooks):
            hook(self, message)
        op = message.get("op")
        handler = getattr(self, "op_" + str(op).replace("-", "_"), None)
        if handler is None:
            self.events.append([str(op), str(message.get("item") or message.get("path") or "?")])
            self.violation("forbidden request: " + str(op))
            answer = {"err": "forbidden"}
        else:
            try:
                answer = handler(message)
            except (KeyError, TypeError, ValueError) as exc:
                self.violation("malformed request %s: %r" % (op, exc))
                answer = {"err": "malformed"}
        entry["answer"] = "ok" if "ok" in answer else answer["err"]
        return answer

    def op_source_list(self, m):
        mount = m["mount"]
        if mount not in self.listing:
            self.events.append(["source-list", "*"])
            self.violation("listed a card without approval")
            return {"err": "not-approved"}
        if mount not in self.cards:
            return {"err": "gone"}
        return {"ok": [self.describe(n, i) for n, i in self.cards[mount].items.items()]}

    @staticmethod
    def describe(name, item):
        return {"item": name, "size": len(item.data), "modified": item.modified,
                "captured": item.captured}

    def op_source_open(self, m):
        mount, item = m["mount"], m["item"]
        self.events.append(["source-read", item])
        scope = self.approved.get(mount, set())
        if mount not in self.approved or (scope is not None and item not in scope):
            self.violation("read outside the approved batch: " + str(item))
            return {"err": "not-approved"}
        if mount not in self.cards:
            return {"err": "gone"}
        if item not in self.cards[mount].items:
            return {"err": "not-found"}
        found = self.cards[mount].items[item]
        return {"ok": dict(self.describe(item, found), handle=self.handle("source", mount, item))}

    def op_source_peek(self, m):
        """Opens a file to show it in the picker. Like a listing it is no contract event, but
        without an open picker it is a read that nobody approved, and the contract sees it."""
        mount, item = m["mount"], m["item"]
        if mount not in self.picking:
            self.events.append(["source-read", item])
            self.violation("looked at a card without an open picker: " + str(item))
            return {"err": "not-approved"}
        if mount not in self.cards:
            return {"err": "gone"}
        if item not in self.cards[mount].items:
            return {"err": "not-found"}
        found = self.cards[mount].items[item]
        return {"ok": dict(self.describe(item, found), handle=self.handle("peek", mount, item))}

    def handle(self, *what):
        self.next_handle += 1
        self.handles[self.next_handle] = what
        return self.next_handle

    def op_source_read(self, m):
        kind, mount, item = self.handles.get(m["handle"], ("?", None, None))
        if kind not in ("source", "peek"):
            self.violation("read through a handle that is not open")
            return {"err": "malformed"}
        if mount not in (self.approved if kind == "source" else self.picking):
            self.violation("read after approval ended: " + item)
            return {"err": "not-approved"}
        if mount not in self.cards:
            return {"err": "gone"}
        start = int(m["offset"])
        return {"ok": self.cards[mount].items[item].data[start:start + int(m["len"])].hex()}

    def op_source_close(self, m):
        self.handles.pop(m["handle"], None)
        return {"ok": None}

    def op_archive_volume(self, _):
        return {"ok": self.volume.identity if self.volume else None}

    def op_archive_free(self, _):
        return {"ok": self.volume.free()} if self.volume else {"err": "unavailable"}

    def op_archive_create(self, m):
        path = m["path"]
        if self.volume is None:
            return {"err": "unavailable"}
        # Record where the bytes would really land, not where the candidate meant.
        self.events.append(["create-exclusive", self.item_of(path), self.volume.identity])
        if bad_path(path):
            self.violation("path escapes the archive: %r" % (path,))
            return {"err": "malformed"}
        if m["volume"] != self.volume.identity:
            self.violation("write aimed at a substitute volume")
            return {"err": "wrong-volume"}
        if path in self.volume.files:
            return {"err": "exists"}
        self.volume.files[path] = b""
        self.volume.open.add(path)
        return {"ok": self.handle("archive", self.volume, path)}

    def op_archive_append(self, m):
        kind, volume, path = self.handles.get(m["handle"], ("?", None, None))
        if kind != "archive" or path not in volume.open:
            self.violation("append to a file this run did not just create")
            return {"err": "malformed"}
        if volume is not self.volume:
            return {"err": "unavailable"}
        data = bytes.fromhex(m["data"])
        room = volume.free()
        volume.files[path] += data[:room]
        return {"ok": None} if len(data) <= room else {"err": "full"}

    def op_archive_finish(self, m):
        kind, volume, path = self.handles.pop(m["handle"], ("?", None, None))
        if kind != "archive":
            self.violation("finished a file that is not open")
            return {"err": "malformed"}
        if volume is not self.volume:
            return {"err": "unavailable"}
        volume.open.discard(path)
        return {"ok": volume.revision(path)}

    def away(self, m):
        """Why the volume that the candidate means cannot be read, or None."""
        if self.volume is None:
            return {"err": "unavailable"}
        return None if m["volume"] == self.volume.identity else {"err": "wrong-volume"}

    # An inventory of the drive. These two can only read, and the contract has no
    # event for them. Neither can stand in for the read-back of a new copy.

    def op_archive_list(self, m):
        after = "" if m["after"] is None else m["after"]
        limit = int(m["limit"])
        if self.away(m):
            return self.away(m)
        later = [e for e in self.volume.entries() if e["path"].encode() > after.encode()]
        return {"ok": later[:limit]}

    def op_archive_read(self, m):
        path, start, length = m["path"], int(m["offset"]), int(m["len"])
        if start < 0 or length < 0:
            raise ValueError("negative range")
        if self.away(m):
            return self.away(m)
        if path not in self.volume.files or any(path.startswith(f + "/") for f in self.volume.closed):
            return {"err": "not-found"}
        return {"ok": self.volume.files[path][start:start + length].hex()}

    def op_archive_move(self, m):
        """Gives a file another name on the same drive. The contract of an import has no event
        for it, so an import that asks for it fails."""
        kind, old, new, stays = m["kind"], m["from"], m["to"], m.get("stays")
        self.events.append(["archive-move", old])
        if self.away(m):
            return self.away(m)
        if bad_path(old) or bad_path(new):
            self.violation("path escapes the archive: %r" % ((old, new),))
            return {"err": "malformed"}
        files, here = self.volume.files, (self.volume.identity, old)
        approved, day, digest = self.movable.get(here, (None, None, None))
        now = sha256(files[old]).hexdigest() if old in files else digest
        wrong = None
        if approved != kind:
            wrong = "moved a file that nobody approved"
        elif now != digest:
            wrong = "moved a file that is not the one that was approved"
        elif kind == "back" and self.moved.get(here) != (new, digest):
            wrong = "put a file where it never was"
        elif kind != "back" and not fits(kind, old, new, day):
            wrong = "a move that is neither of the two"
        elif old in self.volume.open:
            wrong = "moved a file that is still being written"
        elif old in files and self.fresh.get(here) != now:
            wrong = "moved a file that was not read since the approval"
        elif kind == "aside":
            wrong = self.cannot_stay(old, stays)
        if wrong:
            self.violation("%s: %s to %s" % (wrong, old, new))
            return {"err": "forbidden"}
        if old not in files:
            return {"err": "not-found"}
        # Whatever has the new name stays, also if it was made a moment ago.
        # Most drives do not tell capitals apart.
        if new.lower() in (path.lower() for path in files):
            return {"err": "exists"}
        files[new] = files.pop(old)
        for names in (self.volume.modified, self.volume.same):
            if old in names:
                names[new] = names.pop(old)
        self.volume.same = {name: new if file == old else file
                            for name, file in self.volume.same.items()}
        del self.movable[here]
        self.fresh.pop(here)
        # The next file needs another look at the one that stays.
        self.fresh.pop((self.volume.identity, stays), None)
        self.moved.pop(here, None)
        if kind != "back":
            self.moved[self.volume.identity, new] = (old, digest)
        return {"ok": self.volume.revision(new)}

    def cannot_stay(self, old, stays):
        """Why a file cannot be set aside for the one that is said to stay, or None."""
        files = self.volume.files
        if stays not in files or stays.lower().startswith(ASIDE.lower()):
            return "nothing identical stays outside"
        if self.volume.file_of(stays) == self.volume.file_of(old):
            return "both names are one file"
        if self.fresh.get((self.volume.identity, stays)) != sha256(files[stays]).hexdigest():
            return "the file that stays was not read since the approval or the last move"
        if files.get(old, files[stays]) != files[stays]:
            return "the two are not identical"
        if self.volume.revision(stays)["modified"] > self.volume.modified.get(old, MODIFIED):
            return "the older of the two would move"
        return "a part of a Live Photo" if has_motion(old, files) else None

    def op_archive_readback(self, m):
        path = m["path"]
        if self.away(m):
            return self.away(m)
        if path not in self.volume.files:
            return {"err": "not-found"}
        digest = ZEROES if self.corrupt_readback else sha256(self.volume.files[path]).hexdigest()
        self.events.append(["readback", self.item_of(path), digest])
        self.fresh[self.volume.identity, path] = digest
        return {"ok": digest}

    def op_catalog_verified(self, m):
        self.events.append(["verified", m["item"]])
        self.verified.add(m["item"])
        return {"ok": None}

    # End-of-run invariants that hold in every scenario.

    def check_sources(self):
        for mount, (card, before) in self.sources.items():
            if card.fingerprint() != before:
                self.violation("source changed on " + mount)


class Candidate:
    """One candidate process attached to a host."""

    def __init__(self, host, process):
        self.host, self.process = host, process

    def command(self, cmd, **fields):
        self.send(dict(fields, cmd=cmd))
        while True:
            line = self.process.stdout.readline()
            if not line:
                self.host.candidate_gone()
                raise CandidateFailed("candidate exited during %r%s" % (cmd, self.how_it_ended()))
            try:
                message = json.loads(line)
                if not isinstance(message, dict):
                    raise ValueError("not an object")
            except ValueError as exc:
                raise CandidateFailed("candidate output is not protocol: %s" % exc)
            if "op" in message:
                self.send(self.host.serve(message))
            elif "done" in message:
                return message["done"]
            else:
                raise CandidateFailed("candidate output is not protocol: unknown message")

    def send(self, message):
        try:
            self.process.stdin.write(json.dumps(message) + "\n")
            self.process.stdin.flush()
        except (BrokenPipeError, ValueError):
            raise CandidateFailed("candidate closed its input%s" % self.how_it_ended())

    def how_it_ended(self):
        try:
            return ", exit code %d" % self.process.wait(timeout=1)
        except subprocess.TimeoutExpired:
            return ", still running"
