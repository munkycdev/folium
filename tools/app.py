"""Builds the Mac app's Swift package against the Rust engine and tests it.

  python3 -B tools/app.py            build, test, check the contract through Swift
  python3 -B tools/app.py --run      then open the app (macOS)
  python3 -B tools/app.py --install  build the app for your own photos and put it into ~/Applications (macOS, ADR 028)
  python3 -B tools/app.py --shots D  then draw each screen into the new folder D (macOS)
  python3 -B tools/app.py --look     then use the app and compare it with docs/acceptance (macOS)
  --release does all of that with the app built for speed, as somebody uses it. The tests stay as they are
  --part 2/3 and --reached rules/save go on to tools/look.py. Only the first part tests and draws.

On Linux this covers everything except the SwiftUI views. The first build of the helper that develops
photos takes some minutes, because it compiles Greycard.
"""
from __future__ import annotations

import argparse
import base64
import os
import shutil
import subprocess
import sys
import tempfile

TREE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PACKAGE = os.path.join(TREE, "apps", "macos")
HELPER = os.path.join(TREE, "develop", "target", "debug", "folium-develop")
CONTRACT = [sys.executable, "-B", os.path.join(TREE, "checks", "import_contract.py")]


SHOTS = ("library files list adaptive quick-look paired search gap empty sources sources-filled "
         "explore gear places edit edit-raw raw-pair soft-raw shared smart-album rule-editor asking importing picker wrong-drive "
         "needs-card resume problem finished own own-start").split()


def shoot(folder, build):
    """Draws each screen. A state that draws nothing fails the run."""
    os.makedirs(folder)
    app = os.path.join(PACKAGE, ".build", build, "FoliumApp")
    for state in SHOTS:
        shown = run([app, "-AppleShowScrollBars", "WhenScrolling", "--show", state, "--snapshot"],
                    cwd=PACKAGE, stdout=subprocess.PIPE, text=True, timeout=60).stdout.splitlines()
        images = [line.split(" ", 1)[1] for line in shown if line.startswith("FOLIUM-SNAPSHOT ")]
        if not images:
            sys.exit("FAILED: nothing was drawn for " + state)
        for number, image in enumerate(images):
            name = state + ("-%d" % number if number else "") + ".png"
            with open(os.path.join(folder, name), "xb") as f:
                f.write(base64.b64decode(image))


def run(command, **options):
    print("== " + " ".join(command).replace(sys.executable, "python3").replace(TREE + "/", ""),
          flush=True)
    return subprocess.run(command, check=True, **options)


def find_cargo():
    """Homebrew's rustup is not in the PATH of a shell unless somebody has put it there."""
    for folder in ("~/.cargo/bin", "/opt/homebrew/opt/rustup/bin", "/usr/local/opt/rustup/bin"):
        if not shutil.which("cargo") and os.path.exists(os.path.join(os.path.expanduser(folder), "cargo")):
            os.environ["PATH"] += os.pathsep + os.path.expanduser(folder)


def build(kept_helper=False, release=False):
    """The engine, the helper and the bindings. The library stays in `debug`, where the package looks for it."""
    find_cargo()
    fast = dict(os.environ, CARGO_PROFILE_DEV_OPT_LEVEL="3") if release else None
    run(["cargo", "build", "--locked", "--quiet", "-p", "folium-ffi", "-p", "folium-bindgen"], cwd=TREE, env=fast)
    if not (kept_helper and os.path.exists(HELPER)):
        run(["cargo", "build", "--locked", "--quiet"], cwd=os.path.join(TREE, "develop"), env=fast)
    generate = [os.path.join(TREE, "target/debug/folium-bindgen"),
                os.path.join(TREE, "target/debug/libfolium_ffi.a")]
    sources = os.path.join(PACKAGE, "Sources")
    run(generate + [os.path.join(sources, "FoliumBindings/Generated"), "--swift-sources"], cwd=TREE)
    run(generate + [os.path.join(sources, "folium_ffiFFI"), "--headers"], cwd=TREE)


def build_window(kind):
    run(["swift", "build", "--quiet", "-c", kind], cwd=PACKAGE)
    return os.path.join(PACKAGE, ".build", kind, "FoliumApp")


def test():
    with tempfile.TemporaryDirectory(prefix="folium-app-") as work:
        cases = os.path.join(work, "cases.json")
        with open(cases, "w") as f:
            run(CONTRACT + ["--cases"], stdout=f)
        # One after the other. They all want the main thread, so that together they end no sooner,
        # and on a slow Mac a test then waits for more than a minute in the middle of its work.
        tested = run(["swift", "test", "--quiet", "--no-parallel"], cwd=PACKAGE, stdout=subprocess.PIPE, text=True,
                     env=dict(os.environ, FOLIUM_CASES=cases, FOLIUM_HELPER=HELPER))
        lines = tested.stdout.splitlines()
        traces = [line.split(" ", 1)[1] for line in lines if line.startswith("FOLIUM-TRACES ")]
        print("\n".join(line for line in lines if not line.startswith("FOLIUM-TRACES ")))
        run(CONTRACT + ["--check"], input="".join(traces), text=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--run", action="store_true")
    parser.add_argument("--install", action="store_true")
    parser.add_argument("--shots", metavar="FOLDER")
    parser.add_argument("--look", action="store_true")
    parser.add_argument("--part", metavar="I/N", default="1/1")
    parser.add_argument("--reached", metavar="SCREEN/CHECK", nargs="*")
    parser.add_argument("--release", action="store_true")
    parser.add_argument("--kept-helper", action="store_true",
                        help="take the helper that is there, which somebody has built from the same source")
    args = parser.parse_args()
    if args.install:
        if sys.platform != "darwin":
            sys.exit("FAILED: the app needs a Mac.")
        import bundle
        build(args.kept_helper, release=True)
        build_window("release")
        return bundle.install("release")
    is_first = args.part.startswith("1/")
    kind = "release" if args.release else "debug"
    build(args.kept_helper, args.release)
    if is_first:
        test()
    if sys.platform == "darwin":
        app = build_window(kind)
        if args.shots and is_first:
            shoot(os.path.abspath(args.shots), kind)
        if args.look:
            keep = ["--keep", os.path.join(os.path.abspath(args.shots), "checks")] if args.shots else []
            reached = [] if args.reached is None else ["--reached"] + args.reached
            run([sys.executable, "-B", os.path.join(TREE, "tools", "look.py"), "--part", args.part, "--build", kind] + keep + reached)
        if args.run:
            run([app], cwd=PACKAGE)
    else:
        print("SwiftUI views: NOT BUILT. They need macOS.")
    # A window that nobody looked at must not read as a pass.
    if args.look and sys.platform == "darwin":
        print("APP CHECKS PASSED" + ("" if args.part == "1/1" else " in part " + args.part)
              + ("" if args.reached is None else ", as far as the change reaches") + ".", end=" ")
    else:
        print("BUILD PASSED. UI NOT VERIFIED: nothing looked at the running app.", end=" ")
    print("TESTS PASSED." if is_first else "TESTS NOT RUN: they belong to the first part.")


if __name__ == "__main__":
    try:
        main()
    except subprocess.CalledProcessError as exc:
        print(exc.stdout or "")
        sys.exit("FAILED: exit %d" % exc.returncode)
