#!/bin/bash
# Compile Lucarne.app dans build/
set -euo pipefail
cd "$(dirname "$0")"
APP=build/Lucarne.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
xcrun swiftc -O -swift-version 5 -target "$(uname -m)-apple-macos14.0" \
  Sources/*.swift -o "$APP/Contents/MacOS/Lucarne"
cp Info.plist "$APP/Contents/Info.plist"
# macOS 26 et plus découpe lui-même l'icône ; avant, la forme arrondie est dans l'image.
ICON=Resources/AppIcon-classic.icns
if [ "$(sw_vers -productVersion | cut -d. -f1)" -ge 26 ]; then ICON=Resources/AppIcon.icns; fi
cp "$ICON" "$APP/Contents/Resources/AppIcon.icns"
# Un dossier téléchargé porte des attributs qui font refuser la signature.
xattr -cr "$APP"
codesign --force --sign - "$APP"
echo "Compilé : $APP"
