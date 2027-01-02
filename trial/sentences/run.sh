#!/bin/sh
# Builds and runs the trial in a temporary folder, free and in the closed sandbox without network.
set -e
here=$(cd "$(dirname "$0")" && pwd); work=$(mktemp -d)
cat > "$work/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>me.folium.trial.sentences</string><key>CFBundleName</key><string>Folium's trial of sentences</string></dict></plist>
P
cat > "$work/closed.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>com.apple.security.app-sandbox</key><true/></dict></plist>
P
xcrun swiftc -O -swift-version 5 -target arm64-apple-macos27.0 -o "$work/trial" "$here/main.swift" "$here/../../tools/tagger/Scenes.swift" -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker "$work/Info.plist"
codesign -f -s - --entitlements "$work/closed.plist" "$work/trial" 2>/dev/null
"$work/trial"
