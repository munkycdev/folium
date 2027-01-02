#!/usr/bin/env python3
"""Asks macOS's list of word meanings through Folium's own file, `WordMeanings.swift` (ADR 043).

  python3 -B tools/meanings.py

The window checks use made up meanings, so somebody runs it on a Mac after each change of that file. It tries the file in
the sandbox of the installed app without a right to anything, so also without the network. It opens no photo, and what it
builds lies in a temporary folder."""
import os
import plistlib
import subprocess
import sys
import tempfile

TREE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SOURCES = os.path.join(TREE, "apps/macos/Sources")


def run(*command, **options):
    return subprocess.run(command, check=True, **options)


def main():
    with tempfile.TemporaryDirectory(prefix="folium-meanings-") as work:
        at = lambda name: os.path.join(work, name)
        with open(at("Info.plist"), "xb") as f:
            plistlib.dump({"CFBundleIdentifier": "me.folium.trial.meanings", "CFBundleName": "Folium's trial of meanings"}, f)
        with open(at("closed.plist"), "xb") as f:
            plistlib.dump({"com.apple.security.app-sandbox": True}, f)
        compile = ["xcrun", "swiftc", "-O", "-swift-version", "6", "-target", "arm64-apple-macos26.0"]
        # The app's file asks for the kit, and of that it needs only what a model is.
        run(*compile, "-parse-as-library", "-emit-library", "-static", "-emit-module", "-module-name", "FoliumKit",
            "-emit-module-path", at("FoliumKit.swiftmodule"), "-o", at("libFoliumKit.a"), SOURCES + "/FoliumKit/Meanings.swift")
        run(*compile, "-I", work, "-L", work, "-lFoliumKit", "-o", at("trial"), SOURCES + "/FoliumApp/WordMeanings.swift",
            TREE + "/tools/meanings/main.swift",
            "-Xlinker", "-sectcreate", "-Xlinker", "__TEXT", "-Xlinker", "__info_plist", "-Xlinker", at("Info.plist"))
        run("codesign", "-f", "-s", "-", "--entitlements", at("closed.plist"), at("trial"), stderr=subprocess.DEVNULL)
        end = subprocess.run([at("trial")], timeout=60).returncode
    print("The word meanings of macOS: " + ("NOT PASSED" if end else "PASS"))
    return 1 if end else 0


if __name__ == "__main__":
    sys.exit(main())
