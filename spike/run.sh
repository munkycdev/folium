cd spike; rm probe.swift
swiftc main.swift MapKey.swift MapTiler.swift -o probe || exit 1
make() { A=$1.app/Contents; mkdir -p $A/MacOS; cp probe $A/MacOS/probe
  echo '<?xml version="1.0"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>me.folium.spike2</string><key>CFBundleExecutable</key><string>probe</string><key>CFBundlePackageType</key><string>APPL</string><key>CFBundleVersion</key><string>'$2'</string></dict></plist>' > $A/Info.plist
  echo '<?xml version="1.0"?><plist version="1.0"><dict><key>com.apple.security.app-sandbox</key><true/></dict></plist>' > r.plist
  codesign --force --sign - --entitlements r.plist $1.app; }
make a 1; make b 2; P=Contents/MacOS/probe
see() { security dump-keychain 2>/dev/null | grep "folium spike 2" ; }
echo "== first build"; a.app/$P keyone read forget read keytwo read; see
echo "== second build: read is refused, a new key is kept and read"; b.app/$P read keythree read; see
echo "== second build removes its own"; b.app/$P forget read; see
echo "== first keeps, second removes"; a.app/$P keyfour; b.app/$P forget read; a.app/$P read; see
echo "== value of what stays"; security dump-keychain -d 2>/dev/null >/dev/null & sleep 1; kill $! 2>/dev/null
