#!/usr/bin/env bash
# Asks a running site for what nobody may get without a code. It fails if any answer is not a refusal.
#   web/infra/probe.sh https://folium.munkyc.dev [ALBUM/PHOTO]
# Without the address of a real photo it can't notice a site that shows every album to everybody.
set -uo pipefail
site=${1:?the address of the site}
photo=${2:-probe2222222/probe2222222}
wrong=0
expect() { # STATUS, WHAT, and what curl needs
  local status=$1 what=$2 got
  shift 2
  got=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 20 --retry 3 --retry-connrefused "$@")
  if [ "$got" = "$status" ]; then echo "ok: $what ($got)"; else echo "::error::$what: $got instead of $status"; wrong=1; fi
}
expect 200 "the first page" "$site/"
expect 403 "an album without a code" "$site/a/${photo%/*}"
expect 403 "a photo page without a code" "$site/a/$photo"
expect 404 "a picture without a code" "$site/a/$photo/large.jpg"
expect 422 "a code that nobody has" --data-urlencode "code=PROBE-0000-0000-0000" "$site/open"
expect 401 "reading the journal without a signature" "$site/publish/journal"
expect 401 "publishing without a signature" -X PUT --data-binary "probe" "$site/publish/journal/1"
exit $wrong
