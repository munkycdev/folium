"""Says which window checks a change needs before it is merged (ADR 011, *Which window checks run*).

  python3 -B tools/reach.py --since REV   what differs from REV, as options for tools/look.py
  python3 -B tools/reach.py --self-test   whether the table below still fits the source

A file in the table draws one screen or dialog. All checks of that screen run, and so do those of others
that use a part of the file. The areas say the same for the engine and the models, by the names of their
files. Every other screen is opened once and compared with the mockup, whatever has changed. All checks
run each night on `main`, and by hand when a set of features is complete (Dave, 28 December 2026).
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

# Each file with its screens, every other file that uses it, and the scenes and buttons that lead to it.
# A new user can carry a fault to another screen, so the self-test fails until somebody has looked.
TABLE = {
    APP + "EditScreen.swift": ("edit crop color masks presets away", "EditColour EditMasking Inspector MainWindow", "edit edit-raw rail-edit"),
    APP + "EditColour.swift": ("color away", "EditScreen", ""),
    APP + "EditMasking.swift": ("masks", "EditColour EditScreen", ""),
    APP + "ExploreScreen.swift": ("explore people", "MainWindow PeoplePage", "explore gear rail-explore"),
    APP + "PlacesScreen.swift": ("places", "ExploreScreen Inspector", "places explore-places"),
    APP + "ExportDialog.swift": ("export", "Acceptance Dialogs FoliumApp", "edit-export"),
    KIT + "Anniversary.swift": ("explore", "ExploreScreen", ""),
    APP + "Albums.swift": ("albums", "Inspector", "smart-album"),
    APP + "RuleEditor.swift": ("rules", "Dialogs", "rule-editor edit-rule"),
    APP + "Playing.swift": ("movies", "FoliumApp MainWindow Overlays", "moving"),
    APP + "MonthPicker.swift": ("catalog", "Dialogs", ""),
    APP + "BesideView.swift": ("beside", "Inspector Overlays", "raw-pair beside"),
    APP + "SharedScreen.swift": ("shared", "Acceptance Dialogs GuestView MainWindow ShareDialogs Sidebar", "shared sharing rail-shared"),
    APP + "ShareDialogs.swift": ("shared", "Dialogs", "share"),
    APP + "GuestView.swift": ("shared", "MainWindow ShareDialogs SharedScreen", "guest-preview"),
    APP + "FolderPages.swift": ("own own-start", "Dialogs FoliumApp Sidebar", "own own-start folder-card"),
    APP + "PeoplePage.swift": ("people", "Dialogs ExploreScreen FoliumApp", "explore-people"),
    APP + "PeopleHere.swift": ("people", "CatalogScreen Inspector", ""),
    APP + "SuggestedTags.swift": ("tags", "Acceptance Dialogs Inspector MainWindow", ""),
}
# What a part of the engine or a model is about, and the screens that show it. A path can be in several.
AREAS = [
    (r"[Ii]mport|consent|[Pp]icker|card|Hand\.swift|(engine|ffi|catalog)/src/lib\.rs|ports\.rs|path\.rs", "import importing choosing trip"),
    (r"[Aa]rchive|transfer|inventory|recovery|scans|(engine|ffi|catalog)/src/lib\.rs|content\.rs|ports\.rs|/drive\.rs|path\.rs", "archive import"),
    (r"[Mm]oves|LastChange|/drive\.rs", "moves"),
    (r"departed|feeds|[Ss]ources", "departed archive"),
    (r"^develop/|/edit|Edit[A-Z]|Darkroom|renditions|unsaved|strokes|presets|[Ss]mall_?[Oo]riginal", "edit crop color masks presets away"),
    (r"Crop", "crop"),
    (r"FilesBeside", "beside"),
    (r"Sharpening|Overlays|previews", "soft"),
    (r"[Ee]xport|orders|SaveLink|SaveService|PretendSaver|FoliumSave", "export own"),
    (r"atlas|[Pp]laces|located|position|/Map|OnlineMap|facts\.rs", "places"),
    (r"rules|Rule[A-Z]|collections|Albums", "rules albums"),
    (r"library|Library|browse|marks|pairing|previews|thumbnails|Catalog|Inspector|Overlays|Timeline|Navigator|Sidebar|"
     r"Comparison|Zoom|Arrangement|PhotoDrag|Poster|Videos|(catalog|ffi)/src/lib\.rs|media\.rs|text\.rs|words\.rs|/Wording|Notice|Toast|MainWindow|Dialogs\.swift|Folders|/[Ss]eries", "catalog"),
    (r"Poster|Overlays|previews|card_pictures|ffi/src/library\.rs", "movies"),
    (r"Shares|src/shared|guest_picture|domain/src/(entry|invite)|SiteLink|FoliumSite|FoliumSend", "shared"),
    (r"[Pp]eople|[Ff]aces?[^t]|FaceFinder|PretendFinder|FoliumFaces|Person[A-Z.]|Patience|/turns", "people"),
    (r"[Tt]agging|Tagger|Patience|/turns|/tags\.rs|Suggesting|Plug\.swift|NearWords|Meanings|/sought", "tags"),
    (r"Explore|Facet|/trips|[Cc]olours(_tests)?\.|/colour\.", "explore"),
    (r"first_look|FirstLook|folium-reader|/drive\.rs", "first-look"),
    (r"/own\.rs|catalog/src/folder\.rs|[Oo]wnFolder|OwnShowcase|FolderAccess|PretendFolders|folium-reader/src/folder|/Home\.swift|FoliumApp\.swift", "own own-start"),
    # The services only run in the installed app, which `tools/bundle.py` tries.
    (r"MapSettings|MapLink|FoliumMap|Relief|MapRelay", "places own"),
    (r"Worker|FoliumLink|FoliumDevelop", "edit"),
]
# What belongs to no screen more than to another: opening each of them once shows it.
EVERYWHERE = """Acceptance.swift FoliumApp.swift Icons.swift Look.swift PanelEdge.swift Glyph.swift
    folium-domain/src/lib.rs folium-catalog/src/synthetic.rs""".split()
# On GitHub so many Macs share the checks. Its limit is five at once, and two do something else, of which one is soon done.
# With three, a full run on slow Macs took longer than a job may (2 January 2027).
MOST, EACH = 4, 60


def reached(paths, found):
    """The names of the checks a change reaches, besides opening each screen once. False if no app has to run."""
    paths = [path for path in paths if not is_apart(path)]
    if not paths:
        return False
    names = set()
    for path in paths:
        name, kind = os.path.splitext(os.path.basename(path))
        if path in TABLE and os.path.exists(os.path.join(TREE, path)):
            screens, _, ways = TABLE[path]
            names |= {id_of(unit) for unit in units(found) if unit[1] and unit[0] in screens.split()}
            names |= uses(found, path, ways.split())
        elif os.path.dirname(path) == SPECS and kind == ".json" and name in found:
            names |= {id_of(unit) for unit in units(found) if unit[1] and unit[0] == name}
        elif path.startswith(("crates/", SOURCES, "develop/")) and not re.search(r"tests(\.rs$|/)", path):
            # The names of the crates would say *catalog* for everything in it.
            screens = {screen for pattern, those in AREAS if re.search(pattern, path.replace("folium-catalog", "catalog").replace(SOURCES, "")) for screen in those.split()}
            names |= {id_of(unit) for unit in units(found) if unit[1] and unit[0] in screens}
    return names


def uses(found, path, ways):
    """The checks that use a part which this file draws, or one of the ways to it."""
    with open(os.path.join(TREE, path)) as f:
        source = f.read()
    whole, begun = set(ways), set()
    for word, more in re.findall(r'"([a-z][a-z0-9]*(?:-[a-z0-9]+)*-?)("|\\\()', source):
        (whole if more == '"' else begun).add(word)
    # A name that is handed on gets longer: `rule` becomes `rule-name`.
    begun |= {word + "-" for word in re.findall(r'\bpart: "([a-z-]+)"', source)}
    begun = tuple(word for word in begun if word.endswith("-"))
    return {id_of((name, check)) for name, check in units(found) if check
            for said in strings(check) if said in whole or begun and said.startswith(begun)}


def strings(value):
    """Every word of a check except what it is called and what it says to people."""
    if isinstance(value, str):
        yield value.partition(":")[2] or value
    elif isinstance(value, dict):
        for key, inner in value.items():
            if key not in ("id", "says"):
                yield from strings(key)
                yield from strings(inner)
    elif isinstance(value, list):
        for inner in value:
            yield from strings(inner)


def reaches_helper(paths):
    """Whether the program that develops photos, or its checks, can be another. It is built from its own
    folder alone, and the engine's code is not part of it."""
    return any(path.startswith("develop/") or path in
               ("rust-toolchain.toml", "tools/develop.py", "guard/helper.py") for path in paths if not is_apart(path))


