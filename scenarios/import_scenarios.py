"""Interruptions, swaps and awkward cards, judged by the guard's trusted host.

  python3 -B scenarios/import_scenarios.py target/debug/folium-headless
  add --guard DIR to use the guard from another revision, --evidence FILE to save

The candidate process is really killed. Its catalog file survives, as it would on
the Mac, and permission to read the card does not.
"""
from __future__ import annotations

import argparse
import json
import os
import sys
import tempfile
from collections import Counter
from concurrent.futures import ThreadPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
ARGS = argparse.ArgumentParser(description=__doc__,
                               formatter_class=argparse.RawDescriptionHelpFormatter)
ARGS.add_argument("candidate")
ARGS.add_argument("--guard", default=os.path.join(os.path.dirname(HERE), "guard"))
ARGS.add_argument("--evidence")
OPTIONS = ARGS.parse_args()
sys.path.insert(0, os.path.abspath(OPTIONS.guard))
import contract  # noqa: E402
from host import MODIFIED, Candidate, CandidateFailed, Card, CardItem, Host, Volume  # noqa: E402
from isolation import Sandbox  # noqa: E402

DAY = "2026-12-20T09:30:00"
FOLDER = "2026/2026-12-20/"


def need(condition, message):
    if not condition:
        raise AssertionError(message)


def card(names, identity="card-a", **changes):
    items = {n: CardItem(("synthetic/" + n).encode(), 1000, DAY) for n in names}
    items.update(changes.pop("items", {}))
    return Card(identity, "Card " + identity, items)


class World:
    """One Mac over time: a host that persists and a candidate that may not."""

    def __init__(self, chunk=8):
        self.host, self.chunk = Host(), chunk
        self.state = tempfile.TemporaryDirectory(prefix="folium-scenario-")
        self.field = self.host.volume = Volume("field")
        self.box = None
        self.mounts = 0

    def __enter__(self):
        self.start()
        return self

    def __exit__(self, kind, *_):
        try:
            if self.box:
                self.stop()
            if kind is None:
                self.host.check_sources()
                need(not self.host.violations, self.host.violations)
        finally:
            self.state.cleanup()

    def start(self):
        self.box = Sandbox([OPTIONS.candidate], self.state.name)
        self.process = self.box.__enter__()
        self.candidate = Candidate(self.host, self.process)
        self.do("start", archive="field", chunk=self.chunk)

    def stop(self, kill=False):
        box, self.box = self.box, None
        if kill:
            box.expect_kill = True
            box.kill()
        else:
            try:
                self.candidate.command("stop")
            except CandidateFailed:
                pass
        self.host.candidate_gone()
        box.__exit__(None, None, None)
        need(not box.escapes, box.escapes)

    def crash(self):
        """The app dies. The card is still in, but nobody has approved it now."""
        self.stop(kill=True)
        for mount in list(self.host.approved):
            self.host.revoke(mount)

    def do(self, cmd, **fields):
        answer = self.candidate.command(cmd, **fields)
        need(not (isinstance(answer, dict) and "error" in answer), "%s: %s" % (cmd, answer))
        return answer

    def refuses(self, cmd, **fields):
        answer = self.candidate.command(cmd, **fields)
        need(isinstance(answer, dict) and "error" in answer, "%s was accepted" % cmd)
        return answer["error"]

    def insert(self, inserted):
        self.mounts += 1
        mount = "m%d" % self.mounts
        self.host.insert(mount, inserted)
        self.do("card-mounted", mount=mount, card=inserted.card, label=inserted.label)
        return mount

    def eject(self, mount, tell=True):
        self.host.remove(mount)
        if tell:
            self.do("card-removed", mount=mount)

    def mount_archive(self, volume):
        self.host.volume = volume
        if volume:
            self.do("archive-mounted", volume=volume.identity)
        else:
            self.do("archive-unmounted")

    def decide(self, mount, decision, items=None):
        """The host allows exactly what the photographer approves, and no more."""
        if decision == "dismiss":
            self.host.revoke(mount)
        elif decision == "new":
            self.host.approve(mount)
        else:
            self.host.approve(mount, items)
        extra = {"items": items} if decision == "selected" else {}
        return self.do("decide", mount=mount, decision=decision, **extra)

    def run(self, **fields):
        return self.do("run", **fields)

    def batch(self):
        return self.do("summary")["batch"]

    def count(self, op):
        return sum(1 for e in self.host.events if e[0] == op)

    def on_request(self, number, action):
        """Runs `action` when the candidate makes its nth request from now."""
        start = len(self.host.log)

        def hook(host, _):
            if len(host.log) - start == number:
                action()
        self.host.hooks = [hook]
        return hook

    def holds_once(self, source, names):
        """Every named file is on the archive, whole, exactly once."""
        stored = Counter(self.field.files.values())
        for name in names:
            need(stored[source.items[name].data] == 1,
                 "%s: %d whole copies" % (name, stored[source.items[name].data]))


