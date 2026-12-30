#!/usr/bin/env bash
# Asks a running site for what nobody may get without a code. It fails if any answer is not a refusal.
#   web/infra/probe.sh https://folium.munkyc.dev [ALBUM/PHOTO [GOOD REVOKED]]
# Without the address of a real photo it can't notice a site that shows every album to everybody. With a code that opens this
# album, and one that was taken back, it also asks whether the first still does and the second no longer does.
set -uo pipefail
site=${1:?the address of the site}
photo=${2:-probe2222222/probe2222222}
wrong=0
expect() { # STATUS, WHAT, and what curl needs
  local status=$1 what=$2 got
  shift 2
  # Not with --retry: curl then wants to empty /dev/null first, and ends with 23.
  for pause in 1 2 4 0; do
    got=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 20 "$@") || got="$got, curl ended with $?"
    # After ten wrong codes in a minute even a good one has to wait.
    case $got in 429) sleep 61 ;; 5* | *curl*) sleep "${PAUSE:-$pause}" ;; *) break ;; esac
  done
  if [ "$got" = "$status" ]; then echo "ok: $what ($got)"; else echo "::error::$what: $got instead of $status"; wrong=1; fi
}
expect 200 "the first page" "$site/"
expect 403 "an album without a code" "$site/a/${photo%/*}"
expect 403 "a photo page without a code" "$site/a/$photo"
expect 404 "a picture without a code" "$site/a/$photo/large.jpg"
expect 422 "a code that nobody has" --data-urlencode "code=PROBE-0000-0000-0000" "$site/open"
if [ -n "${3:-}" ]; then
  expect 422 "a code that was taken back" --data-urlencode "code=$4" "$site/open"
  expect 303 "a good code" --data-urlencode "code=$3" "$site/open"
  # Once more for its cookies.
  cookies=$(curl -sS -o /dev/null -D - --max-time 20 --data-urlencode "code=$3" "$site/open" | sed -nE 's/^[Ss]et-[Cc]ookie: ([^;]+).*/\1/p' | paste -sd ';' -)
  expect 200 "the album with its code" -H "Cookie: $cookies" "$site/a/${photo%/*}"
  expect 200 "a picture with the code" -H "Cookie: $cookies" "$site/a/$photo/large.jpg"
fi
expect 401 "reading the journal without a signature" "$site/publish/journal"
expect 401 "publishing without a signature" -X PUT --data-binary "probe" "$site/publish/journal/1"
exit $wrong
