"""One command for every local check, on macOS or Linux.

  python3 -B tools/dev.py            format, lint, test, boundaries, guard, scenarios
  python3 -B tools/dev.py --fix      format first, then run the same checks
  --evidence DIR                     keep the guard's results and traces
"""
from __future__ import annotations

import argparse
import os
import signal
import subprocess
import sys
import time

TREE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
# The slowest step takes about five minutes on GitHub's slowest Mac. A step that hangs is ended
# and named, because a job that reaches its own limit leaves no log.
LIMIT = 15 * 60


def run(command, limit=LIMIT):
    """The exit code of a command, or None if it was still running at the limit."""
    process = subprocess.Popen(command, cwd=TREE, start_new_session=True)
    try:
        return process.wait(timeout=limit)
    except subprocess.TimeoutExpired:
        listing = subprocess.run(["ps", "-axo", "pid,pgid,etime,time,state,command"],
                                 capture_output=True, text=True).stdout.splitlines()
        members = [line.split(None, 5) for line in listing[1:]]
        for pid, group, *_rest in members:
            if group != str(process.pid):
                continue
            print("   still running: " + " ".join(_rest)[:200], flush=True)
            if sys.platform == "darwin":
                subprocess.run(["sample", pid, "2"], timeout=60)
        return None
    finally:
        # Also when somebody presses Ctrl+C: the step is in a group of its own.
        try:
            os.killpg(process.pid, signal.SIGKILL)
        except (ProcessLookupError, PermissionError):
            pass
        process.wait()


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
        ("folders for a first look", python + ["tools/first_look.py", "--self-test"]),
        ("guard", verify),
        ("import scenarios", python + ["scenarios/import_scenarios.py",
                                       os.path.join(built, "folium-headless")]),
    ]
    failed = []
    for name, command in steps:
        print("== %s: %s" % (name, " ".join(command).replace(sys.executable, "python3")), flush=True)
        started = time.time()
        code = run(command)
        said = {0: "ok", None: "FAILED (still running, ended)"}.get(code, "FAILED (exit %s)" % code)
        print("   %s in %.1fs" % (said, time.time() - started), flush=True)
        if code != 0:
            failed.append(name)
    print("ALL CHECKS PASSED" if not failed else "FAILED: " + ", ".join(failed))
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
