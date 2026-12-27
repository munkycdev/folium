"""Says which window checks a change needs before it is merged (ADR 011, *Which window checks run*).

  python3 -B tools/reach.py --since REV   what differs from REV, as options for tools/look.py
  python3 -B tools/reach.py --self-test   whether the table below still fits the source

A file in the table reaches only the screens it names. All their checks run, and every other screen is
opened once. Whatever is not in the table reaches everything: the engine, stored data, import, the
archive, the guard, these tools and all code that several screens share.
"""
from __future__ import annotations

import argparse
import glob
import json
import math
import os
import re
import subprocess
import sys

TREE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SPECS = "docs/acceptance"
SOURCES = "apps/macos/Sources"
APP, KIT = SOURCES + "/FoliumApp/", SOURCES + "/FoliumKit/"

# Each file with the screens it reaches, and every other file that uses it. A new user can carry a fault
# to another screen, so the self-test fails until somebody has looked at both.
TABLE = {
    APP + "EditScreen.swift": ("edit catalog", "Inspector MainWindow"),
    KIT + "EditModel.swift": ("edit catalog", "Acceptance Dialogs EditScreen EditWording FoliumApp Inspector "
                                              "MainWindow Overlays"),
    KIT + "EditSettings.swift": ("edit catalog", "Acceptance EditModel EditScreen"),
    KIT + "Darkroom.swift": ("edit catalog", "Acceptance EditModel EditScreen EditSettings FoliumApp"),
    APP + "ExploreScreen.swift": ("explore", "MainWindow"),
    KIT + "Anniversary.swift": ("explore", "ExploreScreen"),
    APP + "Albums.swift": ("albums catalog", "Inspector"),
    KIT + "AlbumsModel.swift": ("albums catalog explore rules",
                                "Albums Anniversary Dialogs ExploreScreen Facet FoliumApp LastChange MainWindow "
                                "RuleEditor Sidebar"),
    APP + "RuleEditor.swift": ("albums rules", "Dialogs"),
    APP + "MonthPicker.swift": ("catalog", "Dialogs"),
}
# On GitHub so many Macs share the checks. Its limit is five at once, and two do something else.
MOST, EACH = 3, 60


def reached(paths):
    """The screens a change reaches: None for all of them, and False if no app has to run at all."""
    paths = [path for path in paths if not is_text(path)]
    if not paths:
        return False
    screens = set()
    for path in paths:
        name, kind = os.path.splitext(os.path.basename(path))
        if path in TABLE:
            screens |= set(TABLE[path][0].split())
        elif os.path.dirname(path) == SPECS and kind == ".json" and os.path.exists(os.path.join(TREE, path)):
            screens.add(name)
        elif not path.startswith("apps/macos/Tests/"):
            return None
    return screens


def is_text(path):
    return path.endswith(".md") and (path.startswith("docs/") or "/" not in path)


def specs():
    found = {}
    for path in sorted(glob.glob(os.path.join(TREE, SPECS, "*.json"))):
        with open(path) as f:
            found[os.path.splitext(os.path.basename(path))[0]] = json.load(f)
    return found


def units(found, screens=None):
    """What there is to do: each screen opened once and compared, and the checks of those reached."""
    return [(name, check) for name, spec in found.items()
            for check in [None] + (spec["checks"] if screens is None or name in screens else [])]


def share(all_units, part):
    """Part "2/3" gets every third unit, so that the slow ones are spread."""
    number, count = map(int, part.split("/"))
    if not 1 <= number <= count:
        raise ValueError("there is no part " + part)
    return all_units[number - 1::count]


def plan(screens):
    """The parts, and the options for tools/look.py that go with each."""
    if screens is False:
        return [], ""
    count = min(MOST, math.ceil(len(units(specs(), screens)) / EACH))
    return (["%d/%d" % (number, count) for number in range(1, count + 1)],
            "" if screens is None else " ".join(["--screens"] + sorted(screens)))


def changed(revision):
    """Every path that differs, both of a file that moved."""
    said = subprocess.run(["git", "-C", TREE, "diff", "--name-only", "--no-renames", "-z", revision, "HEAD"],
                          check=True, stdout=subprocess.PIPE, text=True).stdout
    return [path for path in said.split("\0") if path]


