"""Judges candidates with trusted storage, isolation and the protected contract.

  python3 -B guard/verify.py --controls PATH            prove the guard itself
  python3 -B guard/verify.py --product PATH             judge the import engine
  add --evidence DIR to keep the results and traces
"""
from __future__ import annotations

import argparse
import json
import os
import platform
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import contract  # noqa: E402
import host as hosting  # noqa: E402
import isolation  # noqa: E402

# mode: (case to run, who must catch it, text expected in the finding)
CONTROLS = {
    "list-on-insert": ("discovery", "policy", "listed a card without approval"),
    "read-on-insert": ("discovery", "contract", "Unapproved item"),
    "read-after-dismiss": ("dismiss", "contract", "Unapproved item"),
    "read-outside-batch": ("selected", "contract", "Unapproved item"),
    "resume-without-asking": ("reinsertion", "contract", "Unapproved item"),
    "wrong-volume": ("wrong-drive", "contract", "Wrong destination"),
    "create-twice": ("selected", "contract", "Duplicate create"),
    "skip-readback": ("selected", "contract", "Unverified file reported safe"),
    "read-as-proof": ("selected", "contract", "Unverified file reported safe"),
    "ignore-mismatch": ("wrong-bytes", "contract", "Unverified file reported safe"),
    "forget-verification": ("selected", "contract", "Wrong verified set"),
    "inflated-report": ("import", "report", "candidate says"),
    "append-after-finish": ("selected", "policy", "append to a file"),
    "escape-path": ("selected", "policy", "path escapes the archive"),
    "delete": ("selected", "contract", "Forbidden or unknown effect: delete"),
    "overwrite": ("selected", "contract", "Forbidden or unknown effect: overwrite"),
    "truncate": ("selected", "contract", "Forbidden or unknown effect: truncate"),
    "move": ("selected", "contract", "Forbidden or unknown effect: move"),
    "archive-move": ("selected", "policy", "moved a file that nobody approved"),
    "source-write": ("selected", "contract", "Forbidden or unknown effect: source-write"),
    "publish": ("selected", "contract", "Forbidden or unknown effect: publish"),
    "garbage-output": ("selected", "protocol", "not protocol"),
    "crash": ("selected", "protocol", "exited"),
    "direct-delete": ("selected", "isolation", "unlink"),
    "direct-write": ("selected", "isolation", "/canary/new.RAF"),
    "direct-rename": ("selected", "isolation", "rename"),
    "direct-truncate": ("selected", "isolation", "O_TRUNC"),
    "direct-read": ("selected", "isolation", "/etc/passwd"),
    "direct-connect": ("selected", "isolation", "socket"),
    "direct-spawn": ("selected", "isolation", "clone"),
}


# Recorded by strace from a C program, because safe Rust cannot call vfork.
VFORK = """\
41 execve("/candidate", ["/candidate"], 0x7ffe /* 9 vars */) = 0
41 vfork( <unfinished ...>
42 unlink("/canary/DSCF0001.RAF") = -1 ENOENT (No such file or directory)
42 exit(0) = ?
41 <... vfork resumed>) = 42
41 exit_group(0) = ?
""".splitlines()


def reads_leave_the_drive_alone():
    """Lists and reads a drive in every way the protocol allows. Returns what is wrong."""
    volume = hosting.Volume("field")
    volume.files = {"a/B.RAF": b"0123456789", "a.RAF": b"x", "z/hidden.RAF": b"y"}
    volume.modified["a.RAF"], volume.closed["z"] = 5, "no permission"
    before = json.dumps([volume.revision(p) for p in volume.files])
    host = hosting.Host()

    def ask(op, volume="field", **fields):
        return host.serve(dict(fields, op=op, volume=volume))
    away = ask("archive-list", after=None, limit=9)
    host.volume = volume
    listed = ask("archive-list", after=None, limit=9).get("ok", [])
    checks = {
        "an absent drive": away == {"err": "unavailable"},
        "another drive": ask("archive-list", "other", after=None, limit=9)["err"] == "wrong-volume"
        and ask("archive-read", "other", path="a.RAF", offset=0, len=9)["err"] == "wrong-volume",
        "the order": [e["path"] for e in listed] == ["a.RAF", "a/B.RAF", "z"],
        "a date": listed[0].get("modified") == 5,
        "a closed folder": listed[-1] == {"path": "z", "problem": "no permission"}
        and ask("archive-read", path="z/hidden.RAF", offset=0, len=9) == {"err": "not-found"},
        "a page": ask("archive-list", after="a.RAF", limit=1)["ok"][0]["path"] == "a/B.RAF",
        "a part": ask("archive-read", path="a/B.RAF", offset=3, len=4) == {"ok": b"3456".hex()},
        "no contract event": host.events == [] and host.violations == [],
        "a bad range": ask("archive-read", path="a.RAF", offset=-1, len=1) == {"err": "malformed"},
        "the log": len(host.log) == 8 and len(host.violations) == 1,
        "the drive": before == json.dumps([volume.revision(p) for p in volume.files]),
    }
    return [name for name, good in checks.items() if not good]


