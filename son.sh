# Installe une sortie audio virtuelle, autorise l'écoute et lance le lecteur.
brew install --cask blackhole-2ch 2>&1 | tail -1; sudo killall -9 coreaudiod; sleep 4
system_profiler SPAudioDataType | grep -E "^ {8}[A-Za-z]|Default Output" | head -4
for d in "$HOME/Library/Application Support/com.apple.TCC/TCC.db" "/Library/Application Support/com.apple.TCC/TCC.db"; do for c in local.lucarne.app local.essai.ecoute; do
  sudo sqlite3 "$d" "INSERT OR REPLACE INTO access (service,client,client_type,auth_value,auth_reason,auth_version,indirect_object_identifier_type,indirect_object_identifier,flags,last_modified) VALUES ('kTCCServiceAudioCapture','$c',0,2,3,1,0,'UNUSED',0,CAST(strftime('%s','now') AS INTEGER));" 2>&1 | head -2
done; done
paquet() { mkdir -p $1.app/Contents/MacOS; cp $2 $1.app/Contents/MacOS/$1; printf '%s' "<?xml version=\"1.0\" encoding=\"UTF-8\"?><plist version=\"1.0\"><dict><key>CFBundleExecutable</key><string>$1</string><key>CFBundleIdentifier</key><string>$3</string><key>CFBundlePackageType</key><string>APPL</string><key>LSUIElement</key><true/><key>NSAudioCaptureUsageDescription</key><string>essai</string></dict></plist>" > $1.app/Contents/Info.plist; codesign --force --sign - $1.app 2>/dev/null; }
swiftc -O joueur.swift -o joueur 2>&1 | grep error; swiftc -O ecoute.swift -o ecoute 2>&1 | grep error
paquet Joueur joueur com.apple.Music.essai; paquet Ecoute ecoute local.essai.ecoute
open -n -g -o joueur.log Joueur.app; sleep 3; cat joueur.log
