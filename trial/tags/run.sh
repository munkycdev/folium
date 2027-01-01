#!/bin/sh
# Compiles and runs both trials, free and inside macOS's sandbox without any right (no network, no files). Writes only into build/.
cd "$(dirname "$0")" && mkdir -p build && sw_vers && sysctl -n machdep.cpu.brand_string hw.memsize
for t in words model; do
  printf '<?xml version="1.0"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>me.folium.trial.tags</string></dict></plist>' > build/Info.plist
  printf '<?xml version="1.0"?><plist version="1.0"><dict><key>com.apple.security.app-sandbox</key><true/></dict></plist>' > build/closed.plist
  xcrun swiftc -O -swift-version 5 -parse-as-library Scenes.swift $t.swift -o build/$t -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker build/Info.plist || continue
  cp build/$t build/$t-closed && codesign -f -s - --entitlements build/closed.plist build/$t-closed
  echo "=== $t, free"; build/$t 2>&1; echo "=== $t, closed off"; build/$t-closed 2>&1 | grep -v "^ALL"
done