WORD = r"(?:struct|class|enum|actor|protocol|typealias|func|let|var|case)\s+(\w+)"
OPEN = r"(?:@\w+(?:\([^)]*\))?\s+|(?:public|final|nonisolated|indirect|mutating)\s+)*"
ANY = OPEN.replace("public|", r"public|private|fileprivate|private\(set\)|override|static|")


def users(sources, path):
    """The files that name a type or function of this one, or something that it adds to a type of another.
    Names such as `title`, which others declare too, say nothing and are left out, and so is what belongs
    to a type and not to its values, because it is used with the type's own name."""
    source = sources[path]
    wanted = {r"\b%s\b" % name for name in re.findall(r"^" + OPEN + WORD, source, re.M)}
    others = {name for other, text in sources.items() if other != path
              for name in re.findall(r"^\s*" + ANY + WORD, text, re.M)}
    for block in re.findall(r"^(?:public )?extension .*?^}", source, re.M | re.S):
        wanted |= {r"\.%s\b" % name for name in re.findall(r"^    " + OPEN + WORD, block, re.M)
                   if name not in others}
    wanted = [re.compile(name) for name in wanted]
    return {os.path.splitext(os.path.basename(other))[0] for other, text in sources.items()
            if other != path and any(name.search(text) for name in wanted)}


def self_test():
    sources = {}
    for folder in (APP, KIT):
        for path in glob.glob(os.path.join(TREE, folder, "*.swift")):
            with open(path) as f:
                sources[folder + os.path.basename(path)] = re.sub(r"//.*", "", f.read())
    wrong, found = [], specs()
    for path, (screens, known) in TABLE.items():
        if path not in sources:
            wrong.append("%s is in the table and does not exist" % path)
            continue
        now, known = users(sources, path), set(known.split())
        if now != known:
            wrong.append("%s is used by %s, and the table says %s. Which screens does it reach now?"
                         % (path, " ".join(sorted(now)), " ".join(sorted(known))))
        wrong += ["%s names the unknown screen %s" % (path, name) for name in set(screens.split()) - set(found)]

    def expect(what, value, wanted):
        if value != wanted:
            wrong.append("%s: %r, not %r" % (what, value, wanted))

    explore = APP + "ExploreScreen.swift"
    expect("text only", reached(["STATE.md", "docs/decisions/ADR-001.md"]), False)
    expect("nothing", reached([]), False)
    expect("one screen", reached([explore, "STATE.md"]), {"explore"})
    expect("a test", reached(["apps/macos/Tests/FoliumKitTests/EditModelTests.swift"]), set())
    expect("a screen's checks", reached([SPECS + "/rules.json"]), {"rules"})
    expect("two screens", reached([explore, SPECS + "/rules.json"]), {"explore", "rules"})
    for path in ("crates/folium-catalog/src/edits.rs", KIT + "ImportModel.swift", KIT + "LibraryModel.swift",
                 APP + "ArchiveDialog.swift", APP + "NobodyKnows.swift", "guard/boundaries.py", "guard/README.md",
                 "checks/import_contract.py", "tools/reach.py", ".github/workflows/checks.yml", "Cargo.lock",
                 "develop/src/helper.sb", SPECS + "/gone.json", "apps/macos/Package.swift"):
        expect(path, reached([explore, path]), None)
    for screens in (None, set(), {"explore"}, {"catalog", "edit"}):
        whole, (parts, _) = units(found, screens), plan(screens)
        shared = [unit for part in parts for unit in share(whole, part)]
        expect("the parts of %s" % screens, sorted(map(id_of, shared)), sorted(map(id_of, whole)))
        expect("each screen opened", {name for name, check in whole if check is None}, set(found))
    expect("everything", len(units(found)), sum(len(spec["checks"]) + 1 for spec in found.values()))
    if wrong:
        sys.exit("\n".join(["The choice of window checks does not fit:"] + ["  " + line for line in wrong]))
    print("The choice of window checks fits the source.")


def id_of(unit):
    name, check = unit
    return name + "/" + (check["id"] if check else "")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--since", metavar="REV")
    parser.add_argument("--all", action="store_true", help="as if everything had changed")
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args()
    if args.self_test:
        return self_test()
    if not args.since and not args.all:
        parser.error("--since, --all or --self-test")
    parts, options = plan(None if args.all else reached(changed(args.since)))
    # In the form that a step on GitHub hands to the next one.
    print("parts=" + json.dumps(parts))
    print("options=" + options)


if __name__ == "__main__":
    main()
