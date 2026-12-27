"""One command for every local check, on macOS or Linux.

  python3 -B tools/dev.py            format, lint, test, boundaries, guard, scenarios
  python3 -B tools/dev.py --fix      format first, then run the same checks
  --evidence DIR                     keep the guard's results and traces
"""
from __future__ import annotations

import argparse
import os
import subprocess
import sys
import time

TREE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def main():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--fix", action="store_true")
    parser.add_argument("--evidence")
    args = parser.parse_args()
    python = [sys.executable, "-B"]
    built = os.path.join(TREE, "target", "debug")
    verify = python + ["guard/verify.py", "--controls", os.path.join(built, "folium-control"),
                       "--product", os.path.join(built, "folium-headless")]
    if args.evidence:
        verify += ["--evidence", os.path.abspath(args.evidence)]
    steps = [
        ("format", ["cargo", "fmt", "--all"] + ([] if args.fix else ["--check"])),
        ("lint", ["cargo", "clippy", "--workspace", "--all-targets", "--locked", "--quiet",
                  "--", "-D", "warnings"]),
        ("test", ["cargo", "test", "--workspace", "--locked", "--quiet"]),
        ("build", ["cargo", "build", "--workspace", "--locked", "--quiet"]),
        ("contract self-test", python + ["checks/import_contract.py"]),
        ("boundaries", python + ["guard/boundaries.py", "--self-test"]),
        ("choice of window checks", python + ["tools/reach.py", "--self-test"]),
        ("guard", verify),
        ("import scenarios", python + ["scenarios/import_scenarios.py",
                                       os.path.join(built, "folium-headless")]),
    ]
    failed = []
    for name, command in steps:
        print("== %s: %s" % (name, " ".join(command).replace(sys.executable, "python3")), flush=True)
        started = time.time()
        code = subprocess.run(command, cwd=TREE).returncode
        print("   %s in %.1fs" % ("ok" if code == 0 else "FAILED (exit %d)" % code,
                                  time.time() - started), flush=True)
        if code:
            failed.append(name)
    print("ALL CHECKS PASSED" if not failed else "FAILED: " + ", ".join(failed))
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