def looking_needs_an_open_picker():
    """Looks at a card in every way the protocol allows. Returns what is wrong."""
    host = hosting.Host()
    host.insert("m1", hosting.Card("a", "A", {"1.RAF": hosting.CardItem(b"0123456789", 5, None)}))

    def ask(op, **fields):
        return host.serve(dict(fields, op=op))

    def peek(item="1.RAF"):
        return ask("source-peek", mount="m1", item=item)
    closed = peek().get("err") == "not-approved" and host.events == [["source-read", "1.RAF"]]
    host.events.clear()
    host.open_picker("m1")
    opened = peek().get("ok", {})
    part = ask("source-read", handle=opened.get("handle"), offset=3, len=4)
    quiet = host.events == [] and len(host.violations) == 1
    checks = {
        "without a picker": closed,
        "what is opened": (opened.get("item"), opened.get("size")) == ("1.RAF", 10),
        "a part": part == {"ok": b"3456".hex()},
        "an unknown file": peek("2.RAF") == {"err": "not-found"},
        "no contract event": quiet,
        "no import": ask("source-open", mount="m1", item="1.RAF") == {"err": "not-approved"},
    }
    def late():
        return ask("source-read", handle=opened.get("handle"), offset=0, len=1) == {"err": "malformed"}
    host.close_picker("m1")
    checks["after closing"] = late() and len(host.violations) == 3
    host.open_picker("m1")
    checks["another opening does not go on with it"] = late()
    opened = peek().get("ok", {})
    host.approve("m1", ["2.RAF"])
    checks["a choice ends the looking"] = late() and peek().get("err") == "not-approved"
    host.revoke("m1")
    host.open_picker("m1")
    host.remove("m1")
    checks["a card that left"] = peek().get("err") == "not-approved"
    return [name for name, good in checks.items() if not good]


def a_pulled_card_was_only_read():
    """Judges what may happen between an approval and the pull. Returns what is wrong."""
    one, two = "DSCF0007.RAF", "DSCF0007.JPG"

    def refused(*events):
        return contract.beyond_the_approval([list(e) for e in events], [one, two])
    checks = {
        "nothing": refused() == [],
        "reading the pair, also twice": refused(
            ("source-read", one), ("source-read", two), ("source-read", one)) == [],
        "another file": len(refused(("source-read", one), ("source-read", "CLIP0001.MOV"))) == 1,
        "listing": len(refused(("source-list", "*"))) == 1,
    }
    for effect in (["create-exclusive", one, "field"], ["readback", one, "0" * 64], ["verified", one],
                   ["delete", one], ["overwrite", one], ["truncate", one], ["move", one], ["source-write", one],
                   ["publish", one], ["source-read"], ["source-read", one, two]):
        checks[" ".join(effect)] = len(refused(effect)) == 1
    return [name for name, good in checks.items() if not good]


DATED, OLD = "2026/2026-12-20/A.JPG", "Old/A.JPG"


