#!/bin/bash
# Les réglages s'affichent-ils par-dessus une app en vrai plein écran, comme Safari ?
# Par l'icône de la barre des menus, puis par la roue dentée de l'encoche.
set -e
[ -x outils ] || xcrun swiftc -swift-version 5 .github/essai/outils.swift -o outils
mkdir -p Natif.app/Contents/MacOS "$RUNNER_TEMP/apercus"
cp outils Natif.app/Contents/MacOS/Natif
printf '%s' '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleExecutable</key><string>Natif</string><key>CFBundleIdentifier</key><string>local.lucarne.essai.natif</string><key>CFBundlePackageType</key><string>APPL</string></dict></plist>' > Natif.app/Contents/Info.plist
codesign --force --sign - Natif.app
journal="$RUNNER_TEMP/journal-plein.txt"; : > "$journal"
defaults write local.lucarne.app noSound -bool true
open -n Natif.app --args natif 110
sleep 8
LUCARNE_REGLAGES=1 LUCARNE_JOURNAL="$journal" build/Lucarne.app/Contents/MacOS/Lucarne > plein.log 2>&1 & pid=$!
for _ in $(seq 1 150); do grep -q "par l'icône" "$journal" && break; sleep 0.5; done
screencapture -x "$RUNNER_TEMP/apercus/8-reglages-icone.png"
for _ in $(seq 1 40); do grep -q "par l'encoche" "$journal" && break; sleep 0.5; done
screencapture -x "$RUNNER_TEMP/apercus/9-reglages-encoche.png"
kill $pid || true; pkill -x Natif || true
cat "$journal"
if grep -q "plein écran de macOS : non" "$journal"; then
  echo "::warning::Cette machine ne passe pas en plein écran : non essayé."; exit 0
fi
for voie in "par l'icône" "par l'encoche"; do
  grep -q "réglages $voie : visibles" "$journal" || { echo "::error::Réglages $voie invisibles en plein écran."; exit 1; }
done
echo "::notice::Réglages visibles par-dessus une app en vrai plein écran, par l'icône et par l'encoche."
sleep 3