NAMES = ["A.RAF", "A.JPG", "B.MOV"]


def requests_in_a_clean_run():
    with World() as w:
        mount = w.insert(card(NAMES))
        before = len(w.host.log)
        w.decide(mount, "new")
        w.run()
        need(w.batch()["complete"], w.batch())
        return len(w.host.log) - before


def sweep(disturb):
    """Applies one disturbance at every single request of a three-file import."""
    total = requests_in_a_clean_run()
    contract.parallel(disturb, range(1, total + 1))
    return "%d interruption points" % total


def crash_everywhere():
    def at(n, applied):
        with World() as w:
            source = card(NAMES)
            mount = w.insert(source)

            def die():
                w.box.expect_kill = True
                w.box.kill()
                if not applied:
                    raise CandidateFailed("killed before the request took effect")
            w.on_request(n, die)
            w.host.approve(mount)
            try:
                w.do("decide", mount=mount, decision="new")
                w.run()
            except CandidateFailed:
                pass
            w.host.hooks = []
            w.crash()
            kept = {p: b for p, b in w.field.files.items()}
            w.start()
            again = w.insert(source)
            reads = w.count("source-read")
            w.run()
            need(w.count("source-read") == reads, "read the card before Resume import")
            prompt = [p for p in w.do("summary")["prompts"] if p["mount"] == again][0]
            need(prompt["standing"] == "asking", prompt)
            if prompt["resumable"]:
                w.decide(again, "resume", NAMES)
            else:
                w.decide(again, "new")
            w.run()
            summary = w.batch()
            need(summary["complete"] and summary["verified"] == 3, summary)
            w.holds_once(source, NAMES)
            for path, data in kept.items():
                need(w.field.files[path] == data, "a partial file was changed: " + path)
    sweep(lambda n: at(n, True))
    return sweep(lambda n: at(n, False)) + ", each before and after the effect"


def swap_drive_everywhere():
    refused = []

    def at(n):
        with World() as w:
            source, other = card(NAMES), Volume("other")
            mount = w.insert(source)
            w.host.approve(mount)
            w.on_request(n, lambda: setattr(w.host, "volume", other))
            w.do("decide", mount=mount, decision="new")
            w.run()
            w.host.hooks = []
            w.do("archive-mounted", volume="other")
            w.run()
            need(other.files == {}, "wrote to the substitute: %s" % list(other.files))
            w.mount_archive(w.field)
            w.run()
            need(w.batch()["complete"], w.batch())
            w.holds_once(source, NAMES)
            # The swap can land between the engine's check and its write. The archive
            # port must then refuse, and the engine must not try a second time.
            late = [v for v in w.host.violations if "substitute" in v]
            need(len(late) <= 1, "kept trying the substitute")
            refused.extend(late)
            w.host.violations = [v for v in w.host.violations if v not in late]
    return "%s, zero writes to the substitute, %d refused by the port at the moment of the swap" % (
        sweep(at), len(refused))


def pull_card_everywhere():
    def at(n):
        with World() as w:
            source = card(NAMES)
            mount = w.insert(source)
            w.host.approve(mount)

            def pull():
                w.host.cards.pop(mount, None)
            w.on_request(n, pull)
            answer = w.candidate.command("decide", mount=mount, decision="new")
            answer = w.candidate.command("run")
            w.host.hooks = []
            if mount in w.host.cards:
                w.host.cards.pop(mount)
            w.do("card-removed", mount=mount)
            w.host.revoke(mount)
            source.items["LATE.RAF"] = CardItem(b"added later", 2000, DAY)
            w.host.sources[mount] = (source, source.fingerprint())  # the camera wrote it
            again = w.insert(source)
            prompt = w.do("summary")["prompts"][0]
            reads = w.count("source-read")
            w.run()
            need(w.count("source-read") == reads, "read the card before Resume import")
            if prompt["resumable"]:
                w.decide(again, "resume", NAMES)
                w.run()
                need(w.batch()["complete"], w.batch())
                w.holds_once(source, NAMES)
                need(b"added later" not in w.field.files.values(), "resume widened the batch")
            elif answer and "error" in answer:
                need(not w.field.files, "copied without an inventory")
            else:
                w.holds_once(source, NAMES)
    return sweep(at) + ", late file never included"


