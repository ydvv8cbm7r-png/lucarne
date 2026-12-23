#!/bin/bash
# Compile Lucarne sur ce Mac puis l'installe dans Applications.
set -euo pipefail
cd "$(dirname "$0")"
if [ "$(uname)" != "Darwin" ]; then echo "Ce script est prévu pour macOS."; exit 1; fi
if [ "$(sw_vers -productVersion | cut -d. -f1)" -lt 14 ]; then
  echo "Il faut macOS 14 ou plus récent."; exit 1
fi
if ! xcode-select -p >/dev/null 2>&1; then
  echo "Il manque les outils Apple. Lance : xcode-select --install"
  echo "Puis relance ce script une fois l'installation finie."
  exit 1
fi
# La mise à jour depuis l'app a déjà compilé.
if [ "${1:-}" != "--deja-compile" ]; then bash build.sh; fi
DEST=/Applications
if [ ! -w "$DEST" ]; then DEST="$HOME/Applications"; mkdir -p "$DEST"; fi
# -a est indispensable : le bouton « Mettre à jour » lance ce script depuis l'app, et
# sans lui pkill et pgrep ignorent les programmes dont ils descendent.
pkill -a -x Lucarne 2>/dev/null || true
# Attend la fermeture de l'ancienne version avant d'ouvrir la nouvelle.
for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -a -x Lucarne >/dev/null || break; sleep 0.3; done
rm -rf "$DEST/Lucarne.app"
cp -R build/Lucarne.app "$DEST/"
touch "$DEST/Lucarne.app"  # pour que le Finder relise l'icône
# Après une recompilation, les anciennes autorisations de Lucarne ne valent plus.
# On les efface (Lucarne uniquement) pour que macOS les redemande proprement.
# L'app doit être en place, sinon macOS ne la retrouve pas et n'efface rien.
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
"$LSREGISTER" -f "$DEST/Lucarne.app" >/dev/null 2>&1 || true
for service in Accessibility Camera Calendar AppleEvents AudioCapture; do
  if ! tccutil reset "$service" local.lucarne.app >/dev/null 2>&1; then
    echo "Attention : l'ancienne autorisation « $service » n'a pas pu être effacée."
  fi
done
open "$DEST/Lucarne.app"
VERSION="$(plutil -extract CFBundleShortVersionString raw -o - Info.plist)"
echo "Lucarne $VERSION installée dans $DEST. Passe la souris sur l'encoche pour l'ouvrir."
echo "Les réglages s'ouvrent depuis le Dock ou l'icône dans la barre des menus."
