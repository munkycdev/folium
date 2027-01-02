"""Tries release.py and golive.sh against made-up stand-ins for Octopus Deploy, Azure and the site. Nothing here goes online.

  python3 -B web/infra/try_release.py
"""
from __future__ import annotations

import http.server
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import threading
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))


class Pretend(http.server.BaseHTTPRequestHandler):
    """Octopus as release.py knows it. What it has is in the server's `has`."""

    def log_message(self, *_):
        pass

    def answer(self, status, body):
        text = json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Length", str(len(text)))
        self.end_headers()
        self.wfile.write(text)

    def do_GET(self):
        has, path = self.server.has, self.path
        if path == "/.well-known/openid-configuration":
            return self.answer(200, {"token_endpoint": has["door"] or "http://127.0.0.1:%d/token" % self.server.server_port})
        if self.headers.get("Authorization") != "Bearer good":
            return self.answer(401, {})
        if has["stumbles"]:
            has["stumbles"] -= 1
            return self.answer(503, {})
        if path == "/api/Spaces-1/projects/all":
            return self.answer(200, [{"Id": "Projects-9", "Name": "Another"}, {"Id": "Projects-1", "Name": "Folium site", "LifecycleId": "Lifecycles-2"}])
        if path == "/api/Spaces-1/projects/Projects-1/releases?take=1":
            return self.answer(200, {"Items": has["releases"][-1:]})
        if path == "/api/Spaces-1/environments/all":
            return self.answer(200, [{"Id": "E-1", "Name": "Staging"}, {"Id": "E-2", "Name": "Production"}])
        if path.endswith("/progression"):
            return self.answer(403, {"ErrorMessage": "Missing permission: TenantView"})  # as the real one said
        if path == "/api/Spaces-1/lifecycles/Lifecycles-2":
            return self.answer(200, {"Phases": [{"AutomaticDeploymentTargets": [place]} for place in has["automatic"]]})
        if re.fullmatch(r"/api/Spaces-1/releases/R-\d+/deployments\?take=100", path):
            if len(has["turns"]) > 1:
                has["turns"].pop(0)
            return self.answer(200, {"Items": [{"EnvironmentId": place, "TaskId": state} for place, state in has["turns"][0]]})
        if path.startswith("/api/Spaces-1/tasks/"):
            return self.answer(200, {"State": path.rsplit("/", 1)[1]})
        self.answer(404, {})

    def do_POST(self):
        has, body = self.server.has, self.rfile.read(int(self.headers["Content-Length"]))
        if self.path == "/token":
            asked = json.loads(body)
            good = asked["subject_token"] == "job" and asked["audience"] == "account"
            return self.answer(200, {"access_token": "good"}) if good else self.answer(400, {"error": "invalid_request"})
        if self.headers.get("Authorization") != "Bearer good":
            return self.answer(401, {})
        if self.path == "/api/Spaces-1/packages/raw?overwriteMode=FailIfExists":
            name = re.search(rb'filename="([^"]+)"', body)[1].decode()
            if name in has["packages"]:
                return self.answer(409, {})
            has["packages"][name] = body.split(b"\r\n\r\n", 1)[1].rsplit(b"\r\n--", 1)[0]
            return self.answer(200, {})
        if self.path == "/api/Spaces-1/releases/create/v1":
            asked = json.loads(body)
            has["releases"].append({"Id": "R-%d" % (len(has["releases"]) + 1), "Version": asked["ReleaseVersion"], "ReleaseNotes": asked["ReleaseNotes"]})
            return self.answer(201, {})
        self.answer(404, {})