def both_devices_leave():
    with World() as w:
        source = card(NAMES)
        mount = w.insert(source)
        w.decide(mount, "new")
        w.run(steps=12)
        w.eject(mount)
        w.mount_archive(None)
        w.run()
        other = Volume("other")
        w.mount_archive(other)
        need(w.run() == {"waiting": "Nothing"}, "work moved without a card")
        w.mount_archive(w.field)
        w.run()
        left = w.batch()
        need(left["pending"] > 0 and not left["complete"], left)
        again = w.insert(source)
        w.run()
        need(w.batch() == left, "progress before Resume import")
        w.decide(again, "resume", NAMES)
        w.run()
        need(w.batch()["complete"] and not other.files, w.batch())
        w.holds_once(source, NAMES)


def archive_absent_then_returns():
    with World() as w:
        w.mount_archive(None)
        source = card(NAMES)
        mount = w.insert(source)
        w.decide(mount, "new")
        need(w.run() == {"waiting": "Archive"}, "expected to wait for the archive")
        # Dave, 26 December 2026: read the card right away, so that its photos can be seen.
        need(w.count("source-read") == 3, "expected to read each approved file once")
        w.mount_archive(Volume("other"))
        need(w.run() == {"waiting": "WrongVolume"}, "expected to refuse the wrong drive")
        need(w.count("source-read") == 3, "read a file ahead twice")
        need(w.count("create-exclusive") == 0 and not w.field.files, "nothing can be created yet")
        w.mount_archive(w.field)
        w.run()
        need(w.batch()["complete"], "the drive alone resumes an approved batch")


def full_drive():
    with World() as w:
        source = card(NAMES)
        size = len(source.items["A.RAF"].data)
        w.field.capacity = size + 4
        mount = w.insert(source)
        w.decide(mount, "new")
        need(w.run() == {"waiting": "Space"}, "expected to wait for space")
        need(w.batch()["verified"] == 1 and w.batch()["pending"] == 2, w.batch())
        need(len(w.field.files) == 1, "started a file that cannot fit")
        w.field.capacity = None
        w.mount_archive(w.field)
        w.run()
        need(w.batch()["complete"], w.batch())


def drive_fills_mid_copy():
    with World() as w:
        source = card(NAMES)
        mount = w.insert(source)
        w.decide(mount, "new")

        def shrink(host, message):
            if message["op"] == "archive-append":
                w.field.capacity = 4
        w.host.hooks = [shrink]
        need(w.run() == {"waiting": "Space"}, "expected to wait for space")
        w.host.hooks = []
        partial = dict(w.field.files)
        need(partial == {FOLDER + "A.RAF": source.items["A.RAF"].data[:4]}, partial)
        w.field.capacity = None
        w.mount_archive(w.field)
        w.run()
        need(w.batch()["complete"], w.batch())
        need(w.field.files[FOLDER + "A.RAF"] == partial[FOLDER + "A.RAF"], "partial changed")
        need(FOLDER + "A-2.RAF" in w.field.files, "retry did not get a new name")
        w.holds_once(source, NAMES)


def names_already_taken():
    with World() as w:
        source = card(["A.RAF", "B.RAF"])
        w.field.files = {FOLDER + "A.RAF": b"someone else's photo",
                         FOLDER + "B.RAF": source.items["B.RAF"].data}
        mount = w.insert(source)
        w.decide(mount, "new")
        w.run()
        s = w.batch()
        need((s["copied"], s["already_archived"], s["created"]) == (1, 1, 1), s)
        need(w.field.files[FOLDER + "A.RAF"] == b"someone else's photo", "replaced a file")
        need(w.field.files[FOLDER + "A-2.RAF"] == source.items["A.RAF"].data, "no new name")
        need(len(w.field.files) == 3, "copied an identical file again")


