#!/bin/bash
# Installs or updates the app and its root daemon. `make install` builds everything first and then runs this script.
# Usage: sudo scripts/install.sh UID
#
# Test copy: sudo scripts/install.sh UID --test [daemon arguments]
# It uses the DEBUG build, other names, and another folder, so it does not touch the real installation.
set -euo pipefail
cd "$(dirname "$0")/.."
[ "$(id -u)" = 0 ] || { echo "Run: make install"; exit 1; }
MANAGED=${1:-}
[[ "$MANAGED" =~ ^[0-9]+$ ]] && [ "$MANAGED" -ge 500 ] || { echo "Run: make install (as the user who uses the app, without sudo)"; exit 1; }
shift

ID=com.kenjasoft.poorrichard
FOLDER="/Library/Application Support/PoorRichard"
BUILD=build/release
IS_TEST=no
if [ "${1:-}" = --test ]; then
  shift
  IS_TEST=yes
  ID=com.kenjasoft.poorrichard.test
  FOLDER="/Library/Application Support/PoorRichardTest"
  BUILD=build/debug
fi
DAEMON="/Library/LaunchDaemons/$ID.daemon.plist"
for part in "Poor Richard.app" poorrichardd; do
  [ -e "$BUILD/$part" ] || { echo "The build is not complete: $BUILD/$part"; exit 1; }
done

# Stop the old version. The state stays.
launchctl bootout "system/$ID.daemon" 2>/dev/null || true
launchctl bootout "gui/$MANAGED/$ID.agent" 2>/dev/null || true

install -d -o root -g wheel -m 755 "$FOLDER"
install -d -o root -g wheel -m 700 "$FOLDER/state"
rm -rf "$FOLDER/Poor Richard.app"
ditto "$BUILD/Poor Richard.app" "$FOLDER/Poor Richard.app"
chown -R root:wheel "$FOLDER/Poor Richard.app"
chmod -R u+rwX,go+rX,go-w "$FOLDER/Poor Richard.app"
install -o root -g wheel -m 755 "$BUILD/poorrichardd" scripts/uninstall.sh "$FOLDER/"

fill() { sed -e "s|@ID@|$ID|g" -e "s|@FOLDER@|$FOLDER|g" -e "s|@USER@|$MANAGED|g" "$1" > "$2"; }
fill App/agent.plist "$FOLDER/agent.plist"
fill App/daemon.plist "$DAEMON"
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
echo "Poor Richard is installed. It starts when the user logs in."
