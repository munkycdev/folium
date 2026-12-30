"""Shares an album from the app as it is installed, with the program of the real site on the same Mac (ADR 030).

  python3 -B tools/try_shares.py --site FOLDER   FOLDER holds what `dotnet publish web/src/Folium.Web` has made

The name of the site leads to this Mac as long as it runs, and the way to the real one is closed. So the app, its service,
its key and the connection are the real ones, and so is the site. The photos are made up. Only on a Mac of GitHub.
"""
from __future__ import annotations

import argparse
import contextlib
import glob
import hashlib
import http.server
import json
import os
import re
import secrets
import shutil
import ssl
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request

import app as builder
import bundle
import first_look
import hand
import made_up_map

HOST = "folium.munkyc.dev"
TITLE = "Evening at the harbour"


class Site:
    """The program of the site, with a folder in place of the storage in Azure. Run as the administrator because of the port."""

    def __init__(self, program, folder, store):
        self.program, self.folder, self.store, self.running = program, folder, store, None

    def start(self, key=None):
        self.stop()
        settings = {"Store__Folder": self.store, "Kestrel__Endpoints__Site__Url": "https://*:443", "ASPNETCORE_ENVIRONMENT": "Production",
                    "Kestrel__Endpoints__Site__Certificate__Path": os.path.join(self.folder, "leaf.pem"),
                    "Kestrel__Endpoints__Site__Certificate__KeyPath": os.path.join(self.folder, "leaf.key"), **({"Publisher__Keys__0__Key": key} if key else {})}
        self.running = subprocess.Popen(["sudo", "env", *("%s=%s" % each for each in settings.items()), shutil.which("dotnet"), "Folium.Web.dll"], cwd=self.program,
                                        stdin=subprocess.DEVNULL, stdout=open(os.path.join(self.folder, "site.log"), "a"), stderr=subprocess.STDOUT)
        guest = Guest(self.folder)
        for _ in range(150):
            status, why, _ = guest.asks("/health")
            if status == 200:
                return
            time.sleep(0.2)
        with open(os.path.join(self.folder, "site.log")) as f:
            sys.exit("FAILED: the site did not start. %s\n%s" % (why, f.read()[-2000:]))

    def stop(self):
        if self.running:
            # `sudo` hands the signal on to what it has started.
            made_up_map.as_administrator("kill", str(self.running.pid))
            self.running.wait(timeout=30)
            self.running = None


class Guest:
    """Somebody with a browser, who remembers the cookies of the site."""

    def __init__(self, folder):
        trust = ssl.create_default_context(cafile=os.path.join(folder, "ca.pem"))
        # The certificate of a rehearsal leaves out what only a public one needs.
        trust.verify_flags &= ~ssl.VERIFY_X509_STRICT
        self.browser = urllib.request.build_opener(urllib.request.ProxyHandler({}), urllib.request.HTTPSHandler(context=trust), urllib.request.HTTPCookieProcessor())

    def asks(self, path, **form):
        try:
            data = urllib.parse.urlencode(form).encode() if form else None
            with self.browser.open("https://%s%s" % (HOST, path), data, timeout=20) as answer:
                return answer.status, answer.read(), answer.geturl()
        except urllib.error.HTTPError as answer:
            return answer.code, answer.read(), path
        except OSError as fault:
            return 0, str(fault).encode(), path


class Listens(http.server.BaseHTTPRequestHandler):
    """Notes what it is asked and says that it has a problem."""

    def do_GET(self):
        self.rfile.read(int(self.headers.get("Content-Length") or 0))
        print(json.dumps({"asked": self.command + " " + self.path, "headers": dict(self.headers)}), flush=True)
        self.send_response(503)
        self.send_header("Content-Length", "0")
        self.end_headers()

    do_PUT = do_GET

    def log_message(self, *_):
        pass


def listen(folder):
    """Stands where the site was, until the certificate is gone or somebody ends it."""
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.load_cert_chain(os.path.join(folder, "leaf.pem"), os.path.join(folder, "leaf.key"))
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 443), Listens)
    server.socket = context.wrap_socket(server.socket, server_side=True, do_handshake_on_connect=False)
    print(json.dumps({"ready": True}), flush=True)
    server.serve_forever()


