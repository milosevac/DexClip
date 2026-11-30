#!/bin/bash
# Compila DexClip.app senza bisogno di un progetto Xcode.
# Richiede gli Xcode Command Line Tools: xcode-select --install
set -e
cd "$(dirname "$0")"
APP="DexClip.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
swiftc -O -swift-version 5 main.swift -o "$APP/Contents/MacOS/DexClip" -framework Cocoa -framework ApplicationServices -framework ServiceManagement
# Icona dell'app (da icon.png)
mkdir -p "$APP/Contents/Resources"
if [ -f icon.png ]; then
  ICONSET="$(mktemp -d)/DexClip.iconset"
  mkdir -p "$ICONSET"
  for sz in 16 32 128 256 512; do
    sips -z $sz $sz icon.png --out "$ICONSET/icon_${sz}x${sz}.png" >/dev/null
    sips -z $((sz*2)) $((sz*2)) icon.png --out "$ICONSET/icon_${sz}x${sz}@2x.png" >/dev/null
  done
  iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/DexClip.icns"
fi
cat > "$APP/Contents/Info.plist" << 'PL'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>DexClip</string>
<key>CFBundleIdentifier</key><string>com.dexclip.app</string>
<key>CFBundleIconFile</key><string>DexClip</string>
<key>CFBundleExecutable</key><string>DexClip</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>11.0</string>
<key>LSUIElement</key><true/>
</dict></plist>
PL
# Firma con il certificato locale (creato da setup_signing.sh): identità stabile,
# così macOS non chiede di nuovo il permesso dopo riavvii o ricompilazioni.
IDENTITY="DexClip Local Signing"
if security find-identity -v -p codesigning | grep -q "$IDENTITY"; then
  codesign --force --sign "$IDENTITY" --identifier com.dexclip.app "$APP"
  echo "Firmata con il certificato locale."
else
  echo "ATTENZIONE: certificato non trovato. Esegui prima ./setup_signing.sh"
  echo "Senza, macOS potrebbe richiedere di nuovo il permesso Accessibilità."
  codesign --force --sign - --identifier com.dexclip.app "$APP"
fi
echo "Fatto. Avvia con: open $APP"
