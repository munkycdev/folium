"""Builds the Mac app's Swift package against the Rust engine and tests it.

  python3 -B tools/app.py            build, test, check the contract through Swift
  python3 -B tools/app.py --run      then open the app (macOS)

On Linux this covers everything except the SwiftUI views.
"""
from __future__ import annotations

import argparse
import os
import subprocess
import sys
import tempfile

TREE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PACKAGE = os.path.join(TREE, "apps", "macos")
CONTRACT = [sys.executable, "-B", os.path.join(TREE, "checks", "import_contract.py")]


def run(command, **options):
    print("== " + " ".join(command).replace(sys.executable, "python3").replace(TREE + "/", ""),
          flush=True)
    return subprocess.run(command, check=True, **options)


def main():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--run", action="store_true")
    args = parser.parse_args()
    run(["cargo", "build", "--locked", "--quiet", "-p", "folium-ffi", "-p", "folium-bindgen"],
        cwd=TREE)
    generate = [os.path.join(TREE, "target/debug/folium-bindgen"),
                os.path.join(TREE, "target/debug/libfolium_ffi.a")]
    sources = os.path.join(PACKAGE, "Sources")
    run(generate + [os.path.join(sources, "FoliumBindings/Generated"), "--swift-sources"], cwd=TREE)
    run(generate + [os.path.join(sources, "folium_ffiFFI"), "--headers"], cwd=TREE)
    with tempfile.TemporaryDirectory(prefix="folium-app-") as work:
        cases = os.path.join(work, "cases.json")
        with open(cases, "w") as f:
            run(CONTRACT + ["--cases"], stdout=f)
        tested = run(["swift", "test", "--quiet"], cwd=PACKAGE, stdout=subprocess.PIPE, text=True,
                     env=dict(os.environ, FOLIUM_CASES=cases))
        lines = tested.stdout.splitlines()
        traces = [line.split(" ", 1)[1] for line in lines if line.startswith("FOLIUM-TRACES ")]
        print("\n".join(line for line in lines if not line.startswith("FOLIUM-TRACES ")))
        run(CONTRACT + ["--check"], input="".join(traces), text=True)
    if sys.platform == "darwin":
        run(["swift", "build", "--quiet"], cwd=PACKAGE)
        if args.run:
            run(["swift", "run", "--quiet", "FoliumApp"], cwd=PACKAGE)
    else:
        print("SwiftUI views: NOT BUILT. They need macOS.")
    print("APP CHECKS PASSED")


if __name__ == "__main__":
    try:
        main()
    except subprocess.CalledProcessError as exc:
        print(exc.stdout or "")
        sys.exit("FAILED: exit %d" % exc.returncode)