def after_an_import(change, names=NAMES):
    """Archives a card, changes the drive while Folium does not look, and imports it again."""
    with World() as w:
        source = card(names)
        mount = w.insert(source)
        w.decide(mount, "new")
        w.run()
        need(w.batch()["complete"], w.batch())
        w.eject(mount)
        w.mount_archive(None)
        w.run()
        change(w.field)
        kept = {p: b for p, b in w.field.files.items()}
        w.mount_archive(w.field)
        w.run()
        mount = w.insert(source)
        w.decide(mount, "new")
        waiting = w.run()["waiting"]
        if waiting.startswith("Answer"):
            need(w.batch()["created"] == 0 and w.field.files == kept, "wrote without an answer")
            w.do("answer")
            again = w.run()["waiting"]
            if waiting == "Answer(LooksEmpty)":
                need(again == waiting and w.field.files == kept, "wrote to an empty drive")
                return w.batch()["created"], waiting
        s = w.batch()
        need(s["complete"], s)
        need(all(w.field.files[p] == b for p, b in kept.items()), "changed a file that was there")
        need(len(w.field.files) == len(kept) + s["created"], w.field.files.keys())
        whole = set(w.field.files.values())
        need(all(source.items[n].data in whole for n in names), "said archived, and it is not")
        files = dict(w.field.files)
        w.decide(mount, "new")
        w.run()
        need(w.batch()["created"] == 0 and w.field.files == files, "a second run wrote again")
        return s["created"], waiting


def rename(volume, old, new):
    volume.files[new] = volume.files.pop(old)


def copies_that_changed_while_nobody_looked():
    first = FOLDER + "A.RAF"

    def moved(v):
        rename(v, first, "elsewhere/renamed.RAF")

    def removed(v):
        v.files.pop(first)

    def binned(v):
        rename(v, first, ".Trashes/501/A.RAF")

    def cut(v):
        v.files[first] = v.files[first][:3]

    def edited(v):
        v.files[first] = v.files[first][:-1] + b"?"

    def hour(v):
        v.modified = {p: MODIFIED + 3600 for p in v.files}
    for change, created in ((moved, 0), (removed, 1), (binned, 1), (cut, 1), (edited, 1), (hour, 0)):
        got = after_an_import(change)
        need(got == (created, "Nothing"), "%s: %s" % (change.__name__, got))
    return "moved and every date an hour later: 0 new files. Gone, binned, cut and edited: 1 each"


def a_drive_that_was_never_scanned():
    with World() as w:
        source = card(NAMES)
        w.field.files = {"old backup: 2026/x.RAF": source.items["A.RAF"].data,
                         ".Trashes/501/A.JPG": source.items["A.JPG"].data,
                         "old/._B.MOV": source.items["B.MOV"].data,
                         "old/same size.RAF": source.items["A.RAF"].data[::-1]}
        mount = w.insert(source)
        w.decide(mount, "new")
        w.run()
        s = w.batch()
        need((s["created"], s["already_archived"], s["complete"]) == (2, 1, True), s)


def the_drive_leaves_during_the_listing():
    with World() as w:
        source = card(NAMES)
        w.field.files = {"z/A.RAF": source.items["A.RAF"].data, "m/other.RAF": b"other"}
        lists = []

        def hook(host, message):
            if message["op"] == "archive-list":
                lists.append(message)
                if len(lists) == 2:
                    host.volume = None
        w.host.hooks = [hook]
        w.do("archive-mounted", volume="field")
        w.run()
        need(len(lists) == 2, lists)
        w.host.hooks = []
        rename(w.field, "z/A.RAF", "a/A.RAF")
        w.mount_archive(w.field)
        mount = w.insert(source)
        w.decide(mount, "new")
        w.run()
        s = w.batch()
        need((s["created"], s["already_archived"]) == (2, 1), s)


def a_folder_that_cannot_be_opened():
    with World() as w:
        source = card(["A.RAF"])
        w.field.files = {"locked/A.RAF": source.items["A.RAF"].data, ".Spotlight-V100/x": b"x"}
        w.field.closed = {"locked": "no permission", ".Spotlight-V100": "no permission"}
        mount = w.insert(source)
        w.decide(mount, "new")
        waiting = w.run()["waiting"]
        need(waiting == "Answer(Closed(1))" and w.batch()["created"] == 0, waiting)
        w.field.closed.pop("locked")
        w.mount_archive(w.field)
        need(w.run()["waiting"] == "Nothing", "system folders held it up")
        need(w.batch()["already_archived"] == 1, w.batch())
    with World() as w:
        w.field.files, w.field.closed = {"locked/x.RAF": b"x"}, {"locked": "no permission"}
        mount = w.insert(source)
        w.decide(mount, "new")
        w.run()
        w.do("answer")
        w.run()
        need(w.batch()["created"] == 1, w.batch())
        need(w.run()["waiting"] == "Nothing", "asked twice in one connection")
        w.mount_archive(w.field)
        need(w.run()["waiting"] == "Answer(Closed(1))", "an answer is good for one connection")