@contextlib.contextmanager
def listening(folder):
    said = os.path.join(folder, "listened")
    with open(said, "x") as f:
        listener = subprocess.Popen(["sudo", sys.executable, "-B", os.path.abspath(__file__), "--listen", folder], stdin=subprocess.DEVNULL, stdout=f)
    try:
        for _ in range(100):
            if os.path.getsize(said):
                break
            time.sleep(0.1)
        yield lambda: [json.loads(line) for line in open(said) if line.endswith("\n")][1:]
    finally:
        made_up_map.as_administrator("kill", str(listener.pid))
        listener.wait(timeout=30)


def rehearse(kind, program, keep=None):
    if not hand.is_allowed():
        sys.exit("NOT VERIFIED: nobody lets this program press keys, so it cannot answer the folder dialog.")
    failed = []

    def expect(what, is_so):
        print("  %-9s %s" % ("ok" if is_so else "FAILED", what), flush=True)
        if not is_so:
            failed.append(what)

    identifier = bundle.REHEARSAL + secrets.token_hex(4)
    with tempfile.TemporaryDirectory(prefix="folium-shares-", ignore_cleanup_errors=True) as work, made_up_map.taken_over(HOST) as folder:
        work = os.path.realpath(work)
        photos, store = os.path.join(work, "Holidays"), os.path.join(work, "store")
        os.mkdir(photos), os.mkdir(store)
        first_look.make_up(photos)
        open(os.path.join(photos, bundle.MARK), "xb").close()
        for path in glob.glob(photos + "/**", recursive=True):
            os.utime(path, (1_790_000_000, 1_790_000_000))
        before = bundle.checksums(photos)
        app, site = bundle.make(work, kind, identifier), Site(program, folder, store)
        to_shares = [["wait-for-drive"], ["wait"], ["click", "rail-shared"], ["wait"]]

        def use(what, steps, picks=False):
            """One start of the app, and what it reports."""
            reports, problems, wrong = bundle.use(app, photos, steps, picks=picks, keep=keep, with_shares=True)
            expect(what + "".join("\n            " + problem for problem in problems), not problems and bool(reports))
            expect("nobody but Folium reads the folder, and nobody changes it: %s" % wrong, wrong == [])
            return reports or [{}]

        try:
            # MARK: The site does not know this Mac
            site.start()
            seen = use("an album is approved in the installed app", [
                ["wait-for-drive"], ["wait"], ["click", "search"], ["type", "DSCF0001"], ["key", "return"], ["wait"], ["click", "cell-0"], ["wait"],
                ["click", "share"], ["wait"], ["type", TITLE], ["wait"], ["click", "dialog-done"], ["wait"], ["click", "dialog-done"], ["wait"],
                ["wait-for", "copy-key"], ["wait"], ["report"], ["picture"], ["stay", 3]], picks=True)[0]
            key, code = seen.get("key-to-copy"), seen.get("code")
            expect("the site does not know this Mac, and the page shows its key: %s" % key, bool(re.fullmatch(r"[A-Za-z0-9+/]{122}==", key or "")))
            expect("the album waits: %s" % seen.get("shared"), seen.get("shared") == [TITLE + ": On its way"])
            expect("the site has got nothing", not glob.glob(store + "/pictures/*") and not glob.glob(store + "/journal/*"))
            guest = Guest(folder)
            expect("nobody gets in with the code", bool(code) and guest.asks("/open", code=code or "-")[0] == 422)
            if not key or not code:
                return failed

            # MARK: The site knows it
            site.start(key)
            seen = use("the second start sends it by itself", [*to_shares, ["wait-for", "close-shared"], ["wait"], ["stay", 6], ["report"], ["picture"]])[0]
            expect("with the key at the site it is live: %s" % seen.get("shared"), seen.get("shared") == [TITLE + ": Live"] and seen.get("code") == code)
            status, page, address = guest.asks("/open", code=code)
            expect("the code opens the album in a browser: %s %s" % (status, address), status == 200 and TITLE in page.decode() and "/a/" in address)
            pictures = re.findall(r'"(/a/[\w-]+/[\w-]+/(?:small|large)\.jpg)"', page.decode())
            got = [guest.asks(path)[:2] for path in sorted(set(pictures))]
            files = bundle.kept(identifier)
            sent = {hashlib.sha256(data).hexdigest() for path, data in files.items() if data[:3] == b"\xff\xd8\xff"}
            expect("the guest gets the %d pictures that Folium made for guests, byte for byte" % len(got),
                   bool(got) and all(status == 200 and hashlib.sha256(data).hexdigest() in sent for status, data in got))
            expect("no picture has a place, a camera or a time in it", all(b"Exif\0" not in data and b"http://ns.adobe.com" not in data for _, data in got))
            expect("without the code nobody gets the page or a picture", Guest(folder).asks(urllib.parse.urlparse(address).path)[0] == 403
                   and all(Guest(folder).asks(path)[0] == 404 for path in pictures[:1]))
            expect("no original has reached the site", not {hashlib.sha256(data).hexdigest() for data in all_of(store)} & {each[0] for each in before.values()})
            sender = {path: data for path, data in files.items() if "/%s.send/" % identifier in path}
            expect("the service keeps its key and nothing of the album: %s" % [os.path.basename(path) for path in sender],
                   bool(sender) and not any(word in data for data in sender.values() for word in (TITLE.encode(), code.encode(), b"\xff\xd8\xff", b"journal")))

            # MARK: Taking back
            seen = use("a code is revoked", [*to_shares, ["click", "revoke-code"], ["wait"], ["click", "dialog-done"], ["wait"], ["stay", 14], ["wait"], ["report"]])[0]
            expect("the page says that nobody has a code", "Nobody has a code" in seen.get("texts", []))
            path = urllib.parse.urlparse(address).path
            expect("the one who was in is out, and the code opens nothing: %s" % [guest.asks(path)[0], guest.asks("/open", code=code)[0]],
                   guest.asks(path)[0] == 403 and guest.asks("/open", code=code)[0] == 422)
            seen = use("a new code is made", [*to_shares, ["click", "new-code"], ["wait"], ["stay", 6], ["report"]])[0]
            expect("the new code opens the album", seen.get("code") not in (None, code) and Guest(folder).asks("/open", code=seen["code"])[0] == 200)

            # MARK: The site has a problem
            site.stop()
            with listening(folder) as asked:
                seen = use("the album is closed while the site has a problem", [*to_shares, ["click", "close-shared"], ["wait"], ["click", "dialog-done"], ["wait"],
                                                                                 ["stay", 7], ["report"]])[0]
                heard = asked()
            expect("the page says that guests can still get in", any("Guests can still get in" in text for text in seen.get("texts", []))
                   and any("The site has a problem" in text for text in seen.get("texts", [])))
            told = {name.lower(): value for each in heard for name, value in each["headers"].items()}
            expect("the site was asked for its journal and nothing else: %s" % {each["asked"] for each in heard}, {each["asked"] for each in heard} == {"GET /publish/journal"})
            expect("nothing about this Mac was told but its key: %s" % sorted(told), set(told) <= {
                "host", "user-agent", "accept", "accept-language", "accept-encoding", "connection", "priority", "folium-key", "folium-time", "folium-signature"}
                and told.get("user-agent") == "Folium" and told.get("accept-language") == "en")
            site.start(key)
            seen = use("the next start closes it", [*to_shares, ["wait-for", "share-again"], ["wait"], ["report"], ["picture"]])[0]
            expect("the album is closed: %s" % seen.get("shared"), seen.get("shared") == [TITLE + ": Closed"])
            expect("and nobody gets in", Guest(folder).asks("/open", code=seen.get("code") or "-")[0] == 422)
        finally:
            site.stop()
        expect("the folder is the same, byte for byte, with its dates", bundle.checksums(photos) == before)
    return failed


