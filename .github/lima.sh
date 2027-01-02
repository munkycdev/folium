set -uo pipefail
bad=0
inside() { limactl shell --workdir / folium-linux "$@"; }
want() { local w=$1 n=$2; shift 2; "$@" > /tmp/o 2>&1; local r=$?; if { [ $r = 0 ] && [ $w = yes ]; } || { [ $r != 0 ] && [ $w = no ]; }; then echo "ok: $n"; else echo "WRONG ($r): $n"; bad=1; fi; tail -4 /tmp/o | sed 's/^/     /'; }
refused() { local t=$1 n=$2; shift 2; "$@" > /tmp/o 2>&1; local r=$?; if [ $r != 0 ] && grep -qF "$t" /tmp/o; then echo "ok: refused, $n"; else echo "WRONG ($r): $n"; bad=1; tail -12 /tmp/o | sed 's/^/     /'; fi; }
want no "the machine sees the home folder" inside test -e "$HOME/work"
echo secret > /tmp/www; (cd /tmp && python3 -m http.server 8123 --bind 127.0.0.1 > /dev/null 2>&1 &) ; sleep 1
want no "the machine reaches a program on the Mac" inside curl -fsS -m 8 http://host.lima.internal:8123/www
want no "a container reaches it" inside sudo docker run --rm curlimages/curl -fsS -m 8 http://192.168.5.2:8123/www
ip=$(hostname -I | cut -d' ' -f1)
(cd /tmp && sudo python3 -m http.server 53 --bind "$ip" > /dev/null 2>&1 &) ; sleep 1
want no "port 53 of another device" inside curl -fsS -m 8 "http://$ip:53/www"
(cd /tmp && sudo python3 -c "
import socket; s=socket.socket(socket.AF_INET,socket.SOCK_DGRAM); s.bind(('$ip',67))
while True: open('/tmp/dhcp','a').write(s.recvfrom(99)[0].decode())" > /dev/null 2>&1 &) ; sleep 1
knock() { inside sudo docker run --rm --entrypoint sh curlimages/curl -c "echo $1 | nc -u -w 2 $ip 67"; sleep 1; grep -q "$1" /tmp/dhcp; }
want no "port 67 of another device, from a container" knock walled
inside sudo nft delete table inet folium
want yes "without the wall it would, port 67 (control)" knock open
want yes "without the wall it would, port 53 (control)" inside curl -fsS -m 8 "http://$ip:53/www"
want yes "without the wall it would (control)" inside curl -fsS -m 8 http://192.168.5.2:8123/www
inside sudo nft -f /etc/folium.nft
want yes "GitHub" inside curl -fsS -m 20 -o /dev/null https://github.com
want yes "GitHub from a container" inside sudo docker run --rm curlimages/curl -fsS -m 20 -o /dev/null https://github.com
# The new merge.sh is not on main yet, so the branch stands in for it.
inside sudo sed -i 's#refs/remotes/origin/main^#refs/remotes/origin/claude/linux-on-the-mac^#' /etc/buildkite-agent/hooks/command
main=$(git ls-remote https://github.com/munkycdev/folium refs/heads/claude/linux-on-the-mac | cut -f1)
job() { # NAME=VALUE... over those of a good job
  inside sudo -u buildkite-agent env -C /var/lib/buildkite-agent BUILDKITE=true CI=true BUILDKITE_JOB_ID=00000000-0000-0000-0000-000000000001 \
    BUILDKITE_AGENT_NAME=daves-mac BUILDKITE_ORGANIZATION_SLUG=munkyc BUILDKITE_PIPELINE_SLUG=folium BUILDKITE_PIPELINE_PROVIDER=github BUILDKITE_BUILD_NUMBER=1 \
    BUILDKITE_REPO=https://github.com/munkycdev/folium.git BUILDKITE_BRANCH=claude/linux-on-the-mac BUILDKITE_COMMIT=$main BUILDKITE_PULL_REQUEST=1 \
    BUILDKITE_PULL_REQUEST_REPO=https://github.com/munkycdev/folium.git BUILDKITE_BUILD_PATH=/var/lib/buildkite-agent/builds BUILDKITE_HOOKS_PATH=/etc/buildkite-agent/hooks \
    BUILDKITE_GIT_MIRRORS_PATH=/gitmirror BUILDKITE_PLUGINS_ENABLED=false BUILDKITE_LOCAL_HOOKS_ENABLED=false BUILDKITE_COMMAND_EVAL=true BUILDKITE_BIN_PATH=/usr/bin \
    BUILDKITE_AGENT_ACCESS_TOKEN=none BUILDKITE_COMMAND="bash .buildkite/checks.sh" "$@" buildkite-agent bootstrap --phases "plugin,checkout,command"
}
refused "not one of the Linux checks" "another command" job BUILDKITE_COMMAND="bash .buildkite/checks.sh; id"
refused "not from Folium's repository" "another repository" job BUILDKITE_REPO=https://github.com/someone/folium.git
refused "comes from a copy" "a fork" job BUILDKITE_PULL_REQUEST_REPO=https://github.com/someone/folium.git
refused "comes from a copy" "an origin that is not said" job BUILDKITE_PULL_REQUEST_REPO=
refused "a checkout of its own" "another checkout" job BUILDKITE_BUILD_CHECKOUT_PATH=/var/lib/buildkite-agent/keep
refused "leaves out a part" "a job without its checkout" job BUILDKITE_BOOTSTRAP_PHASES=command
refused "take files along" "a job that takes files along" job BUILDKITE_ARTIFACT_PATHS=/etc/buildkite-agent/token
# GitHub's own merge of the change is a real commit that is on no branch, as a fork's would be.
loose=$(git ls-remote https://github.com/munkycdev/folium refs/pull/70/merge | cut -f1); echo "loose: $loose"
refused "on no branch" "a commit on no branch" job BUILDKITE_COMMIT="$loose" BUILDKITE_PULL_REQUEST=70 BUILDKITE_REFSPEC=refs/pull/70/merge
# Nothing that a change had in its hands is there afterwards, and nothing of it still runs.
inside sudo touch /var/lib/buildkite-agent/builds/left
inside sudo docker run -d --name left -v /var/lib/buildkite-agent/builds:/b --entrypoint sh curlimages/curl -c 'trap "" TERM; while :; do sleep 1; done' > /dev/null
want yes "the container of a stopped job runs (control)" inside sudo docker inspect left
job > /dev/null 2>&1 BUILDKITE_BRANCH=main
want no "it is left" inside sudo docker inspect left
want no "a file of the last job is left" inside sudo test -e /var/lib/buildkite-agent/builds/left
inside sudo cat /etc/apparmor.d/docker 2>/dev/null | head -3
echo "::group::the real checks"; job BUILDKITE_COMMIT=HEAD; r=$?; echo "::endgroup::"; [ $r = 0 ] && echo "ok: the real checks" || { echo "WRONG: the real checks"; bad=1; }
exit $bad
