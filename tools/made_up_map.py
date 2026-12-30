"""A made up MapTiler on a Mac that GitHub lends for one run, so that the installed app can be tried with its real
service, a real connection and no real key (ADR 028).

It sends the name of MapTiler to this Mac, closes the way to the real one, and has macOS trust a certificate that was
made a moment ago. Nobody wants that on a Mac of their own, so it only works on one of GitHub's.
"""
from __future__ import annotations

import contextlib
import http.server
import json
import os
import re
import socket
import ssl
import subprocess
import sys
import tempfile
import threading
import time

HOST, KEY = "api.maptiler.com", "made-up-key_1"
ASKED = re.compile(r"/(maps/01a2ab11-449a-746f-833a-e27dcfb4ff0a/style\.json|tiles/v4/\d+/\d+/\d+)\?key=([\w-]+)")
STYLE = {"version": 8, "layers": [{"id": "land", "type": "background", "paint": {"background-color": "hsl(75, 26%, 48%)"}},
                                  {"id": "sea", "type": "fill", "source-layer": "water", "paint": {"fill-color": "#51748c"}}]}
HOSTS = "/etc/hosts"
# macOS reads the rules of every anchor below this name, so its own rules stay as they are.
ANCHOR = "com.apple/folium-made-up-map"

# Of its land and its water.
COLOURS = ((0x8A, 0x9A, 0x5B), (0x51, 0x74, 0x8C))


def is_lent():
    return sys.platform == "darwin" and os.environ.get("GITHUB_ACTIONS") == "true" and os.environ.get("RUNNER_ENVIRONMENT") == "github-hosted"


def square():
    """A square of map data with water in its left half, as a Mapbox Vector Tile."""
    def part(number, data):
        return bytes([number << 3 | 2, len(data)]) + data

    def steps(*values):
        """Small negative numbers become small odd ones, and seven bits go into a byte."""
        for value in values:
            value = value << 1 ^ value >> 31
            yield from [value & 127 | 128, value >> 7] if value > 127 else [value]
    # Move to the corner, three lines, and close.
    shape = bytes([1 << 3 | 1, *steps(0, 0), 3 << 3 | 2, *steps(2048, 0, 0, 4096, -2048, 0), 1 << 3 | 7])
    area = part(2, bytes([3 << 3, 3]) + part(4, shape))
    return part(3, bytes([15 << 3, 2]) + part(1, b"water") + area + bytes([5 << 3, 0x80, 0x20]))


class Answers(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        asked = ASKED.fullmatch(self.path)
        status = 404 if not asked else 200 if asked.group(2) == KEY else 403
        print(json.dumps({"path": self.path, "headers": dict(self.headers), "status": status}), flush=True)
        body = b"no" if status != 200 else json.dumps(STYLE).encode() if asked.group(1).endswith(".json") else square()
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