class Release(unittest.TestCase):
    def setUp(self):
        self.server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Pretend)
        self.has = self.server.has = {"door": None, "stumbles": 0, "packages": {}, "releases": [], "automatic": ["E-1"], "turns": [[("E-1", "Success")]]}
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        self.folder = tempfile.TemporaryDirectory()
        self.addCleanup(self.folder.cleanup)
        self.addCleanup(self.server.server_close)
        self.addCleanup(self.server.shutdown)

    def run_it(self, version="1.0.7", tree="aaa", token="job", limit="20", place=7):
        package = os.path.join(self.folder.name, "folium-site.%s.tar.gz" % version)
        with open(package, "wb") as file:
            file.write(b"\x1f\x8b\r\n--in the middle\r\n" + version.encode())
        return subprocess.run([sys.executable, "-B", os.path.join(HERE, "release.py"), package, tree, str(place)], capture_output=True, text=True, timeout=60, env={
            **os.environ, "OCTOPUS_URL": "http://127.0.0.1:%d" % self.server.server_port, "OCTOPUS_ACCOUNT": "account", "TOKEN": token, "PAUSE": "0.01", "LIMIT": limit,
            "no_proxy": "127.0.0.1"})

    def test_a_new_version_arrives_whole_and_is_waited_for(self):
        self.has["turns"] = [[], [], [("E-1", "Queued")], [("E-1", "Executing")], [("E-1", "Success")]]
        self.has["stumbles"] = 2
        done = self.run_it()
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertEqual(self.has["packages"], {"folium-site.1.0.7.tar.gz": b"\x1f\x8b\r\n--in the middle\r\n1.0.7"})
        self.assertEqual([r["Version"] for r in self.has["releases"]], ["1.0.7"])
        self.assertIn("Staging: Executing", done.stdout)

    def test_the_same_site_gets_no_second_release_but_an_earlier_one_does(self):
        for version, tree in (("1.0.7", "aaa"), ("1.0.8", "aaa"), ("1.0.9", "bbb"), ("1.0.10", "aaa")):
            self.assertEqual(self.run_it(version, tree).returncode, 0)
        self.assertEqual([r["Version"] for r in self.has["releases"]], ["1.0.7", "1.0.9", "1.0.10"])

    def test_an_older_job_that_runs_again_puts_nothing_over_a_newer_site(self):
        self.assertEqual(self.run_it("1.0.11", "new", place=11).returncode, 0)
        for version in ("1.0.10", "1.0.12"):  # the job again, and the whole build again
            self.assertIn("later commit", self.run_it(version, "old", place=10).stdout)
        self.assertEqual([r["Version"] for r in self.has["releases"]], ["1.0.11"])

    def test_a_release_that_failed_stays_red_until_a_later_try_worked(self):
        self.has["turns"] = [[("E-1", "Failed")]]
        self.assertIn("did not get there", self.run_it().stderr)
        self.assertNotEqual(self.run_it("1.0.8").returncode, 0)
        self.has["turns"] = [[("E-1", "Success"), ("E-1", "Failed")]]
        self.assertEqual(self.run_it("1.0.9").returncode, 0)

    def test_every_automatic_place_counts(self):
        self.has["automatic"] = ["E-1", "E-2"]
        late = self.run_it(limit="0.3")
        self.assertIn("still not there", late.stderr)
        self.assertIn("Production: not yet", late.stdout)
        self.has["automatic"] = []
        self.assertIn("nothing anywhere", self.run_it("1.0.8", "bbb").stderr)

    def test_a_release_is_not_waited_for_where_it_was_never_to_go(self):
        self.assertEqual(self.run_it().returncode, 0)
        self.has["automatic"] = ["E-1", "E-2"]  # the live site came after it
        again = self.run_it("1.0.8", limit="0.3")
        self.assertEqual(again.returncode, 0, again.stderr)
        self.assertIn("still not there", self.run_it("1.0.9", "bbb", limit="0.3").stderr)

    def test_a_package_from_an_earlier_try_is_used_and_not_replaced(self):
        self.has["packages"]["folium-site.1.0.7.tar.gz"] = b"first"
        self.assertEqual(self.run_it().returncode, 0)
        self.assertEqual(self.has["packages"]["folium-site.1.0.7.tar.gz"], b"first")

    def test_nobody_else_gets_in_and_the_token_goes_nowhere_else(self):
        self.assertNotEqual(self.run_it(token="another job").returncode, 0)
        self.has["door"] = "http://127.0.0.1:1/token"
        self.assertIn("another place", self.run_it().stderr)
        self.assertEqual(self.has["releases"], [])


# In place of Docker: `az` says what runs, and `crane` says what it was given.
DOCKER = r'''#!/usr/bin/env bash
echo "docker $*" >> "$NOTES"
# A container on Octopus's machine can't use a folder of ours: twice it ended with "Permission denied" there.
case " $* " in *" -v "* | *" --volume "* | *" --mount "*) echo "Permission denied" >&2; exit 1 ;; esac
case "$1 $2" in
  "run --detach") echo box | tee -a "$FOLDER/left"; exit ;;
  "create "*) echo holds | tee -a "$FOLDER/left"; exit ;;
  "cp "*)
    case " $BAD " in *" copy "*) exit 1 ;; esac
    [ "$3" = holds:/ko-app/crane ] || exit 1
    printf '#!/usr/bin/env bash\necho "crane $*" >> "$NOTES"\ncase "$1" in auth) [ "$(cat)" = "$ADDS_KEY" ] && [ "$3" = reg.example ] && [ "$5" = owner ] ;; push) [ -e "$2" ] && echo "reg.example/owner/folium-web@$PUSHED" ;; mutate) echo "reg.example/owner/folium-web@sha256:bad" ;; esac\n' > "$4"
    chmod +x "$4"; exit ;;
  "rm --force") for one in "${@:3}"; do sed -i "/^$one$/d" "$FOLDER/left"; done; exit ;;
  "exec -i") [ "$3" = box ] || exit 1 ;;
esac
case "$*" in
  *"cat > /token") [ "$(cat)" = Project.Azure.OpenIdConnect.Jwt ] ;;
  *latestReadyRevisionName*) echo r1 ;;
  *"revision show"*) cat "$FOLDER/runs" ;;
esac
'''


