cd spike
swiftc -swift-version 6 main.swift MapKey.swift -o probe || exit 1
make() { A=$1.app/Contents; mkdir -p $A/MacOS; cp probe $A/MacOS/probe
  echo '<?xml version="1.0"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>me.folium.spike3</string><key>CFBundleExecutable</key><string>probe</string><key>CFBundlePackageType</key><string>APPL</string><key>CFBundleVersion</key><string>'$2'</string></dict></plist>' > $A/Info.plist
  echo '<?xml version="1.0"?><plist version="1.0"><dict><key>com.apple.security.app-sandbox</key><true/></dict></plist>' > r.plist
  codesign --force --sign - --entitlements r.plist $1.app; }
make a 1; make b 2
t() { perl -e 'alarm 8; exec @ARGV' "$@"; r=$?; [ $r = 0 ] || echo "   $2 $3 ENDED WITH $r"; }
a() { t a.app/Contents/MacOS/probe "$@"; }; b() { t b.app/Contents/MacOS/probe "$@"; }
see() { security dump-keychain 2>/dev/null | grep -A3 "folium spike 4" | grep "acct\|svce" ; security dump-keychain 2>/dev/null | grep '"acct"<blob>="MapTiler'; }
echo "== first build"; a keyone1 read; a forget read; a keytwo2 read; see
echo "== second build"; b read; b keythree read; see
echo "== first again"; a read; a keyfour4 read; see
echo "== second removes both"; b read; b forget; see
echo "== with a question"; export ASK=1; b forget & sleep 5; screencapture -x ../s.png; wait
true
