"""Hands a tested version of the site to Octopus Deploy, and waits until it is where Octopus puts it by itself.

  python3 -B web/infra/release.py PACKAGE TREE PLACE

PACKAGE is folium-site.VERSION.tar.gz, which .buildkite/site.sh made. TREE is what Git calls the content of web/. If the last
release holds the same content, it makes no new one and only looks how that one went. So it can run after every merge.
PLACE is how many commits `main` had. An older job that runs again puts no older site over a newer one.

OCTOPUS_URL and OCTOPUS_ACCOUNT come from octopus.ps1, TOKEN is what Buildkite says about the running job. Nothing is secret for long.
"""
from __future__ import annotations

import json
import os
import re
import sys
import time
import urllib.error
import urllib.request
import uuid

PAUSE = float(os.environ.get("PAUSE", "10"))
LIMIT = float(os.environ.get("LIMIT", str(40 * 60)))  # Octopus believes the job for an hour
PROJECT = "Folium site"


class Refused(Exception):
    def __init__(self, status: int, text: str):
        super().__init__("%d %s" % (status, text))
        self.status = status


class Octopus:
    def __init__(self, url: str, account: str, token: str, space: str):
        self.url, self.space, self.access = url.rstrip("/"), space, None
        where = self.ask("GET", self.url + "/.well-known/openid-configuration")["token_endpoint"]
        if not where.startswith(self.url + "/"):
            raise SystemExit("Octopus names another place for the sign-in: " + where)
        self.access = self.ask("POST", where, {
            "grant_type": "urn:ietf:params:oauth:grant-type:token-exchange", "audience": account,
            "subject_token": token, "subject_token_type": "urn:ietf:params:oauth:token-type:jwt"})["access_token"]

    def ask(self, method: str, address: str, body=None, kind: str = "application/json"):
        headers = {"Accept": "application/json"}
        if self.access:
            headers["Authorization"] = "Bearer " + self.access
        if body is not None:
            headers["Content-Type"] = kind
            body = body if isinstance(body, bytes) else json.dumps(body).encode()
        for pause in (1, 5, 15, None):
            try:
                with urllib.request.urlopen(urllib.request.Request(address, body, headers, method=method), timeout=300) as answer:
                    return json.load(answer)
            except urllib.error.HTTPError as error:
                # Only a question may be asked twice. Whether a release was made after all is seen on the next run.
                if method != "GET" or error.code < 500 or pause is None:
                    raise Refused(error.code, error.read(2000).decode(errors="replace")) from None
            except OSError:
                if method != "GET" or pause is None:
                    raise
            time.sleep(min(pause, PAUSE))

    def at(self, method: str, path: str, body=None, kind: str = "application/json"):
        return self.ask(method, "%s/api/%s/%s" % (self.url, self.space, path), body, kind)


def add(octopus: Octopus, package: str) -> None:
    name, line = os.path.basename(package), uuid.uuid4().hex
    with open(package, "rb") as file:
        body = b"".join((
            ('--%s\r\nContent-Disposition: form-data; name="file"; filename="%s"\r\nContent-Type: application/octet-stream\r\n\r\n' % (line, name)).encode(),
            file.read(), ("\r\n--%s--\r\n" % line).encode()))
    try:
        octopus.at("POST", "packages/raw?overwriteMode=FailIfExists", body, "multipart/form-data; boundary=" + line)
        print("Added", name)
    except Refused as error:
        if error.status != 409:
            raise
        # An earlier try of this job came as far as this. A package is never replaced.
        print(name, "is there already")


def targets(octopus: Octopus, project: dict) -> list[str]:
    """Where Octopus puts a release that is made now, by itself."""
    # Not the release's own list of its steps, which only those may read who may also see tenants.
    phases = octopus.at("GET", "lifecycles/" + project["LifecycleId"])["Phases"]
    return [place for phase in phases for place in phase["AutomaticDeploymentTargets"]]


def release_of(octopus: Octopus, project: dict, package: str, tree: str, place: int) -> dict:
    mark = "Content of web/: " + tree
    newest = "projects/%s/releases?take=1" % project["Id"]
    last = next(iter(octopus.at("GET", newest)["Items"]), None)
    if last and mark in (last.get("ReleaseNotes") or ""):
        print("The site is the same as in release", last["Version"])
        return last
    if last and (known := re.search(r"Place on main: (\d+)", last.get("ReleaseNotes") or "")) and int(known[1]) > place:
        print("Release %s is of a later commit, so this one is not needed any more" % last["Version"])
        return last
    version = re.fullmatch(r"folium-site\.(\d+\.\d+\.\d+)\.tar\.gz", os.path.basename(package))[1]
    add(octopus, package)
    octopus.at("POST", "releases/create/v1", {
        "SpaceId": octopus.space, "SpaceIdOrName": octopus.space, "ProjectName": PROJECT, "ReleaseVersion": version, "PackageVersion": version,
        "ReleaseNotes": "%s\n\nPlace on main: %d\n\nGoes to: %s\n\nCommit: %s\n\n%s" % (
            mark, place, " ".join(targets(octopus, project)), os.environ.get("COMMIT", "unknown"), os.environ.get("BUILD", ""))})
    print("Made release", version)
    made = next(iter(octopus.at("GET", newest)["Items"]), None)
    if not made or made["Version"] != version:
        raise SystemExit("Release %s is not the last one, so another one came in between. Run this again." % version)
    return made


def wait(octopus: Octopus, project: dict, release: dict) -> None:
    """Until the release is on every environment that Octopus puts it on by itself."""
    until, said = time.monotonic() + LIMIT, None
    # An older release doesn't go to an environment that came after it, so it says itself where it was to go.
    noted = re.search(r"Goes to:(.*)", release.get("ReleaseNotes") or "")
    wanted = noted[1].split() if noted else targets(octopus, project)
    if not wanted:
        raise SystemExit("Octopus puts nothing anywhere by itself, so nobody knows whether this version works.")
    names = {one["Id"]: one["Name"] for one in octopus.at("GET", "environments/all")}
    while True:
        states = {}
        for one in octopus.at("GET", "releases/%s/deployments?take=100" % release["Id"])["Items"]:  # the newest first
            if one["EnvironmentId"] not in states:
                states[one["EnvironmentId"]] = octopus.at("GET", "tasks/" + one["TaskId"])["State"]
        now = ", ".join("%s: %s" % (names.get(place, place), states.get(place, "not yet")) for place in wanted)
        if now != said:
            print(now)
            said = now
        if any(states.get(place) in ("Failed", "TimedOut", "Canceled") for place in wanted):
            raise SystemExit("Release %s did not get there. Its log is in Octopus." % release["Version"])
        if all(states.get(place) == "Success" for place in wanted):
            return
        if time.monotonic() > until:
            raise SystemExit("Release %s is still not there. Look at it in Octopus." % release["Version"])
        time.sleep(PAUSE)


def main() -> None:
    package, tree, place = sys.argv[1:]
    octopus = Octopus(os.environ["OCTOPUS_URL"], os.environ["OCTOPUS_ACCOUNT"], os.environ["TOKEN"], os.environ.get("OCTOPUS_SPACE", "Spaces-1"))
    project = next((one for one in octopus.at("GET", "projects/all") if one["Name"] == PROJECT), None)
    if not project:
        raise SystemExit("Octopus has no project %s, or this job may not see it." % PROJECT)
    wait(octopus, project, release_of(octopus, project, package, tree, int(place)))


if __name__ == "__main__":
    main()