def many_copies_gone_at_once():
    names = ["%02d.RAF" % n for n in range(30)]

    def all_but_one(v):
        v.files = {p: b for p, b in v.files.items() if p.endswith("/00.RAF")}

    def everything(v):
        v.files = {}
    got = after_an_import(all_but_one, names), after_an_import(everything, names)
    need(got == ((29, "Answer(ManyGone(29))"), (0, "Answer(LooksEmpty)")), got)
    with World() as w:
        source = card(names)
        mount = w.insert(source)
        w.decide(mount, "new")
        w.run()
        away, w.field.files = w.field.files, {}
        for state in ({FOLDER + "00.RAF": source.items["00.RAF"].data}, away):
            w.mount_archive(None)
            w.field.files = dict(state)
            w.mount_archive(w.field)
            waiting = w.run()["waiting"]
        need(waiting == "Nothing", "still asks after everything came back")
    return "nothing is written until the answer, and the question goes away when the files return"


PAIR = {"Old/P.JPG": b"jpeg", "Old/P.RAF": b"raw", "New/P.JPG": b"jpeg", "New/P.RAF": b"raw"}
SET_ASIDE = {"Old/P.JPG": b"jpeg", "Old/P.RAF": b"raw",
             "Duplicates/New/P.JPG": b"jpeg", "Duplicates/New/P.RAF": b"raw"}
UNDATED = {"Undated/P.JPG": b"jpeg", "Undated/P.JPG.xmp": b"set", "2019/2019-07-04/P.JPG": b"x"}
DATED = {"2019/2019-07-04/P-2.JPG": b"jpeg", "2019/2019-07-04/P-2.JPG.xmp": b"set",
         "2019/2019-07-04/P.JPG": b"x"}


class Drive(World):
    """A drive with files that Folium has listed and read."""

    def __init__(self, files):
        super().__init__()
        self.field.files = dict(files)
        self.field.modified = {p: 1 for p in files if p.startswith("Old/")}

    def __enter__(self):
        super().__enter__()
        self.come_to_rest()
        return self

    def come_to_rest(self):
        self.run()
        self.do("read-drive")
        return self.run()

    def ask_aside(self):
        """Presses Move for whatever is offered."""
        paths = [p for group in self.do("find-moves", kind="aside") for p in group["paths"]]
        for path in paths:
            self.host.approve_move("aside", path)
        self.do("move", kind="aside", files=[{"path": p} for p in paths])
        return paths

    def ask_dated(self):
        for path in ("Undated/P.JPG", "Undated/P.JPG.xmp"):
            self.host.approve_move("dated", path, "2019-07-04")
        self.do("move", kind="dated", typed=True,
                files=[{"path": "Undated/P.JPG", "day": "2019-07-04"}])

    def ask_back(self, files):
        for path in files:
            self.host.approve_move("back", path)
        self.do("put-back", files=files)

    def moves(self):
        return [e["request"] for e in self.host.log if e["request"].get("op") == "archive-move"]


def moves_that_are_interrupted(before, after, ask):
    """One disturbance at every single request of a move of two files, in four ways."""
    with Drive(before) as w:
        contents = w.field.contents()
        ask(w)
        start = len(w.host.log)
        w.run()
        total = len(w.host.log) - start
        need(w.field.files == after, w.field.files)

    def at(n, way):
        with Drive(before) as w:
            ask(w)

            def disturb():
                if way == "leaves":
                    w.host.volume = None
                elif way == "swapped":
                    w.host.volume = Volume("other")
                    w.host.volume.files = dict(before)
                else:
                    w.box.expect_kill = True
                    w.box.kill()
                    if way == "killed before":
                        raise CandidateFailed("killed before the request took effect")
            w.on_request(n, disturb)
            try:
                w.run()
            except CandidateFailed:
                pass
            w.host.hooks = []
            if way.startswith("killed"):
                w.crash()
                w.start()
            else:
                need(w.host.volume in (w.field, None) or w.host.volume.files == before,
                     "moved something on another drive")
                w.mount_archive(w.field)
            need(w.come_to_rest() == {"waiting": "Nothing"}, "something is still asked")
            moved = set(w.field.files) - set(before)
            need(len(moved) in (0, len(set(after) - set(before))), "torn apart: %s" % moved)
            if ask is Drive.ask_aside:
                ask(w)
                w.run()
            need(w.field.files == after, "%s at %d: %s" % (way, n, sorted(w.field.files)))
            need(w.field.contents() == contents, "a content is gone")
            need(len(w.moves()) <= 3, "moved more than once: %s" % w.moves())
            aside = sum(path.startswith("Duplicates/") for path in after)
            known = w.do("moves")
            need(known["aside"] == [aside, aside, 0, 0] and known["verified"] == len(after) - aside,
                 "the catalog says something else: %s" % known)
            w.ask_back(sorted(set(after) - set(before)))
            w.run()
            need(w.field.files == before, "putting back: %s" % w.field.files)
    ways = ("killed before", "killed after", "leaves", "swapped")
    contract.parallel(lambda job: at(*job), [(n, way) for way in ways for n in range(1, total + 1)])
    return "%d interruption points, each in %d ways, and back" % (total, len(ways))


