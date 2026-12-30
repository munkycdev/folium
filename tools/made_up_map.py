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
import struct
import subprocess
import sys
import tempfile
import threading
import time
import zlib

HOST, KEY = "api.maptiler.com", "made-up-key_1"
TILE = re.compile(r"/maps/01a2ab11-449a-746f-833a-e27dcfb4ff0a/256/(\d+)/(\d+)/(\d+)@2x\.png\?key=([\w-]+)")
HOSTS = "/etc/hosts"
# macOS reads the rules of every anchor below this name, so its own rules stay as they are.
ANCHOR = "com.apple/folium-made-up-map"


def is_lent():
    return sys.platform == "darwin" and os.environ.get("GITHUB_ACTIONS") == "true" and os.environ.get("RUNNER_ENVIRONMENT") == "github-hosted"


def paint():
    """A PNG of 512 by 512 in one colour."""
    def part(name, data):
        return struct.pack(">I", len(data)) + name + data + struct.pack(">I", zlib.crc32(name + data))
    rows = (b"\0" + bytes((0x51, 0x74, 0x8C)) * 512) * 512
    return b"\x89PNG\r\n\x1a\n" + part(b"IHDR", struct.pack(">IIBBBBB", 512, 512, 8, 2, 0, 0, 0)) + part(b"IDAT", zlib.compress(rows)) + part(b"IEND", b"")


class Answers(http.server.BaseHTTPRequestHandler):
    picture = paint()

    def do_GET(self):
        tile = TILE.fullmatch(self.path)
        status = 404 if not tile else 200 if tile.group(4) == KEY else 403
        print(json.dumps({"path": self.path, "headers": dict(self.headers), "status": status}), flush=True)
        body = self.picture if status == 200 else b"no"
        self.send_response(status)
        self.send_header("Content-Type", "image/png" if status == 200 else "text/plain")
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


def certificate(folder):
    def openssl(*command):
        subprocess.run(["openssl", *command], cwd=folder, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
    with open(os.path.join(folder, "more"), "x") as f:
        f.write("subjectAltName=DNS:%s\nextendedKeyUsage=serverAuth\nbasicConstraints=CA:FALSE\n" % HOST)
    openssl("req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "2", "-keyout", "ca.key", "-out", "ca.pem", "-subj", "/CN=Folium made up authority")
    openssl("req", "-newkey", "rsa:2048", "-nodes", "-keyout", "leaf.key", "-out", "leaf.csr", "-subj", "/CN=" + HOST)
    openssl("x509", "-req", "-in", "leaf.csr", "-CA", "ca.pem", "-CAkey", "ca.key", "-CAcreateserial", "-days", "2", "-sha256", "-extfile", "more", "-out", "leaf.pem")


def as_administrator(*command, **options):
    """Ends after half a minute, because macOS may be waiting for somebody who is not there."""
    return subprocess.run(["sudo", "perl", "-e", "alarm 30; exec @ARGV", *command], **options)


def addresses():
    """Those of the real MapTiler. Asked before its name leads to this Mac."""
    return sorted({found[4][0] for found in socket.getaddrinfo(HOST, 443, proto=socket.IPPROTO_TCP)})


def closed_way(real):
    """Rules for the firewall of macOS. The name alone is not enough: MapTiler also tells its addresses and that it
    speaks HTTP/3 in another record, and macOS goes there although HOSTS says otherwise. HTTP/3 is all that uses UDP here.
    """
    return ("block return out quick proto udp from any to any port 443\n"
            "block return out quick proto tcp from any to { %s } port 443\n" % ", ".join(real))


@contextlib.contextmanager
def running():
    """MapTiler is this Mac as long as this lasts. Gives a function that returns everything it was asked."""
    if not is_lent():
        sys.exit("FAILED: a made up MapTiler changes whom this Mac trusts, so it only runs on one of GitHub's.")
    with tempfile.TemporaryDirectory(prefix="folium-made-up-map-") as folder:
        certificate(folder)
        root, said = os.path.join(folder, "ca.pem"), os.path.join(folder, "said")
        with open(HOSTS) as f:
            before = f.read()
        rules = closed_way(addresses())
        try:
            as_administrator("pfctl", "-a", ANCHOR, "-f", "-", input=rules, text=True, check=True, capture_output=True)
            as_administrator("pfctl", "-E", check=True, capture_output=True)
            as_administrator("security", "add-trusted-cert", "-d", "-r", "trustRoot", "-k", "/Library/Keychains/System.keychain", root, check=True)
            as_administrator("tee", HOSTS, input=before + "\n127.0.0.1 %s\n::1 %s\n" % (HOST, HOST), text=True, check=True, stdout=subprocess.DEVNULL)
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
        finally:
            as_administrator("tee", HOSTS, input=before, text=True, stdout=subprocess.DEVNULL)
            as_administrator("security", "remove-trusted-cert", "-d", root, capture_output=True)
            as_administrator("pfctl", "-a", ANCHOR, "-F", "rules", capture_output=True)


if __name__ == "__main__":
    serve(sys.argv[1])
