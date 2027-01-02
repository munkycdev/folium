#!/usr/bin/env bash
# The engine's checks and the guard. With the word helper: those of the program that develops photos (ADR 021).
# Buildkite's own container refuses pivot_root, which the guard needs to shut the engine in. So the checks run in a
# container without that filter, and without AppArmor's, which refuses `mount` on the Mac's Linux machine. It gets no other
# right, and in it they are an ordinary user.
source "$(dirname "$0")/merge.sh"

# The tools are in an image, because Dave's Mac keeps it from job to job, and Ubuntu's server can need half an hour for them.
# It is made from this file and the version of Rust alone. So a change can't leave anything in it for the next one.
rust=$(git show HEAD:rust-toolchain.toml | sed -n 's/^channel = "\([0-9]*\.[0-9]*\.[0-9]*\)"$/\1/p')
[ -n "$rust" ] || { echo "rust-toolchain.toml names no version of Rust."; exit 1; }
echo "--- Tools"
load=; if docker buildx version > /dev/null 2>&1; then load=--load; fi # its builder keeps the image otherwise
docker build --quiet $load --build-arg "RUST=$rust" -t folium-tools - <<'IMAGE'
FROM ubuntu:24.04@sha256:541f4bc68ba6724c7bbf055e3f8e9fd1be134f690a5521a22e7904249ed82f09
# Everything is in Ubuntu's part "main", and the list of the other parts is ten times as long.
RUN sed -i 's/^Components:.*/Components: main/' /etc/apt/sources.list.d/ubuntu.sources && apt-get update -qq \
  && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends \
    build-essential ca-certificates curl git libfontconfig1-dev pkg-config python3 strace \
  && rm -rf /var/lib/apt/lists/* && useradd --create-home builder
USER builder
ENV HOME=/home/builder PATH=/home/builder/.cargo/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
RUN case $(uname -m) in \
    x86_64) sum=dd881cd289f588cae10e098b675fe77e2dc66cba7246a2ef2381f33a0f363c13 ;; \
    aarch64) sum=62688ed6e38d7331725d3d7d6029811188350be85d74f07f6edf22929a8a9125 ;; \
    *) echo "Nobody has said which Rust belongs on $(uname -m)."; exit 1 ;; \
  esac \
  && curl -fsS --retry 5 --retry-all-errors -o /tmp/rustup-init "https://static.rust-lang.org/rustup/archive/1.29.4/$(uname -m)-unknown-linux-gnu/rustup-init" \
  && echo "$sum  /tmp/rustup-init" | sha256sum --check --quiet && chmod 755 /tmp/rustup-init \
  && /tmp/rustup-init -y --quiet --profile minimal --default-toolchain none && rm /tmp/rustup-init
ARG RUST
RUN rustup toolchain install "$RUST" --profile minimal --component rustfmt --component clippy
USER root
IMAGE
docker image prune --force --filter until=720h > /dev/null # those that a newer one has replaced, after a month
image=folium-tools
if [ "${1:-}" = helper ]; then
  # Greycard and all it needs, about 150 MB. They follow from these two files alone, so a change with another list gets them in an image of its own.
  list=$(mktemp -d)
  for name in Cargo.toml Cargo.lock; do git show "HEAD:develop/$name" > "$list/$name"; done
  cat > "$list/Dockerfile" <<'IMAGE'
FROM folium-tools
USER builder
COPY --chown=builder Cargo.toml Cargo.lock /home/builder/list/
# GitHub, where Greycard is, can't be reached at times.
RUN cd /home/builder/list && mkdir src && touch src/main.rs \
  && for wait in 10 20 30 40 0; do if cargo fetch --locked --quiet; then exit 0; fi; sleep $wait; done; exit 1
USER root
IMAGE
  image=folium-tools-helper
  docker build --quiet $load -t "$image" "$list"
  rm -r "$list"
fi
# The checkout borrows its history from the mirror. The guard needs that to read the base revision.
docker run --rm --security-opt seccomp=unconfined --security-opt apparmor=unconfined \
  -v "$PWD:/folium" -v /gitmirror:/gitmirror:ro -w /folium -e "BASE=${BASE:-}" -e "WHAT=${1:-engine}" \
  "$image" bash .buildkite/inside.sh