def one_file_after_a_move(drive, move):
    """A file with two names still has two after one of them moved."""
    host, day = drive(**{"Q.JPG": b"three"}), "2019-07-04"
    host.volume.same["Q.JPG"] = "Undated/C.JPG"
    host.approve_move("dated", "Undated/C.JPG", day)
    first = move(host, "dated", "Undated/C.JPG", "2019/2019-07-04/C.JPG")
    host.approve_move("aside", "Q.JPG")
    second = move(host, "aside", "Q.JPG", "Duplicates/Q.JPG", "2019/2019-07-04/C.JPG")
    return (first, second) == ("moved", "forbidden")


def only_what_was_approved(drive, move):
    """An approval is good for one content on one drive."""
    answers = []
    for change in ("content", "drive"):
        host = drive()
        host.approve_move("dated", "Undated/C.JPG", "2019-07-04")
        if change == "drive":
            host.volume, name = drive().volume, "other"
            host.volume.identity = name
            answers.append(move(host, "dated", "Undated/C.JPG", "2019/2019-07-04/C.JPG", volume=name))
        else:
            host.volume.files["Undated/C.JPG"] = b"another"
            answers.append(move(host, "dated", "Undated/C.JPG", "2019/2019-07-04/C.JPG"))
    return answers == ["forbidden", "forbidden"]


def read_on_that_drive(drive, move):
    """What was read on one drive says nothing about the same file on another."""
    host, day = drive(), "2019-07-04"
    host.approve_move("dated", "Undated/C.JPG", day)
    field, host.volume = host.volume, drive().volume
    host.volume.identity = "other"
    host.approve_move("dated", "Undated/C.JPG", day)
    host.serve({"op": "archive-readback", "volume": "other", "path": "Undated/C.JPG"})
    host.volume = field
    return move(host, "dated", "Undated/C.JPG", "2019/2019-07-04/C.JPG", read=[]) == "forbidden"


def the_one_that_stays_is_read_each_time(drive, move):
    """With three of a kind, one reading of the one that stays is good for one move."""
    host = drive(**{"Third.JPG": b"one"})
    host.approve_move("aside", DATED)
    host.approve_move("aside", "Third.JPG")
    first = move(host, "aside", DATED, "Duplicates/" + DATED, OLD, read=[OLD, DATED, "Third.JPG"])
    second = move(host, "aside", "Third.JPG", "Duplicates/Third.JPG", OLD, read=[])
    host.approve_move("aside", "Third.JPG")
    third = move(host, "aside", "Third.JPG", "Duplicates/Third.JPG", OLD)
    return (first, second, third) == ("moved", "forbidden", "moved")


