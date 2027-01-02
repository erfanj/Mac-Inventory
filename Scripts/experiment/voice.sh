#!/bin/bash
# Temporary. Writes down what the app tells VoiceOver, and what VoiceOver says.
mkdir -p build/results; results="$PWD/build/results"
ditto -x -k build/app.zip build
swiftc -o build/voice Scripts/experiment/voice.swift || exit 1
defaults write com.apple.VoiceOver4/default SCREnableAppleScript -bool true
defaults write com.apple.VoiceOverTraining doNotShowSplashScreen -bool true
echo -n a | sudo tee /private/var/db/Accessibility/.VoiceOverAppleScriptEnabled > /dev/null
find /private/var/containers/Data/ProtectedSystem -name TCC.db 2> /dev/null > "$results/databases.txt"
sudo find /private/var/containers/Data/ProtectedSystem -name TCC.db 2> /dev/null >> "$results/databases.txt"
{ echo "/Library/Application Support/com.apple.TCC/TCC.db"; echo "$HOME/Library/Application Support/com.apple.TCC/TCC.db"; } >> "$results/databases.txt"
sort -u "$results/databases.txt" | while read -r database; do
  for client in /bin/bash /bin/zsh /usr/bin/osascript /opt/hca/hosted-compute-agent /usr/local/opt/runner/provisioner/provisioner; do
    for target in com.apple.VoiceOver com.apple.systemevents; do
      sudo sqlite3 "$database" "INSERT OR REPLACE INTO access (service, client, client_type, auth_value, auth_reason, auth_version, indirect_object_identifier_type, indirect_object_identifier, flags) VALUES ('kTCCServiceAppleEvents', '$client', 1, 2, 3, 1, 0, '$target', 0);" 2>&1 | head -2
    done
    sudo sqlite3 "$database" "INSERT OR REPLACE INTO access (service, client, client_type, auth_value, auth_reason, auth_version, indirect_object_identifier_type, indirect_object_identifier, flags) VALUES ('kTCCServiceAccessibility', '$client', 1, 2, 3, 1, 0, 'UNUSED', 0);" 2>&1 | head -2
  done
done
/System/Library/CoreServices/VoiceOver.app/Contents/MacOS/VoiceOverStarter > /dev/null 2>&1 &
sleep 6
ps ax -o comm | grep -i voiceover
echo "first phrase: $(perl -e 'alarm shift; exec @ARGV' 15 osascript -e 'tell application "VoiceOver" to return content of last phrase' 2>&1)"
build/voice io.github.erfanj.MacInventory.SelfTest > "$results/notifications.txt" 2>&1 &
observer=$!
(last=""; while sleep 0.2; do
  phrase="$(perl -e 'alarm shift; exec @ARGV' 5 osascript -e 'tell application "VoiceOver" to return content of last phrase' 2>&1)"
  [ "$phrase" = "$last" ] || { last="$phrase"; echo "$(date +%s | tail -c 4) $phrase"; }
done > "$results/phrases.txt") &
listener=$!
perl -e 'alarm shift; exec @ARGV' 120 open -n -W -a "$PWD/build/Mac Inventory.app" --args --self-test voice \
  --output "$results/voice.txt" -ApplePersistenceIgnoreState YES
kill $observer $listener
screencapture -x "$results/screen.png"
for file in voice notifications phrases; do echo "=== $file"; cat "$results/$file.txt"; done
