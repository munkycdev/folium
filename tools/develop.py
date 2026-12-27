"""Every check of the helper that develops photos. It is a workspace of its own (ADR 021).

  python3 -B tools/develop.py

The first build takes some minutes, because it compiles Greycard.
"""
from __future__ import annotations

import os
import subprocess
import sys

TREE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
HELPER = os.path.join(TREE, "develop")


def main():
    target = os.environ.get("CARGO_TARGET_DIR") or os.path.join(HELPER, "target")
    steps = [
        ["cargo", "fmt", "--check"],
        ["cargo", "clippy", "--all-targets", "--locked", "--quiet", "--", "-D", "warnings"],
        ["cargo", "test", "--locked", "--quiet"],
        ["cargo", "build", "--locked", "--quiet"],
        [sys.executable, "-B", os.path.join(TREE, "guard", "helper.py"),
         os.path.join(target, "debug", "folium-develop")],
    ]
    for step in steps:
        print("== " + " ".join(step).replace(sys.executable, "python3").replace(TREE + "/", ""), flush=True)
        if subprocess.run(step, cwd=HELPER).returncode:
            sys.exit("FAILED")
    print("ALL CHECKS OF THE HELPER PASSED")


if __name__ == "__main__":
    main()
