"""A made up MapTiler on a Mac that GitHub lends for one run, so that the installed app can be tried with its real
service, a real connection and no real key (ADR 028).

It sends the name of MapTiler to this Mac, closes the way to the real one, and has macOS trust a certificate that was
made a moment ago. Nobody wants that on a Mac of their own, so it only works on one of GitHub's.
"""
from __future__ import annotations

import contextlib
import functools
import http.server
import json
import math
import os
import re
import socket
import ssl
import struct
import subprocess
import sys
import tempfile
import threading
import time
import urllib.parse
import zlib

HOST, KEY = "api.maptiler.com", "made-up-key_1"
MAP = "/maps/01a2ab11-449a-746f-833a-e27dcfb4ff0a/style.json"
ASKED = re.compile(r"(/[^?]*)\?key=([\w-]+)")
# Uluru National Park, where the map of the made up photos opens, lies on top of a mountain here.
TOP, HIGH, WIDE = (-25.3457336, 131.0366669), 1800, 0.00005

HOSTS = "/etc/hosts"
# macOS reads the rules of every anchor below this name, so its own rules stay as they are.
ANCHOR = "com.apple/folium-made-up-map"

# Of its land and its water, of a line that stands for the contours, and of a name.
COLOURS = ((0x8A, 0x9A, 0x5B), (0x51, 0x74, 0x8C), (0xD0, 0x4F, 0xC8), (0x20, 0x20, 0x90))
# Of a ring around the top. The pin of the photos has to stand in its middle.
RING = (0xE0, 0x20, 0x20)


def style():
    """Like that of a real map, with the key in its addresses. Two of them lead to somebody else, whom Folium must not ask."""
    def at(path):
        return "https://%s%s?key=%s" % (HOST, path, KEY)

    def points(*places):
        return {"type": "geojson", "data": {"type": "MultiPoint", "coordinates": [[longitude, latitude] for latitude, longitude in places]}}

    # The map is wide and low. So these are to its left and right at first, and after the turn, from afar and close by.
    names = [(TOP[0] + down, TOP[1] + across) for across in (-0.12, 0.12) for down in (-0.02, 0.03)]
    names += [(TOP[0] - 0.86 * away, TOP[1] + 0.31 * away) for away in (-0.07, 0.07, -0.008, 0.008)]
    return {
        "version": 8, "name": "folium", "center": [0, 0], "zoom": 1, "pitch": 35, "bearing": 0, "projection": {"type": "globe"},
        "glyphs": at("/fonts/{fontstack}/{range}.pbf"), "sprite": [{"id": "misc", "url": "https://%s/sprites/misc/sprite" % HOST}],
        "terrain": {"source": "ground", "exaggeration": 1},
        "sources": {"water": {"type": "vector", "url": at("/tiles/v4/tiles.json")}, "contours": {"type": "vector", "url": at("/tiles/contours-v2/tiles.json")},
                    "ground": {"type": "raster-dem", "url": at("/tiles/terrain-rgb-v2/tiles.json")}, "top": points(TOP), "names": points(*names),
                    "stranger": {"type": "vector", "url": "https://example.com/tiles.json"}, "other": {"type": "geojson", "data": "https://example.com/other.json"}},
        "layers": [
            {"id": "land", "type": "background", "paint": {"background-color": "hsl(75, 26%, 48%)"}},
            {"id": "sea", "type": "fill", "source": "water", "source-layer": "water", "paint": {"fill-color": "#51748c"}},
            {"id": "hills", "type": "hillshade", "source": "ground"},
            {"id": "contour", "type": "line", "source": "contours", "source-layer": "contour", "paint": {"line-color": "#d04fc8", "line-width": 6}},
            {"id": "stranger", "type": "line", "source": "stranger", "source-layer": "x"}, {"id": "other", "type": "fill", "source": "other"},
            {"id": "ring", "type": "circle", "source": "top", "paint": {"circle-radius": 90, "circle-opacity": 0, "circle-stroke-width": 6, "circle-stroke-color": "#e02020"}},
            {"id": "name", "type": "symbol", "source": "names", "layout": {"text-field": "A", "text-font": ["Made Up"], "text-size": 60, "text-allow-overlap": True}, "paint": {"text-color": "#202090"}},
        ]}


def squares(name):
    picture = name.startswith("terrain")
    return {"tilejson": "2.0.0", "tiles": ["https://%s/tiles/%s/{z}/{x}/{y}%s?key=%s" % (HOST, name, ".png" if picture else "", KEY)], "attribution": "<a href='https://example.com'>x</a>",
            "minzoom": 0, "maxzoom": 12, **({"tileSize": 256, "encoding": "mapbox"} if picture else {})}


