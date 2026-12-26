"""Judges the working tree with the guard from a trusted revision.

  python3 -B guard/trusted.py REV [--product PATH] [--evidence DIR]

checks/ and guard/ are exported from REV into a temporary directory and run from
there, so edits to them in the working tree cannot influence the result. The
differences are listed. Exit 3 means the result passed but protected files
changed. guard/README.md says who checks that.
"""
from __future__ import annotations

import argparse
import io
import os
import subprocess
import sys
import tarfile
import tempfile

TREE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PROTECTED = ["checks", "guard"]


def git(*args):
    return subprocess.run(["git", "-C", TREE] + list(args), capture_output=True, check=True).stdout


def main():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("revision")
    parser.add_argument("--product")
    parser.add_argument("--evidence")
    args = parser.parse_args()
    revision = git("rev-parse", "--verify", args.revision + "^{commit}").decode().strip()
    print("Trusted revision: " + revision)
    with tempfile.TemporaryDirectory(prefix="folium-trusted-") as work:
        with tarfile.open(fileobj=io.BytesIO(git("archive", revision, *PROTECTED))) as tar:
            tar.extractall(work, **({"filter": "data"} if hasattr(tarfile, "data_filter") else {}))
        guard = os.path.join(work, "guard")
        python = [sys.executable, "-B"]
        verify = python + [os.path.join(guard, "verify.py")]
        for option in ("product", "evidence"):
            if getattr(args, option):
                verify += ["--" + option, os.path.abspath(getattr(args, option))]
        runs = [python + [os.path.join(guard, "boundaries.py"), "--tree", TREE], verify]
        codes = [subprocess.run(run).returncode for run in runs]
    # The commits are compared too. Someone who runs a trusted copy of this script
    # may have put it over the edited one, which would hide that edit.
    changed = set()
    for query in (["diff", "--name-only", revision, "HEAD"], ["diff", "--name-only", revision],
                  ["ls-files", "--others", "--exclude-standard"]):
        changed.update(git(*query, "--", *PROTECTED).decode().splitlines())
    for path in sorted(changed):
        print("Protected file differs from the trusted revision: " + path)
    if any(codes):
        sys.exit(1)
    sys.exit(3 if changed else 0)


if __name__ == "__main__":
    main()
