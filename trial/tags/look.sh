#!/bin/sh
# Makes "What macOS recognises.app" in build/. It is closed off by macOS: it reads only a folder picked in its dialog, and has no network.
set -e
cd "$(dirname "$0")"; A="build/What macOS recognises.app"; mkdir -p "$A/Contents/MacOS"
cat > "$A/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>me.folium.trial.recognises</string><key>CFBundleName</key><string>What macOS recognises</string><key>CFBundleExecutable</key><string>look</string><key>CFBundlePackageType</key><string>APPL</string><key>CFBundleShortVersionString</key><string>1</string><key>LSMinimumSystemVersion</key><string>27.0</string><key>NSHighResolutionCapable</key><true/></dict></plist>
P
cat > build/look.plist <<'P'
<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>com.apple.security.app-sandbox</key><true/><key>com.apple.security.files.user-selected.read-only</key><true/></dict></plist>
P
xcrun swiftc -O -swift-version 5 -parse-as-library -target arm64-apple-macosx27.0 Scenes.swift look.swift -o "$A/Contents/MacOS/look"
cp "$A/Contents/MacOS/look" build/look-free
codesign -f -s - --entitlements build/look.plist "$A"; codesign -d --entitlements - --xml "$A" 2>/dev/null; echo
xcrun swiftc -swift-version 5 -parse-as-library Scenes.swift make-files.swift -o build/make-files
