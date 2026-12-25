#!/bin/bash
# Mise à jour lancée depuis Lucarne. $1 : dépôt ; $2 : commit déjà installé.
# Les lignes « ETAPE … », « AJOUR » et « ECHEC … » sont affichées par l'app.
set -uo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin GIT_TERMINAL_PROMPT=0
depot="$1"
installe="${2:-}"
echec() { echo "ECHEC $1"; exit 1; }

echo "ETAPE Recherche de la dernière version…"
xcode-select -p >/dev/null 2>&1 || echec "Les outils Apple manquent. Dans le Terminal : xcode-select --install"
dernier="$(git ls-remote "$depot" HEAD | cut -f1)"
[ -n "$dernier" ] || echec "Impossible de joindre GitHub. Vérifie la connexion."
if [ "$dernier" = "$installe" ]; then echo "AJOUR"; exit 0; fi

dossier="$(mktemp -d)" || echec "Pas de dossier temporaire."
trap 'rm -rf "$dossier"' EXIT
echo "ETAPE Téléchargement…"
git clone --quiet --depth 1 "$depot" "$dossier/source" || echec "Le téléchargement a échoué."
echo "ETAPE Compilation (une à deux minutes)…"
bash "$dossier/source/build.sh" || echec "La compilation a échoué."
echo "ETAPE Installation, puis Lucarne redémarre…"
defaults write local.lucarne.app justUpdated -float "$(date +%s)"
bash "$dossier/source/install.sh" --deja-compile || echec "L'installation a échoué."
