#!/usr/bin/env bash
# Puts the image that lies beside this file on a site, asks the site what nobody may see, and goes back if an answer is wrong.
# Its settings stay, so guests who were shut out stay out. octopus.sh says which site, and who signs in. It needs Docker.
set -euo pipefail
key=${KEY:-}
unset KEY # no other program needs it
# The sign-in stays in a container and ends with it. Nothing is shared with a folder here, because Docker on Octopus's machine
# gives its containers no access to one.
home=$(mktemp -d)
mkdir "$home/bin" "$home/docker"
box= holds=
trap 'rm -rf "$home"; [ -z "$box$holds" ] || docker rm --force $box $holds > /dev/null' EXIT
fetch() { docker pull --quiet "$1" > /dev/null; } # by itself, because Octopus shows its progress as errors
cli=mcr.microsoft.com/azure-cli:2.94.1@sha256:32a819682322c5479caff119b47bf5d74ee2c745f779220b719046560c37903a
fetch "$cli"
box=$(docker run --detach --env AZURE_CORE_DISABLE_PROGRESS_BAR=true --entrypoint sleep "$cli" 3600)
printf '#!/usr/bin/env bash\nexec docker exec -i %q az "$@"\n' "$box" > "$home/bin/az"
chmod +x "$home/bin/az"
export PATH="$home/bin:$PATH" APP GROUP DOCKER_CONFIG="$home/docker"

printf %s "$TOKEN" | docker exec -i "$box" sh -c 'umask 077 && cat > /token' # not on a command line, where every program could read it
az login --service-principal --username "$CLIENT" --tenant "$TENANT" --federated-token @/token -o none
az account set --subscription "$SUBSCRIPTION"

image="$REGISTRY/folium-web@$(cat digest)"
case $ADDS_IMAGE in yes | no | bad) ;; *) echo "Project.AddsImage has to be yes, no or bad, and is '$ADDS_IMAGE'."; exit 1 ;; esac
if [ "$ADDS_IMAGE" != no ]; then
  [ -n "$key" ] || { echo "Project.RegistryKey is missing, so nothing can be added to $REGISTRY."; exit 1; }
  copier=gcr.io/go-containerregistry/crane@sha256:a7c3de7971100561a150ba68fd3f4beff59555320f7273acaedcfa58fa59a5c7
  fetch "$copier"
  holds=$(docker create "$copier")
  docker cp --quiet "$holds:/ko-app/crane" "$home/bin/crane" # one program that needs nothing else, so it runs here
  printf %s "$key" | crane auth login "${REGISTRY%%/*}" --username "${REGISTRY#*/}" --password-stdin
  pushed=$(crane push image.tar "$REGISTRY/folium-web:$VERSION")
  [ "$pushed" = "$image" ] || { echo "The registry has $pushed, and the checks tried $image."; exit 1; }
  # To see now and then that a bad version goes back: the same one, but it starts and then answers nobody. Only for staging.
  if [ "$ADDS_IMAGE" = bad ]; then image=$(crane mutate "$image" --env AllowedHosts=nobody.invalid --tag "$REGISTRY/folium-web:$VERSION-bad"); fi
fi

# What answers now, which is not what was asked for last if that did not start.
ready=$(az containerapp show -n "$APP" -g "$GROUP" --query properties.latestReadyRevisionName -o tsv)
before=$(az containerapp revision show -n "$APP" -g "$GROUP" --revision "$ready" --query 'properties.template.containers[0].image' -o tsv)
[ -n "$before" ] || { echo "Nobody knows what answers now, so there would be no way back."; exit 1; }

# shellcheck disable=SC2086 # a photo and two codes
ask() { curl -fsS --retry 5 --retry-delay 3 --retry-all-errors "$SITE/health" && echo && bash probe.sh "$SITE" $ALBUM; }
echo "From $before to $image"
if bash rollout.sh "$image" && ask; then exit 0; fi
echo "The new version did not start, did not answer or did not keep its doors shut. Going back to $before."
if bash rollout.sh "$before" && ask; then echo "$before is back, and was asked the same questions."; else echo "THE WAY BACK FAILED TOO. Look at $SITE now."; fi
exit 1