def is_lent():
    return sys.platform == "darwin" and os.environ.get("GITHUB_ACTIONS") == "true" and os.environ.get("RUNNER_ENVIRONMENT") == "github-hosted"


def part(number, data):
    """A field of a message. All of them here are shorter than 16,384 bytes."""
    size = [len(data)] if len(data) < 128 else [len(data) & 127 | 128, len(data) >> 7]
    return bytes([number << 3 | 2, *size]) + data


def number(field, value):
    """The same for a small number."""
    return bytes([field << 3]) + (bytes([value]) if value < 128 else bytes([value & 127 | 128, value >> 7]))


def square(layer):
    """A square of map data with water in its left half, or with a line from its left to its right, as a Mapbox Vector Tile."""
    def steps(*values):
        """Small negative numbers become small odd ones, and seven bits go into a byte."""
        for value in values:
            value = value << 1 ^ value >> 31
            yield from [value & 127 | 128, value >> 7] if value > 127 else [value]
    if layer == "water":
        # Move to the corner, three lines, and close.
        kind, shape = 3, bytes([1 << 3 | 1, *steps(0, 0), 3 << 3 | 2, *steps(2048, 0, 0, 4096, -2048, 0), 1 << 3 | 7])
    else:
        kind, shape = 2, bytes([1 << 3 | 1, *steps(0, 1024), 1 << 3 | 2, *steps(4096, 0)])
    return part(3, number(15, 2) + part(1, layer.encode()) + part(2, number(3, kind) + part(4, shape)) + number(5, 4096))


def letters():
    """One letter, an A that is a block, in the way that maps get their letters."""
    side = 24 + 2 * 3
    glyph = number(1, 65) + part(2, b"\xff" * side * side) + number(3, 24) + number(4, 24) + number(5, 0) + number(6, 0) + number(7, 26)
    return part(1, part(1, b"Made Up") + part(2, b"0-255") + part(3, glyph))


@functools.lru_cache(maxsize=None)
def ground(zoom, column, row, side=256):
    """The heights of a square as the colours of a PNG."""
    def way(value, start):
        return [math.exp(-((start + (step + 0.5) / side) / 2 ** zoom - value) ** 2 / (2 * WIDE ** 2)) for step in range(side)]
    angle = math.radians(TOP[0])
    across = way((TOP[1] + 180) / 360, column)
    down = way((1 - math.asinh(math.tan(angle)) / math.pi) / 2, row)
    rows = b""
    for high in down:
        line = bytearray(1)
        for wide in across:
            line += (round(HIGH * high * wide) * 10 + 100_000).to_bytes(3, "big")
        rows += line

    def chunk(name, data):
        return struct.pack(">I", len(data)) + name + data + struct.pack(">I", zlib.crc32(name + data))
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", side, side, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(rows, 1)) + chunk(b"IEND", b"")


def content(path):
    """What is at a path of MapTiler, or nothing."""
    path = urllib.parse.unquote(path)
    if path == MAP:
        return json.dumps(style()).encode()
    if re.fullmatch(r"/sprites/misc/sprite(@2x)?\.json", path):
        return b"{}"
    if re.fullmatch(r"/sprites/misc/sprite(@2x)?\.png", path):
        return ground(0, 0, 0, 1)
    if path == "/fonts/Made Up/0-255.pbf":
        return letters()
    found = re.fullmatch(r"/tiles/(v4|contours-v2|terrain-rgb-v2)(/tiles\.json|/(\d+)/(\d+)/(\d+)(\.png)?)", path)
    if not found:
        return None
    if found.group(2) == "/tiles.json":
        return json.dumps(squares(found.group(1))).encode()
    if found.group(1) == "terrain-rgb-v2":
        return ground(*map(int, found.group(3, 4, 5)))
    return square("water" if found.group(1) == "v4" else "contour")


class Answers(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        asked = ASKED.fullmatch(self.path)
        body = content(asked.group(1)) if asked and asked.group(2) == KEY else None
        status = 404 if not asked else 403 if asked.group(2) != KEY else 200 if body is not None else 404
        print(json.dumps({"path": self.path, "headers": dict(self.headers), "status": status}), flush=True)
        body = b"no" if body is None else body
        self.send_response(status)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *_):
        pass


class Six(http.server.ThreadingHTTPServer):
    address_family = socket.AF_INET6


def serve(folder):
    """Runs as the administrator, because of the number of the port."""
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.load_cert_chain(os.path.join(folder, "leaf.pem"), os.path.join(folder, "leaf.key"))
    for kind, address in ((http.server.ThreadingHTTPServer, "127.0.0.1"), (Six, "::1")):
        server = kind((address, 443), Answers)
        # Each connection says hello in its own thread. Otherwise one that says nothing keeps all others waiting.
        server.socket = context.wrap_socket(server.socket, server_side=True, do_handshake_on_connect=False)
        threading.Thread(target=server.serve_forever, daemon=True).start()
    print(json.dumps({"ready": True}), flush=True)
    # It ends when the one that started it has cleared up.
    while os.path.exists(os.path.join(folder, "leaf.key")):
        time.sleep(0.5)


