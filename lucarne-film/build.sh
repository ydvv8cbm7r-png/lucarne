#!/bin/bash
# Compile Lucarne.app dans build/
set -euo pipefail
cd "$(dirname "$0")"
APP=build/Lucarne.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
xcrun swiftc -O -swift-version 5 -Xfrontend -warn-long-expression-type-checking=500 -target "$(uname -m)-apple-macos14.0" \
  Sources/*.swift -o "$APP/Contents/MacOS/Lucarne"
cp Info.plist "$APP/Contents/Info.plist"
# macOS 26 et plus découpe lui-même l'icône ; avant, la forme arrondie est dans l'image.
ICON=Resources/AppIcon-classic.icns
if [ "$(sw_vers -productVersion | cut -d. -f1)" -ge 26 ]; then ICON=Resources/AppIcon.icns; fi
cp "$ICON" "$APP/Contents/Resources/AppIcon.icns"
# Pour le bouton « Mettre à jour » : le script, et la version dont l'app est compilée.
cp maj.sh "$APP/Contents/Resources/maj.sh"
git rev-parse HEAD > "$APP/Contents/Resources/commit.txt" 2>/dev/null || true
if [ -n "${LUCARNE_COMMIT:-}" ]; then echo "$LUCARNE_COMMIT" > "$APP/Contents/Resources/commit.txt"; fi
# Un dossier téléchargé porte des attributs qui font refuser la signature.
xattr -cr "$APP"
codesign --force --sign - "$APP"
echo "Compilé : $APP"
