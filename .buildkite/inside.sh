#!/usr/bin/env bash
# What checks.sh runs in its container: first the tools as root, then everything else as an ordinary user.
set -euo pipefail
if [ "$(id -u)" = 0 ]; then
  echo "--- Tools"
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -qq
  apt-get install -y -qq --no-install-recommends build-essential ca-certificates curl git python3 strace > /tmp/apt 2>&1 || { cat /tmp/apt; exit 1; }
  curl -fsS --retry 5 --retry-all-errors -o /tmp/rustup-init https://static.rust-lang.org/rustup/archive/1.29.4/x86_64-unknown-linux-gnu/rustup-init
  echo "dd881cd289f588cae10e098b675fe77e2dc66cba7246a2ef2381f33a0f363c13  /tmp/rustup-init" | sha256sum --check --quiet
  chmod 755 /tmp/rustup-init
  useradd --create-home builder
  chown -R builder: .
  exec su builder -c "bash .buildkite/inside.sh"
fi
export HOME=/home/builder PATH="/home/builder/.cargo/bin:$PATH"
/tmp/rustup-init -y --quiet --profile minimal --default-toolchain none > /dev/null
rustup toolchain install > /dev/null 2>&1 # the one that rust-toolchain.toml names
rustc --version
echo "+++ All checks"
python3 -B tools/dev.py $NIGHT
if [ -n "$BASE" ]; then
  echo "+++ The guard from the base revision"
  git show "$BASE:guard/trusted.py" > guard/trusted.py
  python3 -B guard/trusted.py "$BASE" --product target/debug/folium-headless
fi