def openssl(folder, *command):
    subprocess.run(["openssl", *command], cwd=folder, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)


def authority():
    """Whom this Mac trusts from now on. macOS takes one without asking, and at the next it waits for somebody who agrees.
    So all rehearsals of a run have the same, and it goes away with the Mac."""
    folder = os.path.join(tempfile.gettempdir(), "folium-made-up-authority")
    trusted = os.path.join(folder, "trusted")
    if not os.path.exists(trusted):
        os.makedirs(folder, exist_ok=True)
        openssl(folder, "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "2", "-keyout", "ca.key", "-out", "ca.pem", "-subj", "/CN=Folium made up authority")
        as_administrator("security", "add-trusted-cert", "-d", "-r", "trustRoot", "-k", "/Library/Keychains/System.keychain",
                         os.path.join(folder, "ca.pem"), check=True)
        open(trusted, "x").close()
    return folder


def certificate(folder, host, signer):
    with open(os.path.join(folder, "more"), "x") as f:
        f.write("subjectAltName=DNS:%s\nextendedKeyUsage=serverAuth\nbasicConstraints=CA:FALSE\n" % host)
    openssl(folder, "req", "-newkey", "rsa:2048", "-nodes", "-keyout", "leaf.key", "-out", "leaf.csr", "-subj", "/CN=" + host)
    openssl(folder, "x509", "-req", "-in", "leaf.csr", "-CA", os.path.join(signer, "ca.pem"), "-CAkey", os.path.join(signer, "ca.key"), "-CAcreateserial", "-days", "2", "-sha256", "-extfile", "more", "-out", "leaf.pem")


def as_administrator(*command, **options):
    """Ends after half a minute, because macOS may be waiting for somebody who is not there."""
    return subprocess.run(["sudo", "perl", "-e", "alarm 30; exec @ARGV", *command], **options)


def addresses(host=HOST):
    """The real ones. Asked before the name leads to this Mac."""
    return sorted({found[4][0] for found in socket.getaddrinfo(host, 443, proto=socket.IPPROTO_TCP)})


def closed_way(real):
    """Rules for the firewall of macOS. The name alone is not enough: MapTiler also tells its addresses and that it
    speaks HTTP/3 in another record, and macOS goes there although HOSTS says otherwise. HTTP/3 is all that uses UDP here.
    """
    return ("block return out quick proto udp from any to any port 443\n"
            "block return out quick proto tcp from any to { %s } port 443\n" % ", ".join(real))


@contextlib.contextmanager
def taken_over(host):
    """This name leads to this Mac as long as this lasts. Gives a folder with a certificate for it that the Mac trusts, `leaf.pem`
    with `leaf.key`."""
    if not is_lent():
        sys.exit("FAILED: this changes whom a Mac trusts, so it only runs on one of GitHub's.")
    with tempfile.TemporaryDirectory(prefix="folium-made-up-", ignore_cleanup_errors=True) as folder:
        certificate(folder, host, authority())
        with open(HOSTS) as f:
            before = f.read()
        rules = closed_way(addresses(host))
        try:
            as_administrator("pfctl", "-a", ANCHOR, "-f", "-", input=rules, text=True, check=True, capture_output=True)
            as_administrator("pfctl", "-E", check=True, capture_output=True)
            as_administrator("tee", HOSTS, input=before + "\n127.0.0.1 %s\n::1 %s\n" % (host, host), text=True, check=True, stdout=subprocess.DEVNULL)
            yield folder
        finally:
            as_administrator("tee", HOSTS, input=before, text=True, stdout=subprocess.DEVNULL)
            as_administrator("pfctl", "-a", ANCHOR, "-F", "rules", capture_output=True)


@contextlib.contextmanager
def running():
    """MapTiler is this Mac as long as this lasts. Gives a function that returns everything it was asked."""
    with taken_over(HOST) as folder:
        said = os.path.join(folder, "said")
        with open(said, "x") as f:
            subprocess.Popen(["sudo", sys.executable, "-B", os.path.abspath(__file__), folder], stdin=subprocess.DEVNULL, stdout=f)

        def asked():
            with open(said) as f:
                return [json.loads(line) for line in f if line.endswith("\n")]

        for _ in range(100):
            if asked():
                break
            time.sleep(0.1)
        else:
            sys.exit("FAILED: the made up MapTiler did not start.")
        yield lambda: asked()[1:]


if __name__ == "__main__":
    serve(sys.argv[1])
