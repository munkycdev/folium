"""One command for every local check, on macOS or Linux.

  python3 -B tools/dev.py            format, lint, test, boundaries, guard, scenarios
  python3 -B tools/dev.py --fix      format first, then run the same checks
  --evidence DIR                     keep the guard's results and traces
  --real-disk                        keep temporary files on the ordinary disk, as each night

What only runs goes side by side. Tests make thousands of catalogs that nobody keeps, and Folium has
each of them written through to the disk. So their temporary files are in memory otherwise.
"""
from __future__ import annotations

import argparse
import contextlib
import os
import plistlib
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import time

TREE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
# The slowest step takes about five minutes on GitHub's slowest Mac. A step that hangs is ended
# and named, because a job that reaches its own limit leaves no log.
LIMIT = 15 * 60
RUNNING = set()


@contextlib.contextmanager
def memory_disk():
    """A folder for temporary files in memory, or None where there can't be one."""
    if sys.platform != "darwin":
        try:
            room = os.statvfs("/dev/shm")
            if room.f_bavail * room.f_frsize > 2 * 1024 ** 3:
                with tempfile.TemporaryDirectory(prefix="folium-checks-", dir="/dev/shm") as folder:
                    yield folder
                    return
        except OSError:
            pass
        yield None
        return
    with tempfile.TemporaryDirectory(prefix="folium-checks-") as folder:
        # 3 GB at most, taken from memory only as it fills. The new disk has no name in Finder.
        made = subprocess.run(["hdiutil", "attach", "-nomount", "-plist", "ram://6291456"], capture_output=True)
        disk = plistlib.loads(made.stdout)["system-entities"][0]["dev-entry"] if made.returncode == 0 else None
        try:
            ready = disk and all(subprocess.run(command, capture_output=True).returncode == 0 for command in (
                ["newfs_hfs", "-v", "folium checks", disk], ["mount", "-t", "hfs", "-o", "nobrowse", disk, folder]))
            yield folder if ready else None
        finally:
            if disk:
                # The disk is busy as long as it is mounted, even by force.
                subprocess.run(["umount", folder], capture_output=True)
                gone = subprocess.run(["hdiutil", "detach", "-force", disk], capture_output=True, text=True)
                if gone.returncode != 0:
                    print("The disk in memory is still there. Remove it with: hdiutil detach -force %s\n   %s"
                          % (disk, gone.stderr.strip()), flush=True)


def run(command, limit=LIMIT, output=None):
    """The exit code of a command, or None if it was still running at the limit."""
    process = subprocess.Popen(command, cwd=TREE, start_new_session=True, stdout=output, stderr=output)
    RUNNING.add(process)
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
        end(process)
        process.wait()
        RUNNING.discard(process)


def end(process):
    try:
        os.killpg(process.pid, signal.SIGKILL)
    except (ProcessLookupError, PermissionError):
        pass


def main():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--fix", action="store_true")
    parser.add_argument("--evidence")
    parser.add_argument("--real-disk", action="store_true")
    args = parser.parse_args()
    python = [sys.executable, "-B"]
    built = os.path.join(TREE, "target", "debug")
    # Cargo puts its programs in place anew while it tests. What is judged must not change meanwhile.
    judged = os.path.join(TREE, "target", "judged-%d" % os.getpid())
    programs = ["folium-control", "folium-headless"]
    verify = python + ["guard/verify.py", "--controls", os.path.join(judged, "folium-control"),
                       "--product", os.path.join(judged, "folium-headless")]
    if args.evidence:
        verify += ["--evidence", os.path.abspath(args.evidence)]
    one_by_one = [
        ("format", ["cargo", "fmt", "--all"] + ([] if args.fix else ["--check"])),
        ("lint", ["cargo", "clippy", "--workspace", "--all-targets", "--locked", "--quiet",
                  "--", "-D", "warnings"]),
        ("build", ["cargo", "build", "--workspace", "--locked", "--quiet"]),
        ("build the tests", ["cargo", "test", "--workspace", "--locked", "--quiet", "--no-run"]),
    ]
    side_by_side = [
        ("test", ["cargo", "test", "--workspace", "--locked", "--quiet", "--no-fail-fast"]),
        ("contract self-test", python + ["checks/import_contract.py"]),
        ("boundaries", python + ["guard/boundaries.py", "--self-test"]),
        ("choice of window checks", python + ["tools/reach.py", "--self-test"]),
        ("copying the code out", python + ["tools/copy_out.py", "--self-test"]),
        ("folders for a first look", python + ["tools/first_look.py", "--self-test"]),
        ("guard", verify),
        ("import scenarios", python + ["scenarios/import_scenarios.py",
                                       os.path.join(judged, "folium-headless")]),
    ]
    # A step has failed until it says otherwise, also one that dies.
    failed, speaking = [name for name, _command in one_by_one + side_by_side], threading.Lock()

    def step(name, command, output=None):
        """Runs one step. One that shares the time with others speaks when it has ended."""
        title = "== %s: %s" % (name, " ".join(command).replace(sys.executable, "python3"))
        if output is None:
            print(title, flush=True)
        started = time.time()
        code = run(command, output=output)
        said = {0: "ok", None: "FAILED (still running, ended)"}.get(code, "FAILED (exit %s)" % code)
        with speaking:
            if output is not None:
                output.seek(0)
                print(title + "\n" + output.read().decode("ascii", "backslashreplace"), end="")
            print("   %s in %.1fs" % (said, time.time() - started), flush=True)
            if code == 0:
                failed.remove(name)

    for name, command in one_by_one:
        step(name, command)
    # What was not built can't be judged, and an older build must not be judged in its place.
    if not any(name.startswith("build") for name in failed):
        with contextlib.nullcontext() if args.real_disk else memory_disk() as folder:
            print("Temporary files are %s." % ("in memory" if folder else "on the disk"), flush=True)
            if folder:
                os.environ["TMPDIR"] = folder
            os.mkdir(judged)
            with contextlib.ExitStack() as kept:
                kept.callback(shutil.rmtree, judged)
                for program in programs:
                    shutil.copy2(os.path.join(built, program), judged)
                threads = [threading.Thread(target=step, args=(name, command, kept.enter_context(tempfile.TemporaryFile())))
                           for name, command in side_by_side]
                try:
                    for thread in threads:
                        thread.start()
                    for thread in threads:
                        thread.join()
                finally:
                    # After Ctrl+C they still use the folder, which must outlive them.
                    for process in list(RUNNING):
                        end(process)
                    for thread in threads:
                        if thread.ident:
                            thread.join()
    print("ALL CHECKS PASSED" if not failed else "FAILED: " + ", ".join(failed))
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
