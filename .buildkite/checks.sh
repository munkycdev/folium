#!/usr/bin/env bash
# The job `checks` of .github/workflows/checks.yml, on Buildkite.
# Buildkite's own container refuses pivot_root, which the guard needs to shut the engine in. So the checks run in a
# container without that filter. It gets no other right, and in it they are an ordinary user.
source "$(dirname "$0")/merge.sh"
# Each night, and when a night is repeated, they also prove themselves on the ordinary disk.
night=
if [ "$BUILDKITE_BRANCH" = main ] && [ "${BUILDKITE_SOURCE:-}" != webhook ]; then night=--real-disk; fi
# The checkout borrows its history from the mirror. The guard needs that to read the base revision.
docker run --rm --security-opt seccomp=unconfined --shm-size 6g \
  -v "$PWD:/folium" -v /gitmirror:/gitmirror:ro -w /folium -e "BASE=${BASE:-}" -e "NIGHT=$night" \
  ubuntu:24.04@sha256:541f4bc68ba6724c7bbf055e3f8e9fd1be134f690a5521a22e7904249ed82f09 bash .buildkite/inside.sh
