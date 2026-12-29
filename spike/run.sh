cd spike
make() { # name version rights
  A=$1.app/Contents; rm -rf $1.app; mkdir -p $A/MacOS; cp probe $A/MacOS/probe
  cat > $A/Info.plist <<P
<?xml version="1.0"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>me.folium.spike</string><key>CFBundleExecutable</key><string>probe</string><key>CFBundlePackageType</key><string>APPL</string><key>CFBundleVersion</key><string>$2</string></dict></plist>
P
  echo '<?xml version="1.0"?><plist version="1.0"><dict><key>com.apple.security.app-sandbox</key><true/>'$3'</dict></plist>' > r.plist
  codesign --force --sign - --entitlements r.plist $1.app; }
swiftc -O probe.swift -o probe
NET='<key>com.apple.security.network.client</key><true/>'
make a 1 "$NET"; make b 2 "$NET"; make c 3 ""
echo "== keychain, first build"; ./a.app/Contents/MacOS/probe add read update read
echo "== second build"; ./b.app/Contents/MacOS/probe read update read delete add read delete read
echo "== container"; find ~/Library/Containers/me.folium.spike -type f | head
echo "== authority"
openssl version
openssl req -x509 -newkey rsa:2048 -nodes -days 30 -keyout ca.key -out ca.pem -subj "/CN=Folium made up authority" 2>/dev/null
openssl req -newkey rsa:2048 -nodes -keyout leaf.key -out leaf.csr -subj "/CN=api.maptiler.com" 2>/dev/null
printf 'subjectAltName=DNS:api.maptiler.com\nextendedKeyUsage=serverAuth\nbasicConstraints=CA:FALSE\n' > ext
openssl x509 -req -in leaf.csr -CA ca.pem -CAkey ca.key -CAcreateserial -days 30 -sha256 -extfile ext -out leaf.pem 2>&1
sudo security authorizationdb write com.apple.trust-settings.admin allow; echo "authdb $?"
( sudo security add-trusted-cert -d -r trustRoot -k /Library/Keychains/System.keychain ca.pem; echo "trust $?" ) & p=$!; sleep 15; kill $p 2>/dev/null; echo waited
printf '127.0.0.1 api.maptiler.com\n::1 api.maptiler.com\n' | sudo tee -a /etc/hosts
sudo python3 -u server.py > server.txt 2>&1 & sleep 3
U='https://api.maptiler.com/spike?key=madeupkey1'
echo "== with the right"; ./a.app/Contents/MacOS/probe "$U"
echo "== without it"; ./c.app/Contents/MacOS/probe "$U"
sleep 1; echo "== server"; cat server.txt
echo "== container"; find ~/Library/Containers/me.folium.spike -type f; echo "find $?"; grep -rl madeupkey1 ~/Library/Containers/me.folium.spike; echo "grep $?"
