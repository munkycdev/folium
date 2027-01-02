#!/usr/bin/env bash
# What checks.sh runs in its container: first the tools as root, then everything else as an ordinary user.
set -euo pipefail
if [ "$(id -u)" = 0 ]; then
  echo "--- Tools"
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -qq
  apt-get install -y -qq --no-install-recommends build-essential ca-certificates curl git libfontconfig1-dev pkg-config python3 strace > /tmp/apt 2>&1 || { cat /tmp/apt; exit 1; }
  case $(uname -m) in # Dave's Mac is an aarch64
    x86_64) sum=dd881cd289f588cae10e098b675fe77e2dc66cba7246a2ef2381f33a0f363c13 ;;
    aarch64) sum=62688ed6e38d7331725d3d7d6029811188350be85d74f07f6edf22929a8a9125 ;;
    *) echo "Nobody has said which Rust belongs on $(uname -m)."; exit 1 ;;
  esac
  curl -fsS --retry 5 --retry-all-errors -o /tmp/rustup-init "https://static.rust-lang.org/rustup/archive/1.29.4/$(uname -m)-unknown-linux-gnu/rustup-init"
  echo "$sum  /tmp/rustup-init" | sha256sum --check --quiet
  chmod 755 /tmp/rustup-init
  useradd --create-home builder
  chown -R builder: .
  exec su builder -c "bash .buildkite/inside.sh"
fi
export HOME=/home/builder PATH="/home/builder/.cargo/bin:$PATH"
/tmp/rustup-init -y --quiet --profile minimal --default-toolchain none > /dev/null
rustup toolchain install > /dev/null 2>&1 # the one that rust-toolchain.toml names
rustc --version
if [ "$WHAT" = helper ]; then
  for try in 1 2 3 4 5; do # GitHub, where Greycard is, can't be reached at times
    if cargo fetch --locked --manifest-path develop/Cargo.toml; then break; fi
    [ "$try" -lt 5 ] || exit 1
    sleep $((try * 10))
  done
  echo "+++ Checks of the helper"
  exec python3 -B tools/develop.py
fi
echo "+++ All checks"
python3 -B tools/dev.py --real-disk
if [ -n "$BASE" ]; then
  echo "+++ The guard from the base revision"
  git show "$BASE:guard/trusted.py" > guard/trusted.py
  python3 -B guard/trusted.py "$BASE" --product target/debug/folium-headless
fi
