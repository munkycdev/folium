set -uo pipefail
bad=0
inside() { limactl shell --workdir / folium-linux "$@"; }
want() { local w=$1 n=$2; shift 2; "$@" > /tmp/o 2>&1; local r=$?; if { [ $r = 0 ] && [ $w = yes ]; } || { [ $r != 0 ] && [ $w = no ]; }; then echo "ok: $n"; else echo "WRONG ($r): $n"; bad=1; fi; tail -4 /tmp/o | sed 's/^/     /'; }
want no "the machine sees the home folder" inside test -e "$HOME/work"
echo secret > /tmp/www; (cd /tmp && python3 -m http.server 8123 --bind 127.0.0.1 > /dev/null 2>&1 &) ; sleep 1
want no "the machine reaches a program on the Mac" inside curl -fsS -m 8 http://host.lima.internal:8123/www
want no "a container reaches it" inside sudo docker run --rm curlimages/curl -fsS -m 8 http://192.168.5.2:8123/www
inside sudo nft delete table inet folium
want yes "without the wall it would (control)" inside curl -fsS -m 8 http://192.168.5.2:8123/www
inside sudo nft -f /etc/folium.nft
want yes "GitHub" inside curl -fsS -m 20 -o /dev/null https://github.com
want yes "GitHub from a container" inside sudo docker run --rm curlimages/curl -fsS -m 20 -o /dev/null https://github.com
# The new merge.sh is not on main yet, so the branch stands in for it.
inside sudo sed -i 's#refs/remotes/origin/main^#refs/remotes/origin/claude/linux-on-the-mac^#' /etc/buildkite-agent/hooks/command
main=$(git ls-remote https://github.com/munkycdev/folium refs/heads/claude/linux-on-the-mac | cut -f1)
job() { # NAME=VALUE... over those of a good job
  inside sudo -u buildkite-agent env -C /var/lib/buildkite-agent BUILDKITE=true CI=true BUILDKITE_JOB_ID=00000000-0000-0000-0000-000000000001 \
    BUILDKITE_AGENT_NAME=trial BUILDKITE_ORGANIZATION_SLUG=munkyc BUILDKITE_PIPELINE_SLUG=folium BUILDKITE_PIPELINE_PROVIDER=github BUILDKITE_BUILD_NUMBER=1 \
    BUILDKITE_REPO=https://github.com/munkycdev/folium.git BUILDKITE_BRANCH=claude/linux-on-the-mac BUILDKITE_COMMIT=$main BUILDKITE_PULL_REQUEST=1 \
    BUILDKITE_PULL_REQUEST_REPO=https://github.com/munkycdev/folium.git BUILDKITE_BUILD_PATH=/var/lib/buildkite-agent/builds BUILDKITE_HOOKS_PATH=/etc/buildkite-agent/hooks \
    BUILDKITE_GIT_MIRRORS_PATH=/gitmirror BUILDKITE_PLUGINS_ENABLED=false BUILDKITE_LOCAL_HOOKS_ENABLED=false BUILDKITE_COMMAND_EVAL=true BUILDKITE_BIN_PATH=/usr/bin \
    BUILDKITE_AGENT_ACCESS_TOKEN=none BUILDKITE_COMMAND="bash .buildkite/checks.sh" "$@" buildkite-agent bootstrap --phases "plugin,checkout,command"
}
want no "a job with another command" job BUILDKITE_COMMAND="bash .buildkite/checks.sh; id"
want no "a job from another repository" job BUILDKITE_REPO=https://github.com/someone/folium.git
want no "a change from a fork" job BUILDKITE_PULL_REQUEST_REPO=https://github.com/someone/folium.git
want no "a change whose origin is not said" job BUILDKITE_PULL_REQUEST_REPO=
want no "a commit on no branch" inside sudo -u buildkite-agent bash -c "rm -rf /tmp/c; git clone -q https://github.com/munkycdev/folium.git /tmp/c && cd /tmp/c && git -c user.name=x -c user.email=x@x commit -q --allow-empty -m x && BUILDKITE_COMMIT=\$(git rev-parse HEAD) /etc/buildkite-agent/hooks/post-checkout"
# Nothing that a change had in its hands is there afterwards.
inside sudo touch /var/lib/buildkite-agent/builds/left
job BUILDKITE_COMMAND=id > /dev/null 2>&1
want no "a file of the last job is left" inside sudo test -e /var/lib/buildkite-agent/builds/left
inside sudo cat /etc/apparmor.d/docker 2>/dev/null | head -3
echo "::group::the real checks"; job; r=$?; echo "::endgroup::"; [ $r = 0 ] && echo "ok: the real checks" || { echo "WRONG: the real checks"; bad=1; }
echo "::group::once more, over what was left"; job > /tmp/second 2>&1; r=$?; tail -30 /tmp/second; echo "::endgroup::"; [ $r = 0 ] && echo "ok: again" || { echo "WRONG: again"; bad=1; }
exit $bad
