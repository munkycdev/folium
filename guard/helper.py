"""The sandbox of the helper that develops photos (ADR 021 and 023).

  python3 -B guard/helper.py HELPER

Starts the helper the way Folium does and has it develop a synthetic picture. Then it starts
programs of the system in the very same sandbox, which try to read, list, write, start and connect.
Each attempt has to fail, and has to work without the sandbox. The sandbox exists on a Mac only.
Elsewhere the helper is started without it, and the result says so.
"""
from __future__ import annotations

import json
import os
import socket
import struct
import subprocess
import sys
import tempfile
import zlib

TREE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PROFILE = os.path.join(TREE, "develop", "src", "helper.sb")
IS_MAC = sys.platform == "darwin"
PHOTO = b"a synthetic photo"


def inside(program, *arguments):
    program = os.path.realpath(program)
    if not IS_MAC:
        return [program, *arguments]
    return ["/usr/bin/sandbox-exec", "-D", "HELPER=" + program, "-f", PROFILE, program, *arguments]


def picture(side=40, grey=90):
    def chunk(name, data):
        return struct.pack(">I", len(data)) + name + data + struct.pack(">I", zlib.crc32(name + data))
    rows = (b"\0" + bytes([grey] * 3 * side)) * side
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", side, side, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b""))


def develops(helper):
    """Returns what went wrong when it was asked for a picture."""
    with subprocess.Popen(inside(helper), stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                          env={}, cwd="/") as process:
        def ask(number, want, body=b""):
            head = json.dumps({"number": number, "want": want}).encode()
            process.stdin.write(struct.pack("<IQ", len(head), len(body)) + head + body)
            process.stdin.flush()

        def answer():
            sizes = process.stdout.read(12)
            if len(sizes) < 12:
                return None, b""
            head, body = struct.unpack("<IQ", sizes)
            return json.loads(process.stdout.read(head)), process.stdout.read(body)

        ask(1, {"open": {"is_raw": False}}, picture())
        opened, _ = answer()
        if opened != {"number": 1, "got": "opened"}:
            return "it did not open a picture: %s" % opened
        ask(2, {"finish": {"adjustments": {"exposure": 100}, "before": None, "long_side": None}})
        got, pixels = answer()
        if not got or "picture" not in got["got"] or len(pixels) != 40 * 40 * 3 or pixels[0] <= 105:
            return "it did not develop the picture: %s" % got
        process.stdin.close()
        if process.wait(timeout=20):
            return "it did not end by itself: %d" % process.returncode
    return None


def escapes():
    """Returns what a program can do in the sandbox, and what fails even without it."""
    # What is tried, how, and the word that the system names when it refuses.
    attempts = [
        ("read the photo", ["/bin/cat", "photo.jpg"], "photo.jpg"),
        ("see that it is there", ["/usr/bin/stat", "photo.jpg"], "photo.jpg"),
        ("list its folder", ["/bin/ls", "."], "."),
        ("write beside it", ["/usr/bin/touch", "beside.jpg"], "beside.jpg"),
        ("write into it", ["/bin/bash", "-c", "echo more >> photo.jpg"], "photo.jpg"),
        ("move it", ["/bin/mv", "photo.jpg", "moved.jpg"], "photo.jpg"),
        ("start a program", ["/bin/bash", "-c", "/bin/echo started; true"], "fork"),
        ("reach the network", ["/usr/bin/nc", "-v", "-z", "-w", "2", "127.0.0.1", None], "127.0.0.1"),
    ]
    found = []
    with socket.socket() as server:
        server.bind(("127.0.0.1", 0))
        server.listen(8)
        port = str(server.getsockname()[1])
        for what, command, named in attempts:
            command = [port if word is None else word for word in command]
            for is_free in (False, True):
                with tempfile.TemporaryDirectory(prefix="folium-escape-") as folder:
                    photo = os.path.join(folder, "photo.jpg")
                    with open(photo, "wb") as f:
                        f.write(PHOTO)
                    ran = subprocess.run(command if is_free else inside(command[0], *command[1:]), cwd=folder,
                                         capture_output=True, timeout=30)
                    content = open(photo, "rb").read() if os.path.exists(photo) else None
                    said = b"photo" in ran.stdout or b"started" in ran.stdout
                    worked = said or os.listdir(folder) != ["photo.jpg"] or content != PHOTO \
                        or what == "reach the network" and ran.returncode == 0
                if is_free and not worked:
                    found.append("%s: fails without the sandbox too, so it proves nothing: %s"
                                 % (what, ran.stderr.decode(errors="replace").strip()))
                elif worked and not is_free:
                    found.append("%s: works inside the sandbox" % what)
                elif not is_free and not any(named in line and "not permitted" in line for line in
                                             ran.stderr.decode(errors="replace").splitlines()):
                    found.append("%s: fails inside, but nobody says that it was refused: %d %s"
                                 % (what, ran.returncode, ran.stderr.decode(errors="replace").strip()))
    return found


def main():
    wrong = develops(os.path.abspath(sys.argv[1]))
    found = [wrong] if wrong else []
    if IS_MAC:
        found += escapes()
    for line in found:
        print("  FAIL " + line)
    print("  helper %s" % ("fails" if found else "develops, and nothing gets out of its sandbox" if IS_MAC
                           else "develops. NOT VERIFIED: its sandbox exists on a Mac only"))
    sys.exit(1 if found else 0)


if __name__ == "__main__":
    main()
