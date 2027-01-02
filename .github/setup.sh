# setup.ps1 itself, with a token that is not one, in a terminal as Dave has it.
set -uo pipefail
sed -i "s/^if (-not \$IsMacOS).*//" .buildkite/mac/setup.ps1
run() { # LOG, and types the token when it is asked for
  : > "$1"; rm -f /tmp/keys; mkfifo /tmp/keys
  ( exec 3> /tmp/keys; for i in $(seq 900); do grep -q "Agent token" "$1" && { sleep 1; echo bkct_made_up_token >&3; break; }; kill -0 $$ || exit; [ -e "$1.end" ] && break; sleep 1; done; sleep 2 ) &
  rm -f "$1.end"; script -qefc "pwsh -NoProfile -File .buildkite/mac/setup.ps1" "$1" < /tmp/keys; local r=$?; touch "$1.end"; wait; return $r
}
bad=0
say() { if [ "$1" = 0 ]; then echo "ok: $2"; else echo "WRONG: $2"; bad=1; fi; }
inside() { limactl shell --workdir / folium-linux "$@"; }
run /tmp/first; [ $? != 0 ]; say $? "a made up token is refused"
grep -q "it sees no folder of this Mac" /tmp/first; say $? "the machine was made"
grep -q "Was it the right token" /tmp/first; say $? "it says so"
! grep -q bkct_made_up /tmp/first; say $? "the token is not shown"
! inside sudo test -e /etc/buildkite-agent/token; say $? "the made up token is gone"
inside sudo sh -c 'umask 077; echo bkct_kept > /etc/buildkite-agent/token; chown buildkite-agent: /etc/buildkite-agent/token; rm /usr/local/sbin/folium-ready; apt-get remove -y -qq docker.io > /dev/null 2>&1'
run /tmp/second; [ $? != 0 ]; say $? "no sign-in with the token of before"
grep -q "look at your network first" /tmp/second; say $? "it says so"
inside sudo test -s /etc/buildkite-agent/token; say $? "the token of before is kept"
inside sudo test -x /usr/local/sbin/folium-ready; say $? "a start that broke off is made up for"
inside sh -c 'command -v docker > /dev/null'; say $? "and so is an installation"
inside sudo sh -c 'systemctl stop buildkite-agent; rm /etc/buildkite-agent/token'
exit $bad