class GoLive(unittest.TestCase):
    def run_it(self, bad=(), pushed="sha256:new", adds="yes", runs="ghcr.io/old:1", key="made-up-key"):
        with tempfile.TemporaryDirectory() as folder:
            def put(name, text):
                with open(os.path.join(folder, name), "w") as file:
                    file.write(text)
                os.chmod(os.path.join(folder, name), 0o755)
            os.mkdir(os.path.join(folder, "tools"))
            os.mkdir(os.path.join(folder, "tmp"))
            put("tools/docker", DOCKER)
            put("tools/curl", "#!/usr/bin/env bash\ntrue\n")
            put("digest", "sha256:new\n")
            put("image.tar", "")
            put("runs", runs)
            put("rollout.sh", 'echo "rollout $1" >> "$NOTES"; echo "$1" > "$FOLDER/runs"; case " $BAD " in *" start:$1 "*) exit 1 ;; esac\n')
            put("probe.sh", 'echo "probe $*" >> "$NOTES"; case " $BAD " in *" open:$(cat "$FOLDER/runs") "*) exit 1 ;; esac\n')
            shutil.copy(os.path.join(HERE, "golive.sh"), folder)
            shutil.copy(os.path.join(HERE, "octopus.sh"), folder)
            # As Octopus does: it reads octopus.sh into a script that knows its variables.
            put("tools/octopus", '#!/usr/bin/env bash\nget_octopusvariable() { case $1 in Project.Registry) echo reg.example/owner ;; Project.RegistryKey) echo "$ADDS_KEY" ;; Project.AddsImage) echo "$ADDS" ;; '
                                 'Project.ProbeAlbum) echo "a/b GOOD GONE" ;; Project.Site) echo https://site.example ;; *) echo "$1" ;; esac; }\nsource "$FOLDER/octopus.sh"\n')
            notes = os.path.join(folder, "notes")
            done = subprocess.run([os.path.join(folder, "tools/octopus")], capture_output=True, text=True, timeout=60, cwd="/", env={
                **os.environ, "PATH": os.path.join(folder, "tools") + ":" + os.environ["PATH"], "FOLDER": folder, "TMPDIR": os.path.join(folder, "tmp"), "NOTES": notes, "BAD": " ".join(bad), "PUSHED": pushed, "ADDS": adds, "ADDS_KEY": key})
            with open(os.path.join(folder, "left")) as file:
                self.assertEqual(file.read(), "", "a container stays behind")
            self.assertEqual(os.listdir(os.path.join(folder, "tmp")), [], "a sign-in stays behind")
            with open(notes) as file:
                lines = file.read().splitlines()
            with open(os.path.join(folder, "runs")) as file:
                return done, [line for line in lines if not line.startswith(("docker", "crane"))], lines, file.read().strip()

    NEW, OLD = "reg.example/owner/folium-web@sha256:new", "ghcr.io/old:1"

    def test_a_good_version_stays(self):
        done, steps, all_steps, runs = self.run_it()
        self.assertEqual((done.returncode, runs), (0, self.NEW), done.stderr)
        self.assertEqual(steps, ["rollout " + self.NEW, "probe https://site.example a/b GOOD GONE"])
        self.assertIn("--federated-token @/token", "\n".join(all_steps))
        self.assertNotIn("OpenIdConnect", "\n".join(all_steps))
        self.assertNotIn("made-up-key", "\n".join(all_steps) + done.stdout + done.stderr)

    def test_a_version_that_opens_a_door_or_does_not_start_goes_back(self):
        for fault in ("open:", "start:"):
            done, steps, _, runs = self.run_it(bad=[fault + self.NEW])
            self.assertEqual((done.returncode, runs), (1, self.OLD))
            self.assertEqual(steps[-2:], ["rollout " + self.OLD, "probe https://site.example a/b GOOD GONE"])
            self.assertIn("is back", done.stdout)

    def test_a_bad_version_can_be_asked_for(self):
        bad = "reg.example/owner/folium-web@sha256:bad"
        done, steps, all_steps, runs = self.run_it(adds="bad", bad=["open:" + bad])
        self.assertEqual((done.returncode, runs), (1, self.OLD))
        self.assertEqual([step for step in steps if step.startswith("rollout")], ["rollout " + bad, "rollout " + self.OLD])
        self.assertIn("crane mutate %s --env AllowedHosts=nobody.invalid --tag reg.example/owner/folium-web:Octopus.Release.Number-bad" % self.NEW, all_steps)

    def test_a_way_back_that_fails_is_said(self):
        done, _, _, _ = self.run_it(bad=["open:" + self.NEW, "open:" + self.OLD])
        self.assertEqual(done.returncode, 1)
        self.assertIn("THE WAY BACK FAILED TOO", done.stdout)

    def test_nothing_is_touched_if_the_image_is_missing_or_another_one_or_there_is_no_way_back(self):
        for given in ({"pushed": "sha256:other"}, {"runs": ""}, {"bad": ["copy"]}, {"adds": ""}, {"key": ""}):
            done, steps, _, _ = self.run_it(**given)
            self.assertEqual((done.returncode, steps), (1, []))

    def test_only_the_first_place_brings_the_image(self):
        done, _, steps, _ = self.run_it(adds="no", key="")
        self.assertEqual(done.returncode, 0)
        self.assertNotIn("push", "\n".join(steps))


if __name__ == "__main__":
    unittest.main()