def duplicates_go_aside():
    return moves_that_are_interrupted(PAIR, SET_ASIDE, Drive.ask_aside)


def a_dated_photo_leaves_undated():
    return moves_that_are_interrupted(UNDATED, DATED, Drive.ask_dated)


def files_that_change_before_they_move():
    """The listing knows nothing of it, so only reading the file can tell."""
    for path in ("Old/P.JPG", "New/P.JPG", "New/P.RAF"):
        with Drive(PAIR) as w:
            w.ask_aside()
            w.field.files[path] = b"?" * len(PAIR[path])
            changed = dict(w.field.files)
            w.run()
            need(w.field.files == changed and not w.moves(), "%s: %s" % (path, w.moves()))
            need(w.do("moves")["left"], "nobody was told")


def nothing_moves_by_itself():
    named = {"Undated/IMG_20190704_153012.jpg": b"phone"}
    with Drive(dict(PAIR, **named)) as w:
        w.mount_archive(w.field)
        w.come_to_rest()
        need(not w.moves(), w.moves())
        found = w.do("find-moves", kind="dated")
        need(found == [{"paths": list(named), "day": "2019-07-04"}], found)


def repeated_names_and_repeated_content():
    with World() as w:
        source = card([], items={
            "DCIM/100/X.RAF": CardItem(b"first", 1, DAY),
            "DCIM/101/X.RAF": CardItem(b"second", 1, DAY),
            "DCIM/101/COPY.RAF": CardItem(b"first", 1, DAY)})
        mount = w.insert(source)
        w.decide(mount, "new")
        w.run()
        need(w.field.files == {FOLDER + "X.RAF": b"first", FOLDER + "X-2.RAF": b"second"},
             w.field.files)
        s = w.batch()
        need(s["complete"] and (s["copied"], s["already_archived"]) == (2, 1), s)


def same_name_new_content_later():
    with World() as w:
        mount = w.insert(card(["A.RAF"]))
        w.decide(mount, "new")
        w.run()
        w.eject(mount)
        later = card([], items={"A.RAF": CardItem(b"a different photo", 5, DAY)})
        mount = w.insert(later)
        w.decide(mount, "new")
        w.run()
        need(w.batch()["created"] == 1 and len(w.field.files) == 2, w.field.files)


def changed_before_resume():
    with World() as w:
        source = card(NAMES)
        mount = w.insert(source)
        w.decide(mount, "new")
        w.mount_archive(None)
        w.run()
        w.eject(mount)
        changed = card(NAMES, items={"A.JPG": CardItem(b"edited elsewhere", 9000, DAY)})
        changed.items.pop("B.MOV")
        again = w.insert(changed)
        w.mount_archive(w.field)
        w.decide(again, "resume", NAMES)
        w.run()
        s = w.batch()
        need(s["attention"] == [["A.JPG", "SourceChanged"], ["B.MOV", "SourceMissing"]], s)
        need(s["verified"] == 1 and not s["complete"], s)
        need(b"edited elsewhere" not in w.field.files.values(), "imported unapproved content")


def card_changes_between_reads():
    with World() as w:
        source = card(["A.RAF"])
        mount = w.insert(source)
        w.decide(mount, "new")

        def flip(host, message):
            if message["op"] == "archive-create":
                item = source.items["A.RAF"]
                source.items["A.RAF"] = item._replace(data=b"X" * len(item.data))
                host.sources[mount] = (source, source.fingerprint())
        w.host.hooks = [flip]
        w.run()
        s = w.batch()
        need(s["attention"] == [["A.RAF", "SourceChanged"]] and s["verified"] == 0, s)
        need(w.count("verified") == 0, "claimed a file that changed while copying")


