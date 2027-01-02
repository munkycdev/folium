"""The hand on the pointer and the keys of a test runner. Folium says on its output where it wants the pointer,
and this moves and presses the real one, so that a drag holds a real button. Only tools/look.py and
tools/bundle.py on a runner use it. It never touches the pointer of a Mac that somebody works at."""
from __future__ import annotations

import ctypes
import ctypes.util
import os
import subprocess
import time

ASKED = "FOLIUM-HAND "
RIGHT = {3, 4}
CLICK_COUNT = 1  # kCGMouseEventClickState
WHEEL, LINES = 22, 1  # kCGEventScrollWheel, kCGScrollEventUnitLine


class Point(ctypes.Structure):
    _fields_ = [("x", ctypes.c_double), ("y", ctypes.c_double)]


def system():
    graphics = ctypes.CDLL(ctypes.util.find_library("ApplicationServices"))
    graphics.CGEventCreateMouseEvent.restype = ctypes.c_void_p
    graphics.CGEventCreateMouseEvent.argtypes = [ctypes.c_void_p, ctypes.c_uint32, Point, ctypes.c_uint32]
    graphics.CGEventCreateScrollWheelEvent2.restype = ctypes.c_void_p
    graphics.CGEventCreateScrollWheelEvent2.argtypes = [ctypes.c_void_p, ctypes.c_uint32, ctypes.c_uint32, ctypes.c_int32, ctypes.c_int32, ctypes.c_int32]
    graphics.CGEventSetIntegerValueField.argtypes = [ctypes.c_void_p, ctypes.c_uint32, ctypes.c_int64]
    graphics.CGEventPost.argtypes = [ctypes.c_uint32, ctypes.c_void_p]
    graphics.CFRelease.argtypes = [ctypes.c_void_p]
    graphics.CGPreflightPostEventAccess.restype = ctypes.c_bool
    return graphics


KEYS = {"g": 5, "return": 36, "escape": 53}
SHIFT, COMMAND = 1 << 17, 1 << 20


def press(key, shift=False, command=False, text=None):
    """Presses a key of the keyboard. macOS gives it to whatever is in front, also to a dialog of its own."""
    graphics = system()
    graphics.CGEventCreateKeyboardEvent.restype = ctypes.c_void_p
    graphics.CGEventCreateKeyboardEvent.argtypes = [ctypes.c_void_p, ctypes.c_uint16, ctypes.c_bool]
    graphics.CGEventSetFlags.argtypes = [ctypes.c_void_p, ctypes.c_uint64]
    graphics.CGEventKeyboardSetUnicodeString.argtypes = [ctypes.c_void_p, ctypes.c_ulong, ctypes.c_char_p]
    for is_down in (True, False):
        event = graphics.CGEventCreateKeyboardEvent(None, KEYS.get(key, 0), is_down)
        graphics.CGEventSetFlags(event, (SHIFT if shift else 0) | (COMMAND if command else 0))
        if text:
            graphics.CGEventKeyboardSetUnicodeString(event, 1, text.encode("utf-16-le") + b"\0\0")
        graphics.CGEventPost(0, event)
        graphics.CFRelease(event)
        time.sleep(0.02)


def type_in(text):
    for letter in text:
        press(None, text=letter)


def in_front():
    """The number of the program that gets the keys now."""
    front = subprocess.run(["lsappinfo", "front"], stdout=subprocess.PIPE, text=True).stdout.strip()
    said = subprocess.run(["lsappinfo", "info", "-only", "pid", front], stdout=subprocess.PIPE, text=True).stdout
    number = said.partition("=")[2].strip()
    return int(number) if number.isdigit() else None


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
                    event = graphics.CGEventCreateScrollWheelEvent2(None, LINES, 1, int(count), 0, 0) if int(kind) == WHEEL else graphics.CGEventCreateMouseEvent(None, int(kind), Point(float(x), float(y)),
                                                             int(int(kind) in RIGHT))
                    # macOS does not count the clicks of made events by itself.
                    if int(count) > 1 and int(kind) != WHEEL:
                        graphics.CGEventSetIntegerValueField(event, CLICK_COUNT, int(count))
                    graphics.CGEventPost(0, event)
                    graphics.CFRelease(event)
                    with open(done, "a") as f:
                        f.write(".")
        time.sleep(0.003)
