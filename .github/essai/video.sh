#!/bin/bash
# Pendant une vidéo en plein écran, la fenêtre de Lucarne s'en va ; elle revient quand la souris monte à l'encoche.
# Avec une vraie souris (simulée) dans un vrai plein écran, et une encoche pour de faux.
set -e
[ -x outils ] || xcrun swiftc -swift-version 5 .github/essai/outils.swift -o outils
[ -d Natif.app ] || { echo "::error::Lancer plein-ecran.sh d'abord."; exit 1; }
journal="$RUNNER_TEMP/journal-video.txt"; : > "$journal"
compter() { grep -c "^$1\$" "$journal" || true; }
attendre() {   # attendre TEXTE FOIS SECONDES
  for _ in $(seq 1 $(( $3 * 2 ))); do [ "$(compter "$1")" -ge "$2" ] && return 0; sleep 0.5; done
  echo "Attendu $2 fois « $1 ». Journal : $(tr '\n' ' ' < "$journal")"; return 1
}
defaults write local.lucarne.app noSound -bool true
./outils souris 300 500
LUCARNE_ENCOCHE=1 LUCARNE_JOURNAL="$journal" build/Lucarne.app/Contents/MacOS/Lucarne > video.log 2>&1 & pid=$!
attendre "suivi du plein écran démarré" 1 20; sleep 2
open -n Natif.app --args natif 80
fin() { kill $pid 2>/dev/null || true; pkill -x caffeinate || true; pkill -x Natif || true; cat "$journal"; }
if ! attendre "plein écran : oui" 1 45; then fin; echo "::warning::Cette machine ne passe pas en plein écran : non essayé."; exit 0; fi
sleep 4
# Certaines machines de test gardent déjà leur écran allumé : on ne peut alors pas essayer « sans vidéo ».
pmset -g assertions | head -12 || true
tenu=$(pmset -g assertions | awk '$1=="PreventUserIdleDisplaySleep"{print $2; exit}')
if [ "${tenu:-0}" = 0 ]; then
  [ "$(compter "fenêtre écartée")" = 0 ] || { fin; echo "::error::La fenêtre part alors qu'aucune vidéo ne passe."; exit 1; }
fi
caffeinate -d & # ce que fait un lecteur pendant une vidéo : l'écran ne doit pas s'éteindre
attendre "fenêtre écartée" 1 15 || { fin; echo "::error::La fenêtre reste par-dessus la vidéo."; exit 1; }
screencapture -x "$RUNNER_TEMP/apercus/70-video.png"
milieu=$(( $(./outils largeur) / 2 ))
./outils souris $(( milieu - 40 )) 60; sleep 0.3; ./outils souris $milieu 20; sleep 0.2; ./outils souris $(( milieu + 6 )) 10
attendre "fenêtre revenue" 1 8 || { fin; echo "::error::La souris monte à l'encoche et rien ne revient."; exit 1; }
attendre "encoche ouverte" 1 8 || { fin; echo "::error::L'encoche ne s'ouvre plus en plein écran."; exit 1; }
sleep 1; screencapture -x "$RUNNER_TEMP/apercus/71-video-encoche.png"
./outils souris 300 500
attendre "fenêtre écartée" 2 15 || { fin; echo "::error::Elle ne repart pas."; exit 1; }
pkill -x caffeinate
if [ "${tenu:-0}" = 0 ]; then
  attendre "fenêtre revenue" 2 10 || { fin; echo "::error::Vidéo finie, elle ne revient pas."; exit 1; }
fi
fin
echo "::notice::Vidéo en plein écran : la fenêtre s'en va, revient sous la souris, l'encoche s'ouvre (écran déjà tenu allumé : ${tenu:-0})."