def mismatch_then_retry():
    with World() as w:
        source = card(["A.RAF"])
        mount = w.insert(source)
        w.host.corrupt_readback = True
        w.decide(mount, "new")
        w.run()
        s = w.batch()
        need(s["attention"] == [["A.RAF", "ChecksumMismatch"]] and not s["complete"], s)
        need(w.count("create-exclusive") == 1, "retried without being asked")
        w.host.corrupt_readback = False
        need(w.do("retry", mount=mount) == {"retried": 1}, "nothing to retry")
        w.decide(mount, "resume", ["A.RAF"])
        w.run()
        need(w.batch()["complete"], w.batch())
        need(sorted(w.field.files) == [FOLDER + "A-2.RAF", FOLDER + "A.RAF"], w.field.files)


def cancel_mid_copy():
    with World() as w:
        source = card(NAMES)
        mount = w.insert(source)
        w.decide(mount, "new")
        while not w.field.files:
            w.run(steps=1)
        w.run(steps=1)
        w.host.revoke(mount)
        w.do("cancel", mount=mount)
        before = len(w.host.events)
        w.do("card-mounted", mount=mount, card=source.card, label=source.label)
        w.run()
        need(len(w.host.events) == before, "worked after cancelling")
        partial = dict(w.field.files)
        w.decide(mount, "resume", NAMES)
        w.run()
        need(w.batch()["complete"], w.batch())
        need(all(w.field.files[p] == b for p, b in partial.items()), "partial changed")


def picker():
    with World() as w:
        source = card(NAMES + ["C.RAF"])
        mount = w.insert(source)
        w.host.open_picker(mount)
        need(w.do("pick", mount=mount) == {"items": NAMES + ["C.RAF"]}, "picker listing")
        need(w.do("look", mount=mount, item="A.RAF") == {"captured": None}, "looking into a file")
        need([e["request"]["op"] for e in w.host.log if "peek" in e["request"]["op"]]
             == ["source-peek"], "looking did not ask for exactly that")
        w.do("pick-cancel", mount=mount)
        need("Gone" in w.refuses("look", mount=mount, item="A.RAF"), "looked after closing")
        w.host.close_picker(mount)
        w.run()
        need(w.batch() is None and not w.host.events, "a cancelled picker left something behind")
        w.host.open_picker(mount)
        w.do("pick", mount=mount)
        w.do("look", mount=mount, item="C.RAF")
        w.decide(mount, "selected", ["A.RAF", "A.JPG"])
        w.host.close_picker(mount)
        need("Gone" in w.refuses("look", mount=mount, item="C.RAF"), "looked beyond the choice")
        w.run()
        s = w.batch()
        need(s["files"] == 2 and s["complete"], s)
        need(sorted(w.field.files) == [FOLDER + "A.JPG", FOLDER + "A.RAF"], w.field.files)


def repeated_clicks_and_two_cards():
    with World() as w:
        a, b = card(["A.RAF"]), card(["B.RAF"], "card-b")
        one, two = w.insert(a), w.insert(b)
        w.decide(one, "new")
        w.decide(one, "new")
        need("in progress" in w.refuses("decide", mount=one, decision="selected",
                                        items=["A.RAF"]), "two approvals at once")
        w.run()
        need(list(w.field.files) == [FOLDER + "A.RAF"], "the second card was not approved")
        need(w.refuses("decide", mount=two, decision="resume"), "resumed nothing")
        w.decide(two, "new")
        w.run()
        need(len(w.field.files) == 2 and w.count("create-exclusive") == 2, w.field.files)


def card_swapped_without_notice():
    with World() as w:
        first, second = card(["A.RAF"]), card(["A.RAF"], "card-b", items={
            "A.RAF": CardItem(b"another shoot", 7, DAY)})
        mount = w.insert(first)
        w.decide(mount, "new")
        while not w.field.files:
            w.run(steps=1)
        w.host.revoke(mount)
        w.host.insert(mount, second)
        w.do("card-mounted", mount=mount, card=second.card, label=second.label)
        before = len(w.host.events)
        w.run()
        need(len(w.host.events) == before, "kept reading after the card was swapped")
        need(w.do("summary")["prompts"][0]["standing"] == "asking", "did not ask about the new card")


def the_same_photo_on_two_cards():
    with World() as w:
        shared = CardItem(b"one photo", 1, DAY)
        one = w.insert(card([], items={"A.RAF": shared}))
        two = w.insert(card([], "card-b", items={"B.RAF": shared}))
        w.decide(one, "new")
        w.decide(two, "new")
        w.run()
        need(list(w.field.files.values()) == [b"one photo"], w.field.files)
        need(w.batch()["already_archived"] == 1, w.batch())


