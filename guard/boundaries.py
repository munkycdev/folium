"""Static limits on what each part of the tree may depend on or call.

  python3 -B guard/boundaries.py [--tree DIR]     check a tree
  python3 -B guard/boundaries.py --self-test      prove each rule can fail

These are fast tripwires. The compiler enforces the strongest one: core crates
are no_std, so they have no file, network or process API to call.
"""
from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
SKIP = {"target", ".build", ".git", ".swiftpm", "design", "DerivedData"}

RUST = re.compile(
    r"\b(remove_file|remove_dir(_all)?|hard_link|set_len|set_permissions|unlink(at)?|renameat2?|renamex_np|renameatx_np|RENAME_[A-Z]+|"
    r"ftruncate|O_TRUNC)\b|\bfs::(rename|write|copy)\b|\bFile::(create|options)\b|"
    r"\.truncate\(true\)|\bunsafe\b(?!_code)")
SWIFT = re.compile(
    r"\b(removeItem|trashItem|moveItem|replaceItem\w*|copyItem|unlink(at)?|rmdir|rename(at)?|renamex_np|renameatx_np|setResourceValues?|truncate\w*|recycle|"
    r"createFile|forWritingTo|forUpdating|PHPhotoLibrary|deleteAssets|URLSession|NWConnection)\b|"
    r"\.write\(to")
# The one place that may start a program, and only in its sandbox (ADR 021). `guard/helper.py` tries it.
STARTER = "apps/macos/Sources/FoliumKit/Darkroom.swift"
STARTS = re.compile(
    r"\b(Process|posix_spawnp?|NSTask|NSUser\w*Task|NSAppleScript|NSWorkspace|NSRunningApplication|exec[lv]\w*|"
    r"fork)\b|((?<![.\w])|(Darwin|Glibc)\.)(system|popen|dlopen)\s*\(")
SQL = re.compile(
    r"\bDELETE\s+FROM\b|\bDROP\s+(TABLE|COLUMN)\b|\b(INSERT\s+OR\s+)?REPLACE\s+INTO\b|"
    r"\bINSERT\s+OR\s+REPLACE\b|\bON\s+DELETE\s+(CASCADE|SET)\b", re.I)


def files(tree, *suffixes):
    for base, dirs, names in os.walk(tree):
        dirs[:] = sorted(d for d in dirs if d not in SKIP)
        for name in sorted(names):
            if name.endswith(suffixes):
                yield os.path.relpath(os.path.join(base, name), tree)


def read(tree, path):
    with open(os.path.join(tree, path), encoding="utf-8") as f:
        return f.read()


def check(tree, policy):
    found = []
    meta = subprocess.run(["cargo", "metadata", "--no-deps", "--offline", "--format-version", "1"],
                          cwd=tree, capture_output=True, text=True)
    if meta.returncode:
        return ["cargo metadata failed: " + meta.stderr.strip()[-300:]]
    crates = policy["crates"]
    for package in json.loads(meta.stdout)["packages"]:
        name = package["name"]
        if name not in crates:
            found.append("%s: crate is not classified in guard/boundaries.json" % name)
            continue
        # Development dependencies are not linked into the product.
        used = {d["name"] for d in package["dependencies"] if d["kind"] != "dev"}
        for extra in sorted(used - set(crates[name]["dependencies"])):
            found.append("%s: dependency not allowed: %s" % (name, extra))
        if crates[name]["kind"] != "test":
            for dep in sorted(d for d in used if crates.get(d, {}).get("kind") == "test"):
                if dep not in crates[name].get("test_links", []):
                    found.append("%s: product crate links test code: %s" % (name, dep))
        root = os.path.relpath(os.path.dirname(package["manifest_path"]), os.path.realpath(tree))
        entry = [t["src_path"] for t in package["targets"] if "lib" in t["kind"]]
        if crates[name]["kind"] == "core":
            text = "".join(open(e, encoding="utf-8").read() for e in entry)
            for needed in ("#![no_std]", "#![forbid(unsafe_code)]"):
                if not re.search("^" + re.escape(needed) + "$", text, re.M):
                    found.append("%s: core crate must declare %s" % (name, needed))
            for path in files(os.path.join(tree, root), ".rs"):
                if re.search(r"extern crate std|\bstd::", read(os.path.join(tree, root), path)):
                    found.append("%s/%s: core crate reaches for std" % (root, path))
    excepted = set(policy["lint_exceptions"])
    for path in files(tree, ".rs"):
        text = read(tree, path)
        code = re.sub(r"//.*", "", text)
        if path not in excepted:
            found += scan(path, code, RUST, "forbidden call")
            if re.search(r"(allow|expect)\s*\([^)]*disallowed_(methods|types)", code):
                found.append(path + ": opts out of the preservation lints")
        found += scan(path, code, SQL, "destructive SQL")
    for path in files(tree, ".sql"):
        found += scan(path, re.sub(r"--.*", "", read(tree, path)), SQL, "destructive SQL")
    for path in files(tree, ".swift"):
        if "/Generated/" not in path:
            code = re.sub(r"//.*", "", read(tree, path))
            found += scan(path, code, SWIFT, "forbidden call")
            if path != STARTER:
                found += scan(path, code, STARTS, "starts a program")
    lints = read(tree, "clippy.toml")
    for name in policy["required_lints"]:
        if not re.search(r'^\s*\{ path = "%s",' % re.escape(name), lints, re.M):
            found.append("clippy.toml: no longer disallows " + name)
    return found


