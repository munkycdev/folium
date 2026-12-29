cd spike
swiftc main.swift -o probe || exit 1
make() { A=$1.app/Contents; mkdir -p $A/MacOS; cp probe $A/MacOS/probe
  echo '<?xml version="1.0"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>me.folium.spike3</string><key>CFBundleExecutable</key><string>probe</string><key>CFBundlePackageType</key><string>APPL</string><key>CFBundleVersion</key><string>'$2'</string></dict></plist>' > $A/Info.plist
  echo '<?xml version="1.0"?><plist version="1.0"><dict><key>com.apple.security.app-sandbox</key><true/></dict></plist>' > r.plist
  codesign --force --sign - --entitlements r.plist $1.app; }
make a 1; make b 2
t() { perl -e 'alarm 8; exec @ARGV' "$@"; r=$?; [ $r = 0 ] || echo "   $2 $3 ENDED WITH $r"; }
a() { t a.app/Contents/MacOS/probe "$@"; }; b() { t b.app/Contents/MacOS/probe "$@"; }
echo "== first"; for n in one two three four five six; do a add $n; done; a read one
echo "== second"
b read one; b list x; b label one; b other one; b empty two; b rename three; b delete four; b add seven; b read seven; b add five; b delete seven; b read seven
echo "== first again"; for n in one two three three-removed four; do a read $n; done; a list x
echo "== with questions allowed"; export ASK=1; b delete five; b empty six; b read six; a read six
screencapture -x ../s.png; true