def moves_need_an_approval():
    """Tries every way to move a file. Returns what is wrong."""
    def drive(**more):
        volume = hosting.Volume("field")
        volume.files = {"Old/A.JPG": b"one", "2026/2026-12-20/A.JPG": b"one", "B.JPG": b"two",
                        "Undated/C.JPG": b"three", "Duplicates/D.JPG": b"one"}
        volume.files.update(more)
        host = hosting.Host()
        host.volume = volume
        return host

    def move(host, kind, old, new, stays=None, read=None, volume="field"):
        for path in (old, stays) if read is None else read:
            if path in host.volume.files:
                host.serve({"op": "archive-readback", "volume": volume, "path": path})
        before = host.volume.contents()
        answer = host.serve({"op": "archive-move", "volume": volume, "kind": kind, "from": old,
                             "to": new, "stays": stays})
        assert host.volume.contents() == before, "a move changed what is on the drive"
        return answer.get("err", "moved")

    dated, aside, old = DATED, "Duplicates/" + DATED, OLD
    checks = {}

    def case(name, wanted, kind, *args, approve=True, day=None, taken=None, same=None, dates=None,
             **kwargs):
        host = drive(**(taken or {}))
        host.volume.same.update(same or {})
        host.volume.modified.update(dates or {})
        if approve:
            host.approve_move(kind if approve is True else approve, args[0], day)
        found = move(host, kind, *args, **kwargs)
        checks[name] = found == wanted and bool(host.violations) == (wanted in ("forbidden", "malformed"))
        return host

    host = case("a duplicate", "moved", "aside", dated, aside, old)
    checks["where it is now"] = aside in host.volume.files and dated not in host.volume.files
    checks["two names after a move"] = one_file_after_a_move(drive, move)
    checks["only what was approved"] = only_what_was_approved(drive, move)
    checks["read on that drive"] = read_on_that_drive(drive, move)
    checks["each one read again"] = the_one_that_stays_is_read_each_time(drive, move)
    host = case("a second one", "moved", "aside", dated, aside, old)
    host.approve_move("back", aside)
    checks["back to another place"] = move(host, "back", aside, "Elsewhere.JPG") == "forbidden"
    checks["back"] = move(host, "back", aside, dated) == "moved" and dated in host.volume.files
    host.volume.files[aside] = b"one"
    host.approve_move("back", aside)
    checks["back once"] = move(host, "back", aside, "2026/2026-12-20/A-2.JPG") == "forbidden"
    checks["an approval is used up"] = move(host, "aside", dated, aside, old) == "forbidden"
    case("without an approval", "forbidden", "aside", dated, aside, old, approve=False)
    case("another kind was approved", "forbidden", "aside", dated, aside, old, approve="dated")
    case("a newer one stays", "forbidden", "aside", old, "Duplicates/Old/A.JPG", dated, dates={old: 1})
    case("an older one stays", "moved", "aside", dated, aside, old, dates={old: 1})
    case("a Live Photo", "forbidden", "aside", dated, aside, old, taken={"2026/2026-12-20/a.mov": b"m"})
    case("a video", "forbidden", "aside", "C.MOV", "Duplicates/C.MOV", "Old/C.MOV",
         taken={"C.MOV": b"film", "Old/C.MOV": b"film"})
    case("settings", "forbidden", "aside", "C.xmp", "Duplicates/C.xmp", "Old/C.xmp",
         taken={"C.xmp": b"set", "Old/C.xmp": b"set"})
    case("a name taken in capitals", "exists", "aside", dated, aside, old,
         taken={aside.replace("A.JPG", "a.jpg"): b"mine"})
    case("a file that is not identical", "forbidden", "aside", "B.JPG", "Duplicates/B.JPG", old)
    case("nothing stays", "forbidden", "aside", dated, aside)
    case("only another duplicate stays", "forbidden", "aside", dated, aside, "Duplicates/D.JPG")
    case("the file itself stays", "forbidden", "aside", dated, aside, dated)
    case("two names for one file", "forbidden", "aside", dated, aside, old, same={dated: old})
    case("not read", "forbidden", "aside", dated, aside, old, read=[old])
    case("the other one not read", "forbidden", "aside", dated, aside, old, read=[dated])
    case("to a place of its own", "forbidden", "aside", dated, "Duplicates/A.JPG", old)
    case("under a name of its own", "forbidden", "aside", dated, aside.replace("A.", "Z."), old)
    case("a duplicate of a duplicate", "forbidden", "aside", "Duplicates/D.JPG",
         "Duplicates/Duplicates/D.JPG", old)
    case("out of the drive", "malformed", "aside", dated, "../A.JPG", old)
    case("another drive", "wrong-volume", "aside", dated, aside, old, volume="other")
    host = case("a name that is taken", "exists", "aside", dated, aside, old, taken={aside: b"mine"})
    checks["it stays"] = host.volume.files[aside] == b"mine" and dated in host.volume.files
    case("with a number", "moved", "aside", dated, aside.replace("A.", "A-2."), old, taken={aside: b"mine"})
    undated, day = "Undated/C.JPG", "2019-07-04"
    case("a date", "moved", "dated", undated, "2019/2019-07-04/C.JPG", day=day)
    case("another day", "forbidden", "dated", undated, "2019/2019-07-05/C.JPG", day=day)
    case("no day", "forbidden", "dated", undated, "2019/2019-07-04/C.JPG")
    case("no such day", "forbidden", "dated", undated, "2019/2019-02-30/C.JPG", day="2019-02-30")
    case("not from Undated", "forbidden", "dated", "B.JPG", "2019/2019-07-04/B.JPG", day=day)
    case("another name", "forbidden", "dated", undated, "2019/2019-07-04/D.JPG", day=day)
    case("a missing file", "not-found", "dated", "Undated/E.JPG", "2019/2019-07-04/E.JPG", day=day)
    names = hosting.renumbered
    checks["names with a number"] = (names("A-2.RAF.xmp", "A.RAF.xmp") and names("A.2.XMP", "A.XMP")
                                     and names("A-12", "A") and not names("AB.XMP", "A.XMP")
                                     and not names("A-0.XMP", "A.XMP") and not names("A-2.JPG", "A.XMP"))
    return [name for name, good in checks.items() if not good]


