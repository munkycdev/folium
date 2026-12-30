#!/usr/bin/env bash
# Gives the site another image and waits until that version is the only one that answers. Its settings stay.
#   APP=ca-folium-web GROUP=rg-folium web/infra/rollout.sh IMAGE
set -uo pipefail
az containerapp update -n "$APP" -g "$GROUP" --image "$1" -o none || exit 1
latest= ready= on=
for _ in $(seq 36); do
  # A question that Azure does not answer is asked again.
  read -r latest ready <<< "$(az containerapp show -n "$APP" -g "$GROUP" \
    --query '[properties.latestRevisionName, properties.latestReadyRevisionName]' -o tsv | tr '\n' ' ')"
  on=$(az containerapp revision list -n "$APP" -g "$GROUP" --query 'length([?properties.active])' -o tsv)
  [ -n "$latest" ] && [ "$latest" = "$ready" ] && [ "$on" = 1 ] && exit 0
  sleep "${PAUSE:-5}"
done
if [ -n "$latest" ] && [ "$latest" = "$ready" ]; then echo "::error::The version before $latest does not stop."; exit 1; fi
echo "::error::$latest did not start, so $ready still answers. See: az containerapp logs show -n $APP -g $GROUP --revision $latest"
exit 1
