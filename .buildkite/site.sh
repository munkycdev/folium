#!/usr/bin/env bash
# The checks of folium.munkyc.dev. It shares nothing with the app: another language, another host. Its pictures are drawn, or
# in the public domain. On main it also packs what Octopus Deploy gets: the image that was tried here, and the scripts that
# put it live (ADR 032). Everything runs in containers that share one network, so that the addresses are local ones.
source "$(dirname "$0")/merge.sh"
sdk=mcr.microsoft.com/dotnet/sdk:11.0.100@sha256:df45bb838cf806ad4436aac1bf2246187824dd6b87c7c6d08b35238a33a57112
azurite=mcr.microsoft.com/azure-storage/azurite:3.38.0@sha256:c26024d62bf4a5b88a40968afd217234c00e1fc9a4790dc6105d1ca7979f6eec
browser=mcr.microsoft.com/playwright:v1.63.0-noble@sha256:eff16c30e6f3f4af0a03fa4b706120d5e9b0891c344a27d64559aff5900a4a27
python=python:3.14-slim@sha256:6d1ef73b35eb9aa9e2e268517bc82e2e8ec7a74dbac397b46c70b020331084d0
crane=gcr.io/go-containerregistry/crane@sha256:a7c3de7971100561a150ba68fd3f4beff59555320f7273acaedcfa58fa59a5c7 # the one in golive.sh
work=$(mktemp -d "$PWD/.site-XXXXXX") # below the checkout, because Docker reaches that
trap 'docker rm -f site azurite > /dev/null 2>&1 || true; rm -rf "$work"' EXIT
into() { # CONTAINER whose network it shares, IMAGE, COMMAND
  local network=$1 image=$2
  shift 2
  docker run --rm --network "$network" -v "$PWD:/folium" -v "$work:/work" -w /folium \
    -e DOTNET_NOLOGO=true -e DOTNET_CLI_TELEMETRY_OPTOUT=true -e AZURITE=http://127.0.0.1:10000 "$image" "$@"
}

echo "--- Format, tests and the setup script"
docker run -d --name azurite "$azurite" > /dev/null # stands in for the storage in Azure
into container:azurite "$sdk" bash -c 'cd web && dotnet format Folium.Web.slnx --verify-no-changes && dotnet test --solution Folium.Web.slnx'
into none "$sdk" pwsh -NoProfile -Command '
  $ErrorActionPreference = "Stop"
  foreach ($script in Get-ChildItem /folium/web/infra/*.ps1) {
    $faults = $null
    [System.Management.Automation.Language.Parser]::ParseFile($script, [ref]$null, [ref]$faults) | Out-Null
    if ($faults) { $faults | Out-String | Write-Host; exit 1 }
  }'
docker run --rm -v "$PWD:/folium:ro" -w /folium "$python" python3 -B web/infra/try_release.py

echo "--- The image"
docker build --quiet --load -t folium-web web # its builder keeps the image otherwise
key=$(into none "$browser" node web/tests/mac.mjs /work/mac.key)
docker run -d --name site --read-only --tmpfs /tmp -e Store__Folder=/tmp/store -e "Publisher__Keys__0__Key=$key" folium-web > /dev/null
into container:site "$sdk" bash -c '
  curl -fsS --retry 20 --retry-delay 1 --retry-all-errors http://localhost:8080/health && bash web/infra/probe.sh http://localhost:8080'

echo "+++ In a browser"
mkdir -p shots
into bridge "$browser" npm install --silent --no-save --prefix /work/browser playwright-core@1.63.0
into container:site "$browser" bash -c 'KEY=/work/mac.key NODE_PATH=/work/browser/node_modules node web/tests/look.mjs http://localhost:8080 shots' \
  || { docker logs site; exit 1; }
# A real album this time, which the checks above have just published and visited.
into container:site "$sdk" bash web/infra/probe.sh http://localhost:8080 drawnhills22/drawnphoto122 CEDAR-7K2M-Q9X4-HT3B CEDAR-1111-2222-3333

if [ "$BUILDKITE_BRANCH" = main ]; then
  echo "--- What Octopus gets"
  mkdir -p release "$work/pack"
  docker save folium-web -o "$work/pack/image.tar"
  docker run --rm --user "$(id -u)" -v "$work/pack:/pack:ro" "$crane" digest --tarball /pack/image.tar > "$work/pack/digest"
  cp web/infra/{octopus,golive,rollout,probe}.sh "$work/pack"
  tar -C "$work/pack" -czf "release/folium-site.1.0.$BUILDKITE_BUILD_NUMBER.tar.gz" .
fi
