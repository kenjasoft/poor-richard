#!/bin/bash
# Installs or updates the app and its root daemon. The app contains this script. `make install` and the window of a downloaded app run it.
# Usage: sudo "Poor Richard.app/Contents/Resources/Install/install.sh" UID
#
# Test copy: the same script in the DEBUG app, with UID --test [daemon arguments]
# It uses other names and another folder, so it does not touch the real installation.
set -euo pipefail
PARTS=$(cd "$(dirname "$0")" && pwd)
SOURCE=$(cd "$PARTS/../../.." && pwd)
[ "$(id -u)" = 0 ] || { echo "Run: make install"; exit 1; }
MANAGED=${1:-}
[[ "$MANAGED" =~ ^[0-9]+$ ]] && [ "$MANAGED" -ge 500 ] || { echo "Run: make install (as the user who uses the app, without sudo)"; exit 1; }
shift

ID=com.kenjasoft.poorrichard
FOLDER="/Library/Application Support/PoorRichard"
IS_TEST=no
if [ "${1:-}" = --test ]; then
  shift
  IS_TEST=yes
  ID=com.kenjasoft.poorrichard.test
  FOLDER="/Library/Application Support/PoorRichardTest"
fi
DAEMON="/Library/LaunchDaemons/$ID.daemon.plist"
for part in "$SOURCE/Contents/MacOS/PoorRichard" "$PARTS/poorrichardd" "$PARTS/uninstall.sh" "$PARTS/agent.plist" "$PARTS/daemon.plist"; do
  [ -f "$part" ] || { echo "The app is not complete: $part"; exit 1; }
done
# macOS connects a privacy permission to this identity. It stays the same for each local build, but each downloaded version has a new one.
identity() { codesign -d -r- "$1" 2>/dev/null | sed -n 's/.*designated => //p'; }
OLD=$(identity "$FOLDER/Poor Richard.app" || true)

# Stop the old version. The state stays.
launchctl bootout "system/$ID.daemon" 2>/dev/null || true
launchctl bootout "gui/$MANAGED/$ID.agent" 2>/dev/null || true

install -d -o root -g wheel -m 755 "$FOLDER"
install -d -o root -g wheel -m 700 "$FOLDER/state"
rm -rf "$FOLDER/Poor Richard.app"
ditto "$SOURCE" "$FOLDER/Poor Richard.app"
# macOS keeps the old icon in its cache until the date of the app changes.
touch "$FOLDER/Poor Richard.app"
# The user approved the download and entered the password. With this flag, macOS would stop the daemon and ask again.
xattr -dr com.apple.quarantine "$FOLDER/Poor Richard.app"
PARTS="$FOLDER/Poor Richard.app/Contents/Resources/Install"
chown -R root:wheel "$FOLDER/Poor Richard.app"
chmod -R u+rwX,go+rX,go-w "$FOLDER/Poor Richard.app"
install -o root -g wheel -m 755 "$PARTS/poorrichardd" "$PARTS/uninstall.sh" "$FOLDER/"
if [ -n "$OLD" ] && [ "$OLD" != "$(identity "$FOLDER/Poor Richard.app")" ]; then
  # The switch in System Settings would stay on without an effect. After this, the app can ask again.
  launchctl asuser "$MANAGED" sudo -u "#$MANAGED" tccutil reset Accessibility "$(defaults read "$FOLDER/Poor Richard.app/Contents/Info" CFBundleIdentifier)" >/dev/null 2>&1 || true
fi

fill() { sed -e "s|@ID@|$ID|g" -e "s|@FOLDER@|$FOLDER|g" -e "s|@USER@|$MANAGED|g" "$1" > "$2"; }
fill "$PARTS/agent.plist" "$FOLDER/agent.plist"
fill "$PARTS/daemon.plist" "$DAEMON"
if [ "$IS_TEST" = yes ]; then
  add() { # $1 = plist, other arguments = program arguments
    local plist=$1 value; shift
    for value in "$@"; do /usr/libexec/PlistBuddy -c "Add :ProgramArguments: string $value" "$plist"; done
  }
  add "$DAEMON" --folder "$FOLDER" --service "$ID.daemon" --agent "$ID.agent" --plist "$DAEMON" "$@"
  add "$FOLDER/agent.plist" --service "$ID.daemon" --privileged --folder "/private/tmp/PoorRichardTest-$MANAGED"
fi
chown root:wheel "$FOLDER/agent.plist" "$DAEMON"
chmod 644 "$FOLDER/agent.plist" "$DAEMON"

# launchd needs a moment to remove the old version.
for _ in 1 2 3 4 5; do
  launchctl bootstrap system "$DAEMON" 2>/dev/null && break
  sleep 1
done
launchctl print "system/$ID.daemon" >/dev/null 2>&1 || { echo "launchd did not start the daemon."; exit 1; }

# The daemon starts the app if the user is logged in.
for _ in $(seq 1 15); do
  if launchctl print "gui/$MANAGED/$ID.agent" 2>/dev/null | grep -q 'state = running'; then
    echo "Poor Richard is installed. Look for the moon in the menu bar."
    exit 0
  fi
  sleep 1
done
if [ "$(stat -f %u /dev/console)" = "$MANAGED" ]; then echo "The app did not start. Look for a message of macOS about Poor Richard, and try again."; exit 1; fi
echo "Poor Richard is installed. It starts when the user logs in."