def all_of(folder):
    for path in glob.glob(folder + "/**", recursive=True):
        if os.path.isfile(path):
            with open(path, "rb") as f:
                yield f.read()


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--site", help="the folder with the program of the site")
    parser.add_argument("--release", action="store_true", help="as it is built for real photos")
    parser.add_argument("--kept-helper", action="store_true", help="take the helper that is there")
    parser.add_argument("--keep", help="put pictures of the whole screen into this folder. Only where nobody works")
    parser.add_argument("--listen", help=argparse.SUPPRESS)
    args = parser.parse_args()
    if args.listen:
        return listen(args.listen)
    if not made_up_map.is_lent():
        sys.exit("NOT VERIFIED: this changes whom a Mac trusts, so it only runs on one of GitHub's.")
    if not args.site:
        parser.error("--site")
    kind = "release" if args.release else "debug"
    builder.build(args.kept_helper, args.release)
    builder.build_window(kind)
    if args.keep:
        os.makedirs(args.keep, exist_ok=True)
    failed = rehearse(kind, os.path.abspath(args.site), args.keep)
    if failed:
        sys.exit("FAILED: %d of what is promised about shared albums" % len(failed))
    print("The installed app shared an album and took it back, with made up photos and the program of the real site.")


if __name__ == "__main__":
    main()