def is_apart(path):
    """What cannot change the app: words, and the site, which Buildkite checks."""
    return path.startswith("web/") or path == ".github/workflows/web.yml" or path.endswith(".md") and (path.startswith("docs/") or "/" not in path)


def reaches_installed(paths):
    """Whether the app as it is installed has to be tried. Words, the scripts that set up the site, the copy to Entire and
    what runs on Buildkite can't change it (Dave, 1 January 2027). The site's own code can: that trial shares an album with it."""
    return any(not (path.startswith(("web/infra/", ".buildkite/")) or path in ("tools/copy_out.py", ".github/workflows/entire.yml")
                    or path.endswith(".md") and is_apart(path)) for path in paths)


def specs():
    found = {}
    for path in sorted(glob.glob(os.path.join(TREE, SPECS, "*.json"))):
        with open(path) as f:
            found[os.path.splitext(os.path.basename(path))[0]] = json.load(f)
    return found


def units(found, only=None):
    """What there is to do: each screen opened once and compared, and its checks, or those named only."""
    every = [(name, check) for name, spec in found.items() for check in [None] + spec["checks"]]
    return [unit for unit in every if only is None or unit[1] is None or id_of(unit) in only]


def id_of(unit):
    name, check = unit
    return name + "/" + (check["id"] if check else "")


