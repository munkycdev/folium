#!/usr/bin/env python3
"""Shows drawn pictures to the AI of macOS through Folium's own file, `Suggesting.swift` (ADR 034).

  python3 -B tools/tagger.py

It needs macOS 27 with Apple Intelligence, which GitHub's Macs do not have, so somebody runs it after each change of
that file. It tries the file twice: free, and in the sandbox of the installed app without a right to anything, so also
without the network. It opens no photo, and what it builds lies in a temporary folder."""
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
    with tempfile.TemporaryDirectory(prefix="folium-tagger-") as work:
        at = lambda name: os.path.join(work, name)
        with open(at("Info.plist"), "xb") as f:
            plistlib.dump({"CFBundleIdentifier": "me.folium.trial.tags", "CFBundleName": "Folium's trial of tags"}, f)
        with open(at("closed.plist"), "xb") as f:
            plistlib.dump({"com.apple.security.app-sandbox": True}, f)
        compile = ["xcrun", "swiftc", "-O", "-swift-version", "6", "-target", "arm64-apple-macos26.0"]
        # The app's file asks for the kit, and of that it needs only what a model is.
        run(*compile, "-parse-as-library", "-emit-library", "-static", "-emit-module", "-module-name", "FoliumKit",
            "-emit-module-path", at("FoliumKit.swiftmodule"), "-o", at("libFoliumKit.a"), SOURCES + "/FoliumKit/Tagger.swift")
        run(*compile, "-I", work, "-L", work, "-lFoliumKit", "-o", at("trial"), SOURCES + "/FoliumApp/Suggesting.swift",
            SOURCES + "/FoliumApp/Plug.swift", TREE + "/tools/tagger/Scenes.swift", TREE + "/tools/tagger/main.swift",
            "-Xlinker", "-sectcreate", "-Xlinker", "__TEXT", "-Xlinker", "__info_plist", "-Xlinker", at("Info.plist"))
        ends = []
        for name, signed in (("free", ()), ("closed off", ("--entitlements", at("closed.plist")))):
            run("codesign", "-f", "-s", "-", *signed, at("trial"), stderr=subprocess.DEVNULL)
            print("== " + name, flush=True)
            ends.append(subprocess.run([at("trial")], timeout=300).returncode)
    print("The AI of macOS: " + ("PASS" if not any(ends) else "NOT PASSED"))
    return 1 if any(ends) else 0


if __name__ == "__main__":
    sys.exit(main())
