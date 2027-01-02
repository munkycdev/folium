#!/usr/bin/env bash
# What checks.sh runs in its container: everything as an ordinary user, whose folder the checkout becomes first.
set -euo pipefail
if [ "$(id -u)" = 0 ]; then
  chown -R builder: .
  exec su builder -c "bash .buildkite/inside.sh"
fi
export HOME=/home/builder PATH="/home/builder/.cargo/bin:$PATH"
rustup toolchain install > /dev/null 2>&1 # the one that rust-toolchain.toml names, which the image has already
rustc --version
if [ "$WHAT" = helper ]; then
  for try in 1 2 3 4 5; do # GitHub, where Greycard is, can't be reached at times
    if cargo fetch --locked --manifest-path develop/Cargo.toml; then break; fi
    [ "$try" -lt 5 ] || exit 1
    sleep $((try * 10))
  done
  echo "+++ Checks of the helper"
  export CARGO_PROFILE_DEV_DEBUG=0 # the linker needs more than the 8 GB of Dave's Mac's machine with what only a debugger reads
  exec python3 -B tools/develop.py
fi
echo "+++ All checks"
python3 -B tools/dev.py --real-disk
if [ -n "$BASE" ]; then
  echo "+++ The guard from the base revision"
  git show "$BASE:guard/trusted.py" > guard/trusted.py
  python3 -B guard/trusted.py "$BASE" --product target/debug/folium-headless
fi
