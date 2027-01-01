#!/usr/bin/env bash
# Puts the image that lies beside this file on a site, asks the site what nobody may see, and goes back if an answer is wrong.
# Its settings stay, so guests who were shut out stay out. octopus.sh says which site, and who signs in. It needs Docker.
set -euo pipefail
here=$PWD
home=$(mktemp -d "$here/sign-in-XXXXXX") # the sign-in ends with it. Not in /tmp, which Octopus's machine hides from Docker
trap 'rm -rf "$home"' EXIT
mkdir "$home/bin" "$home/azure" "$home/docker"
tool() { # NAME, IMAGE, and the way in
  docker pull --quiet "${2##* }" > /dev/null # by itself, because Octopus shows its progress as errors
  printf '#!/usr/bin/env bash\nexec docker run --rm -i --user %q -v %q:/home/me -e HOME=/home/me -e AZURE_CONFIG_DIR=/home/me/azure -e DOCKER_CONFIG=/home/me/docker -v %q:/release:ro %s "$@"\n' \
    "$(id -u):$(id -g)" "$home" "$here" "$2" > "$home/bin/$1"
  chmod +x "$home/bin/$1"
}
tool az "--entrypoint az mcr.microsoft.com/azure-cli:2.94.1@sha256:32a819682322c5479caff119b47bf5d74ee2c745f779220b719046560c37903a"
tool crane "gcr.io/go-containerregistry/crane@sha256:a7c3de7971100561a150ba68fd3f4beff59555320f7273acaedcfa58fa59a5c7"
export PATH="$home/bin:$PATH" APP GROUP

(umask 077 && printf %s "$TOKEN" > "$home/token") # not on a command line, where every program could read it
az login --service-principal --username "$CLIENT" --tenant "$TENANT" --federated-token @/home/me/token -o none
az account set --subscription "$SUBSCRIPTION"

image="$REGISTRY/folium-web@$(cat digest)"
if [ "$ADDS_IMAGE" = yes ]; then
  az acr login --name "${REGISTRY%%.*}" --expose-token --query accessToken -o tsv \
    | crane auth login "$REGISTRY" --username 00000000-0000-0000-0000-000000000000 --password-stdin
  pushed=$(crane push /release/image.tar "$REGISTRY/folium-web:$VERSION")
  [ "$pushed" = "$image" ] || { echo "The registry has $pushed, and the checks tried $image."; exit 1; }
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
