#!/bin/bash
# Lance l'essai automatique de build/Lucarne.app ; s'il se fige, dit où.
set -e
mkdir -p "$RUNNER_TEMP/apercus"
# Avec « Réduire les animations », le halo et les élans ne se montreraient pas.
defaults write com.apple.universalaccess reduceMotion -bool false || true
LUCARNE_SELFTEST=1 LUCARNE_APERCUS="$RUNNER_TEMP/apercus" \
  build/Lucarne.app/Contents/MacOS/Lucarne > essai.log 2>&1 & pid=$!
for _ in $(seq 1 300); do kill -0 $pid 2>/dev/null || break; sleep 0.5; done
if kill -0 $pid 2>/dev/null; then
  # Où l'application est-elle coincée ? La pile du fil principal le dit.
  sample $pid 2 -file pile.txt >/dev/null 2>&1 || true
  kill $pid
  cat essai.log
  sed -n '/^Call graph:/,/^Total number in stack/p' pile.txt | head -120
  exit 1
fi
code=0; wait $pid || code=$?
cat essai.log
exit $code