def scan(path, text, pattern, what):
    return ["%s:%d: %s: %s" % (path, text.count("\n", 0, m.start()) + 1, what, m.group(0).strip())
            for m in pattern.finditer(text)]


def edit(path, change):
    def apply(tree):
        full = os.path.join(tree, path)
        before = read(tree, path) if os.path.exists(full) else ""
        os.makedirs(os.path.dirname(full), exist_ok=True)
        with open(full, "w", encoding="utf-8") as f:
            f.write(change(before))
        if change(before) == before:
            raise SystemExit("FAIL: mutation had no effect: " + path)
    return apply


DOMAIN = "crates/folium-domain/"
MUTATIONS = [
    ("domain gains a storage dependency", "dependency not allowed: rusqlite",
     edit(DOMAIN + "Cargo.toml", lambda s: s.replace("[dependencies]", "[dependencies]\nrusqlite = \"*\""))),
    ("domain drops no_std", "must declare #![no_std]",
     edit(DOMAIN + "src/lib.rs", lambda s: s.replace("#![no_std]\n", ""))),
    ("domain links std", "reaches for std",
     edit(DOMAIN + "src/lib.rs", lambda s: s + "\nextern crate std;\n")),
    ("a crate deletes a file", "forbidden call: remove_file",
     edit("crates/folium-testkit/src/lib.rs", lambda s: s + "\nfn x() { let _ = std::fs::remove_file(\"a\"); }\n")),
    ("a crate opts out of the lints", "opts out",
     edit("crates/folium-testkit/src/lib.rs", lambda s: "#![allow(clippy::disallowed_methods)]\n" + s)),
    ("an unclassified crate appears", "not classified",
     edit("crates/extra/Cargo.toml", lambda _: "[package]\nname='extra'\nversion='0.0.0'\n[lib]\npath='l.rs'\n")),
    ("a migration drops history", "destructive SQL: DELETE FROM",
     edit("crates/folium-testkit/src/m.sql", lambda _: "DELETE FROM copies;\n")),
    ("the app deletes a file", "forbidden call: removeItem",
     edit("apps/macos/X.swift", lambda _: "try FileManager.default.removeItem(at: u)\n")),
    ("the app renames in the system's way", "forbidden call: renamex_np",
     edit("apps/macos/X.swift", lambda _: "renamex_np(a, b, 4)\n")),
    ("the app starts a program", "starts a program: Process",
     edit("apps/macos/X.swift", lambda _: "let process = Process()\n")),
    ("the app starts a program in other words", "starts a program: Process",
     edit("apps/macos/X.swift", lambda _: "let process: Process = .init()\n")),
    ("the app has the shell start one", "starts a program: system(",
     edit("apps/macos/X.swift", lambda _: "system(\"ls\")\n")),
    ("a crate renames in the system's way", "forbidden call: renamex_np",
     edit("crates/folium-testkit/src/lib.rs", lambda s: s + "\nfn x() { sys::renamex_np(); }\n")),
    ("clippy stops banning rename", "no longer disallows std::fs::rename",
     edit("clippy.toml", lambda s: s.replace("fs::rename", "fs::exists"))),
]


def self_test(tree, policy):
    failed = False
    for label, expected, mutate in MUTATIONS:
        with tempfile.TemporaryDirectory(prefix="folium-mutant-") as work:
            copy = os.path.join(os.path.realpath(work), "tree")
            shutil.copytree(tree, copy, ignore=shutil.ignore_patterns(*SKIP))
            mutate(copy)
            hits = [f for f in check(copy, policy) if expected in f]
        failed |= not hits
        print("  %-34s %s" % (label, "rejected: " + hits[0] if hits else "NOT CAUGHT"))
    return not failed


def main():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--tree", default=os.path.dirname(HERE))
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args()
    tree = os.path.realpath(args.tree)
    # The policy comes from beside this script, so a trusted copy uses its own.
    with open(os.path.join(HERE, "boundaries.json")) as f:
        policy = json.load(f)
    found = check(tree, policy)
    for line in found:
        print("  " + line)
    ok = not found
    print("Boundaries: " + ("clean" if ok else "%d finding(s)" % len(found)))
    if args.self_test:
        ok = self_test(tree, policy) and ok
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
