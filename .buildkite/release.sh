#!/usr/bin/env bash
# Hands the site that the step before has tested to Octopus Deploy. Octopus believes only this step, and only on main.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
[ "$BUILDKITE_BRANCH" = main ] || { echo "Only main gets a release."; exit 1; }
if [ -z "${OCTOPUS_URL:-}" ]; then echo "Octopus is not set up yet (web/infra/octopus.ps1), so there is no release."; exit 0; fi
[ "$(git rev-parse --is-shallow-repository)" = false ] || { echo "Without the whole history nobody can tell which site is newer."; exit 1; }
buildkite-agent artifact download "release/*" . --step site
TOKEN=$(buildkite-agent oidc request-token --audience "$OCTOPUS_ACCOUNT")
export TOKEN COMMIT="$BUILDKITE_COMMIT" BUILD="$BUILDKITE_BUILD_URL"
docker run --rm -v "$PWD:/folium:ro" -w /folium -e PYTHONUNBUFFERED=1 -e OCTOPUS_URL -e OCTOPUS_ACCOUNT -e TOKEN -e COMMIT -e BUILD \
  python:3.14-slim@sha256:6d1ef73b35eb9aa9e2e268517bc82e2e8ec7a74dbac397b46c70b020331084d0 python3 -B web/infra/release.py release/folium-site.*.tar.gz "$(git rev-parse HEAD:web)" "$(git rev-list --count HEAD)"