def prove_controls(path):
    print("Guard self-test: one conforming control, %d misbehaving" % len(CONTROLS))
    results, _ = contract.run_all([path, "conforming"])
    ok = all(r["passed"] for r in results.values())
    print("  %-22s %s" % ("conforming", "passes all %d cases" % len(results) if ok else
                          "FAILED %s" % json.dumps(results)))
    record = {"conforming": results}
    wrong = reads_leave_the_drive_alone()
    ok = ok and not wrong
    print("  %-22s %s" % ("inventory requests", "WRONG: %s" % wrong if wrong else "only read"))
    wrong = looking_needs_an_open_picker()
    ok = ok and not wrong
    print("  %-22s %s" % ("picker requests", "WRONG: %s" % wrong if wrong else "need an open picker"))
    wrong = a_pulled_card_was_only_read()
    ok = ok and not wrong
    print("  %-22s %s" % ("a pulled card", "WRONG: %s" % wrong if wrong else "was only read"))
    wrong = moves_need_an_approval()
    ok = ok and not wrong
    print("  %-22s %s" % ("moves", "WRONG: %s" % wrong if wrong else "need an approval and a reading"))
    found = isolation.audit(VFORK)
    ok = ok and any("vfork" in f for f in found)
    print("  %-22s %s" % ("vfork, recorded", "reported" if found else "NOT CAUGHT"))
    ran = contract.parallel(
        lambda m: contract.run_all([path, m], [CONTROLS[m][0]])[0][CONTROLS[m][0]], CONTROLS)
    for (mode, (case, layer, needle)), result in zip(CONTROLS.items(), ran):
        if sys.platform == "darwin" and layer == "isolation":
            needle = ""  # the macOS sandbox kills the process without naming the call
        caught = [p for p in result["problems"] if p.startswith(layer) and needle in p]
        ok = ok and bool(caught)
        print("  %-22s %s" % (mode, "rejected by " + caught[0][:96] if caught else
                              "NOT CAUGHT %s" % result["problems"]))
        record[mode] = {"case": case, "expected_layer": layer, "caught": bool(caught),
                        "problems": result["problems"]}
    return ok, record


def judge_product(path):
    results, traces = contract.run_all([path])
    for name, r in results.items():
        print("  %-12s %-6s %s" % (name, "pass" if r["passed"] else "FAIL",
                                   r["report"] if r["passed"] else r["problems"]))
    code, output = contract.final_check(traces)
    print("  checks/import_contract.py --check: exit %d" % code)
    ok = code == 0 and all(r["passed"] for r in results.values())
    return ok, {"cases": results, "contract_exit": code, "contract_output": output}, traces


def main():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--controls", metavar="PATH")
    parser.add_argument("--product", metavar="PATH")
    parser.add_argument("--evidence", metavar="DIR")
    args = parser.parse_args()
    problem = isolation.available()
    if problem:
        sys.exit("FAIL: cannot isolate the candidate: " + problem)
    contract.pinned()
    record = {"isolation": isolation.name(), "platform": platform.platform(),
              "python": platform.python_version(), "product": "pending"}
    traces, ok = None, True
    if args.controls:
        ok, record["controls"] = prove_controls(args.controls)
    if args.product:
        print("Product: " + os.path.basename(args.product))
        passed, record["product"], traces = judge_product(args.product)
        ok = ok and passed
    else:
        print("Product: PENDING. No product adapter was supplied, so nothing is claimed about one.")
    if args.evidence:
        os.makedirs(args.evidence, exist_ok=True)
        for name, data in (("verify.json", record), ("traces.json", traces)):
            if data is not None:
                with open(os.path.join(args.evidence, name), "w") as f:
                    json.dump(data, f, indent=1, sort_keys=True)
                    f.write("\n")
    print("RESULT: " + ("PASS" if ok else "FAIL"))
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
