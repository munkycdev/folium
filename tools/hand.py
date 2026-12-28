"""The hand on the pointer of a test runner. Folium says on its output where it wants the pointer,
and this moves and presses the real one, so that a drag holds a real button. Only tools/look.py on a
runner uses it. It never touches the pointer of a Mac that somebody works at."""
from __future__ import annotations

import ctypes
import ctypes.util
import os
import subprocess
import time

ASKED = "FOLIUM-HAND "
RIGHT = {3, 4}
CLICK_COUNT = 1  # kCGMouseEventClickState


class Point(ctypes.Structure):
    _fields_ = [("x", ctypes.c_double), ("y", ctypes.c_double)]


def system():
    graphics = ctypes.CDLL(ctypes.util.find_library("ApplicationServices"))
    graphics.CGEventCreateMouseEvent.restype = ctypes.c_void_p
    graphics.CGEventCreateMouseEvent.argtypes = [ctypes.c_void_p, ctypes.c_uint32, Point, ctypes.c_uint32]
    graphics.CGEventSetIntegerValueField.argtypes = [ctypes.c_void_p, ctypes.c_uint32, ctypes.c_int64]
    graphics.CGEventPost.argtypes = [ctypes.c_uint32, ctypes.c_void_p]
    graphics.CFRelease.argtypes = [ctypes.c_void_p]
    graphics.CGPreflightPostEventAccess.restype = ctypes.c_bool
    return graphics


def is_allowed():
    return bool(system().CGPreflightPostEventAccess())


def lend(app, said, done, seconds):
    """Does what the app asks for until it ends. Each byte in the file `done` answers one request."""
    graphics, end, read, rest = system(), time.monotonic() + seconds, 0, ""
    while app.poll() is None:
        if time.monotonic() > end:
            raise subprocess.TimeoutExpired("open", seconds)
        if os.path.exists(said):
            with open(said, errors="replace") as f:
                f.seek(read)
                rest += f.read()
                read = f.tell()
            *lines, rest = rest.split("\n")
            for line in lines:
                if line.startswith(ASKED):
                    kind, x, y, count = line[len(ASKED):].split()
                    # Quartz and AppKit number these events alike.
                    event = graphics.CGEventCreateMouseEvent(None, int(kind), Point(float(x), float(y)),
                                                             int(int(kind) in RIGHT))
                    # macOS does not count the clicks of made events by itself.
                    if int(count) > 1:
                        graphics.CGEventSetIntegerValueField(event, CLICK_COUNT, int(count))
                    if kind in ("1", "2"):
                        import threading
                        def later(event=event):
                            graphics.CGEventPost(0, event); graphics.CFRelease(event)
                        threading.Timer(1.5, later).start()
                    else:
                        graphics.CGEventPost(0, event); graphics.CFRelease(event)
                    with open(done, "a") as f:
                        f.write(".")
        time.sleep(0.003)
