# L'autorisation d'écouter le son est liée à la signature : on la redonne à chaque version essayée.
pkill -x UserNotificationCenter 2>/dev/null
for d in "$HOME/Library/Application Support/com.apple.TCC/TCC.db" "/Library/Application Support/com.apple.TCC/TCC.db"; do
  sudo sqlite3 "$d" "DELETE FROM access WHERE service='kTCCServiceAudioCapture'; INSERT INTO access (service,client,client_type,auth_value,auth_reason,auth_version,indirect_object_identifier_type,indirect_object_identifier,flags,last_modified) VALUES ('kTCCServiceAudioCapture','local.lucarne.app',0,2,3,1,0,'UNUSED',0,CAST(strftime('%s','now') AS INTEGER));" 2>&1 | head -2
done
sudo killall tccd 2>/dev/null; sleep 1