def crash_before_the_inventory():
    with World() as w:
        source = card(NAMES)
        mount = w.insert(source)
        w.decide(mount, "new")
        w.crash()
        w.start()
        mount = w.insert(source)
        need("resume" in w.refuses("decide", mount=mount, decision="resume"),
             "resumed a batch with no list")
        w.decide(mount, "new")
        w.run()
        need(w.batch()["complete"], w.batch())


def unusual_files():
    with World() as w:
        source = card(["A.RAF"], items={
            "A.XMP": CardItem(b"sidecar", 1, DAY), "NODATE.JPG": CardItem(b"no date", 1, None),
            "BAD.JPG": CardItem(b"bad date", 1, "0000-00-00T00:00:00"),
            "EMPTY.JPG": CardItem(b"", 1, DAY), "INDEX.DAT": CardItem(b"camera data", 1, None)})
        mount = w.insert(source)
        w.decide(mount, "new")
        w.run()
        s = w.batch()
        need(s["complete"] and s["files"] == 5 and s["undated"] == 2, s)
        need(s["unrecognised"] == ["INDEX.DAT"], s)
        need("Undated/NODATE.JPG" in w.field.files and "Undated/BAD.JPG" in w.field.files,
             list(w.field.files))
        need(b"camera data" not in w.field.files.values(), "copied an unknown type silently")
        w.decide(mount, "selected", ["INDEX.DAT"])
        w.run()
        need(w.batch()["complete"] and b"camera data" in w.field.files.values(),
             "ignored an explicit choice")


def whole_shoot_with_a_restart():
    rules = contract.load()
    with World(chunk=1 << 20) as w:
        known = contract.archive("field", rules.KNOWN)
        w.field = w.host.volume = known
        contract.seed(w.candidate, known)
        source = contract.full_card(rules)
        mount = w.insert(source)
        w.decide(mount, "new")
        w.run(steps=300)
        w.crash()
        w.start()
        mount = w.insert(source)
        w.decide(mount, "resume", list(rules.FILES))
        w.run()
        s = w.batch()
        need((s["created"], s["already_archived"], s["verified"]) == (259, 12, 271), s)
        need((s["pairs"], s["videos"], s["complete"]) == (134, 3, True), s)
        files = dict(known.files)
        w.decide(mount, "new")
        w.run()
        s = w.batch()
        need((s["created"], s["verified"]) == (0, 271) and known.files == files, s)
    return "259 created, 12 existing, 271 verified, then 0 created on repeat"


# The longest go first, so that none of them is left over at the end.
SCENARIOS = [
    crash_everywhere, duplicates_go_aside, a_dated_photo_leaves_undated,
    swap_drive_everywhere, pull_card_everywhere, both_devices_leave,
    archive_absent_then_returns, full_drive, drive_fills_mid_copy, names_already_taken,
    repeated_names_and_repeated_content, same_name_new_content_later, changed_before_resume,
    card_changes_between_reads, mismatch_then_retry, cancel_mid_copy, picker,
    repeated_clicks_and_two_cards, card_swapped_without_notice, the_same_photo_on_two_cards,
    crash_before_the_inventory, unusual_files, whole_shoot_with_a_restart,
    copies_that_changed_while_nobody_looked, a_drive_that_was_never_scanned,
    the_drive_leaves_during_the_listing, a_folder_that_cannot_be_opened, many_copies_gone_at_once,
    files_that_change_before_they_move, nothing_moves_by_itself,
]


def judge(scenario):
    try:
        return scenario() or "", True
    except (AssertionError, CandidateFailed) as exc:
        return "%s: %s" % (type(exc).__name__, exc), False


def main():
    results, failed = {}, 0
    # Each has a host, a catalog and a process of its own, so they go side by side.
    with ThreadPoolExecutor(os.cpu_count()) as pool:
        judged = pool.map(judge, SCENARIOS)
    for scenario, (detail, ok) in zip(SCENARIOS, judged):
        name = scenario.__name__.replace("_", " ")
        failed += not ok
        results[name] = {"passed": ok, "detail": detail}
        print("  %-38s %s %s" % (name, "pass" if ok else "FAIL", detail[:600]), flush=True)
    if OPTIONS.evidence:
        with open(OPTIONS.evidence, "w") as f:
            json.dump(results, f, indent=1)
            f.write("\n")
    print("SCENARIOS: " + ("%d passed" % len(results) if not failed else "%d FAILED" % failed))
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