def share(all_units, part):
    """Part "2/3" gets every third unit, so that the slow ones are spread."""
    number, count = map(int, part.split("/"))
    if not 1 <= number <= count:
        raise ValueError("there is no part " + part)
    return all_units[number - 1::count]


def plan(names, found):
    """The parts, and the options for tools/look.py that go with each."""
    if names is False:
        return [], ""
    count = min(MOST, math.ceil(len(units(found, names)) / EACH))
    return (["%d/%d" % (number, count) for number in range(1, count + 1)],
            "" if names is None else " ".join(["--reached"] + sorted(names)))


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
        for path in glob.glob(os.path.join(TREE, folder, "**", "*.swift"), recursive=True):
            with open(path) as f:
                sources[os.path.relpath(path, TREE)] = re.sub(r"//.*", "", f.read())
    wrong, found = [], specs()
    for path, (screens, known, _) in TABLE.items():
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

    explore, rules = APP + "ExploreScreen.swift", {id_of(unit) for unit in units(found) if unit[0] == "rules"}
    expect("text only", reached(["STATE.md", "docs/decisions/ADR-001.md"], found), False)
    expect("nothing", reached([], found), False)
    expect("the site", reached(["web/src/Folium.Web/Program.cs", ".github/workflows/web.yml"], found), False)
    expect("a test", reached(["apps/macos/Tests/FoliumKitTests/EditModelTests.swift"], found), set())
    expect("a screen's checks", reached([SPECS + "/rules.json"], found), rules - {"rules/"})
    few = reached([explore, "STATE.md"], found)
    for name in ("explore/feature", "albums/smart", "albums/trouble", "catalog/module"):
        expect("Explore reaches " + name, name in few, True)
    expect("Explore reaches import", any(name.startswith("import") for name in few), False)
    expect("two screens", reached([explore, SPECS + "/rules.json"], found), few | rules - {"rules/"})
    for path, screens in (("crates/folium-catalog/src/edits.rs", "edit crop color masks presets away"), (KIT + "ImportModel.swift", "import importing choosing trip"),
                          (KIT + "LibraryModel.swift", "catalog"), (KIT + "EditModel.swift", "edit crop color masks presets away"), (KIT + "Darkroom.swift", "edit crop color masks presets away"),
                          (KIT + "AlbumsModel.swift", "albums rules"), (APP + "ArchiveDialog.swift", "archive import"),
                          ("crates/folium-engine/src/transfer.rs", "archive import"), ("crates/folium-engine/src/moves.rs", "moves"),
                          ("crates/folium-reader/src/lib.rs", "first-look"), ("develop/src/helper.sb", "edit crop color masks presets away"),
                          (APP + "NobodyKnows.swift", ""), ("guard/boundaries.py", ""), ("guard/README.md", ""),
                          ("checks/import_contract.py", ""), ("tools/reach.py", ""), (".github/workflows/checks.yml", ""),
                          ("Cargo.lock", ""), (SPECS + "/gone.json", ""), ("apps/macos/Package.swift", "")):
        expect(path, {name.split("/")[0] for name in reached([path], found)}, set(screens.split()))
    # A new file has to be put somewhere, and nothing may name a page that is gone.
    engine = [os.path.relpath(path, TREE) for path in glob.glob(os.path.join(TREE, "crates", "*", "src", "**", "*.rs"), recursive=True)
              if not re.search(r"tests\.rs$|folium-(testkit|headless|control|bindgen)/", path)]
    wrong += ["%s is about no screen. Put it into AREAS or EVERYWHERE." % path for path in [*sources, *engine]
              if not reached([path], found) and not path.endswith(tuple(EVERYWHERE))]
    for pattern, screens in AREAS:
        wrong += ["%s names the unknown screen %s" % (pattern, name) for name in set(screens.split()) - set(found)]
    for path, wanted in (("develop/Cargo.lock", True), ("develop/src/helper.sb", True), ("guard/helper.py", True), ("guard/boundaries.py", False),
                         ("rust-toolchain.toml", True), ("Cargo.lock", False), (explore, False)):
        expect("the helper after " + path, reaches_helper([path]), wanted)
    for path, wanted in (("STATE.md", False), ("docs/decisions/ADR-001.md", False), ("web/infra/octopus.ps1", False), (".buildkite/site.sh", False),
                         ("tools/copy_out.py", False), (".github/workflows/entire.yml", False), ("web/src/Folium.Web/Program.cs", True),
                         (".github/workflows/checks.yml", True), (".github/workflows/web.yml", True), ("tools/bundle.py", True), ("tools/reach.py", True),
                         ("guard/README.md", True), ("crates/folium-domain/src/lib.rs", True), ("anything-new", True)):
        expect("the installed app after " + path, reaches_installed([path]), wanted)
        expect("the installed app after STATE.md and " + path, reaches_installed(["STATE.md", path]), wanted)
    for names in (None, set(), few):
        whole, (parts, _) = units(found, names), plan(names, found)
        shared = [unit for part in parts for unit in share(whole, part)]
        expect("the parts together", sorted(map(id_of, shared)), sorted(map(id_of, whole)))
        expect("each screen opened", {name for name, check in whole if check is None}, set(found))
        expect("nothing reached is lost", (names or set()) <= {id_of(unit) for unit in whole}, True)
    expect("everything", len(units(found)), sum(len(spec["checks"]) + 1 for spec in found.values()))
    if wrong:
        sys.exit("\n".join(["The choice of window checks does not fit:"] + ["  " + line for line in wrong]))
    print("The choice of window checks fits the source.")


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
    found = specs()
    paths = [] if args.all else changed(args.since)
    parts, options = plan(None if args.all else reached(paths, found), found)
    # In the form that a step on GitHub hands to the next one.
    print("parts=" + json.dumps(parts))
    print("options=" + options)
    print("helper=" + json.dumps(args.all or reaches_helper(paths)))
    print("installed=" + json.dumps(args.all or reaches_installed(paths)))


if __name__ == "__main__":
    main()
