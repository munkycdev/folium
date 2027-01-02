#!/usr/bin/env bash
# The engine's checks and the guard. With the word helper: those of the program that develops photos (ADR 021).
# Buildkite's own container refuses pivot_root, which the guard needs to shut the engine in. So the checks run in a
# container without that filter, and without AppArmor's, which refuses `mount` on the Mac's Linux machine. It gets no other
# right, and in it they are an ordinary user.
source "$(dirname "$0")/merge.sh"
# The checkout borrows its history from the mirror. The guard needs that to read the base revision.
docker run --rm --security-opt seccomp=unconfined --security-opt apparmor=unconfined \
  -v "$PWD:/folium" -v /gitmirror:/gitmirror:ro -w /folium -e "BASE=${BASE:-}" -e "WHAT=${1:-engine}" \
  ubuntu:24.04@sha256:541f4bc68ba6724c7bbf055e3f8e9fd1be134f690a5521a22e7904249ed82f09 bash .buildkite/inside.sh
