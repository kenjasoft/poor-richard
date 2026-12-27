#!/bin/bash
# Development only: tests the parts of the daemon that need root. It takes about 7 minutes and needs a person.
# Usage: scripts/test-daemon.sh (without sudo; it asks for the password)
#        scripts/test-daemon.sh --prepare-uninstall (one minute: only the test copy for the test of its Uninstall button)
# It uses a DEBUG test copy with other names. The release app is only installed and removed again.
set -u
cd "$(dirname "$0")/.." || exit 1
LOG=build/test-daemon.log
ID=com.kenjasoft.poorrichard.test
FOLDER="/Library/Application Support/PoorRichardTest"
INSTALL="Poor Richard.app/Contents/Resources/Install/install.sh"; DEBUG_INSTALL="build/debug/$INSTALL"

if [ "${1:-}" != --root ]; then
  [ "$(id -u)" != 0 ] || { echo "Run this script without sudo."; exit 1; }
  [ ! -e /Library/LaunchDaemons/com.kenjasoft.poorrichard.daemon.plist ] || { echo "Poor Richard is already installed. This test would remove it."; exit 1; }
  if [ "${1:-}" != --prepare-uninstall ]; then
  echo "This test covers the screen, changes the clock for 5 seconds, and lets the Mac sleep two times."
  echo "Save your work. Quit apps that delay sleep, for example LINE."
  fi
  read -r -p "Press Return to build and start. " _
  make app app-release > build/test-build.log 2>&1 || { tail -5 build/test-build.log; exit 1; }
  exec sudo "$PWD/scripts/test-daemon.sh" --root "$(id -u)" "${1:-}"
fi

[ "$(id -u)" = 0 ] || exit 1
U=$2; UNAME=$(id -un "$U")
: > "$LOG"; chown "$U" "$LOG"
say() { echo "$*" | tee -a "$LOG"; }
asuser() { launchctl asuser "$U" sudo -u "$UNAME" "$@"; }
pid() { launchctl print "$1" 2>/dev/null | sed -n 's/^[[:space:]]*pid = //p' | head -1; }
py() { /usr/bin/python3 -I -c "$@"; }
app() { pid "gui/$U/$ID.agent"; }
back() { # $1 = old process, $2 = text
  local i p=""
  for i in $(seq 1 120); do p=$(app); [ -n "$p" ] && [ "$p" != "$1" ] && break; p=""; sleep 0.1; done
  say "$2: $([ -n "$p" ] && echo "PASS, back after about $((i / 10)) s" || echo "FAIL, not back")"
}
state() {
  py '
import json, sys
try: s = json.load(open(sys.argv[1]))
except OSError as error: print("no state:", error); sys.exit()
n = (s["nights"] or [{}])[-1]
print(sys.argv[2] + ": settled", n.get("isSettled"), "| check-in", "checkIn" in n, "| tamper", [e["kind"] for e in n.get("tamperEvents", [])], "| power", [e["kind"] for e in n.get("powerEvents", [])], "| log", [e["kind"] for e in s["powerLog"]])
' "$FOLDER/state/state.json" "$1" | tee -a "$LOG"
}
copy() { # Installs a new test copy. $1 = start of the fake clock, $2 = speed, $3 = "wall" to follow the real wall clock
  local values
  launchctl bootout "system/$ID.daemon" 2>/dev/null
  rm -rf "/Library/Application Support/PoorRichardTest/state"
  # The name of the clock is different in Python, but the value is the same.
  values=$(py 'import time; print(time.clock_gettime(time.CLOCK_MONOTONIC_RAW), time.time())')
  if [ $# = 0 ]; then "$DEBUG_INSTALL" "$U" --test --skip-setup > /dev/null
  elif [ "${3:-}" = wall ]; then "$DEBUG_INSTALL" "$U" --test --skip-setup --start "$1" --speed "$2" --base "${values% *}" --wall "${values#* }" > /dev/null
  else "$DEBUG_INSTALL" "$U" --test --skip-setup --start "$1" --speed "$2" --base "${values% *}" > /dev/null; fi
}
reboot_mac() { # Simulates a restart of the Mac: launchd stops and starts everything, and the DEBUG clock reports a new boot.
  local old; old=$(app)
  launchctl bootout "system/$ID.daemon"; launchctl bootout "gui/$U/$ID.agent" 2>/dev/null; sleep 4
  say "stopped: $([ -z "$(app)$(pid "system/$ID.daemon")" ] && echo PASS || echo FAIL)"
  py 'import time; print(time.clock_gettime(time.CLOCK_MONOTONIC_RAW))' > "$FOLDER/boot"
  launchctl bootstrap system "/Library/LaunchDaemons/$ID.daemon.plist"
  back "$old" "$1"
}
OFFSET=$(py 'import time; print(repr(time.time() - time.clock_gettime(time.CLOCK_MONOTONIC_RAW)))')
CLOCK=0; ZONE=$(readlink /etc/localtime | sed 's/.*zoneinfo\///'); ZONE_CHANGED=no
set_clock() { py 'import time, sys; time.clock_settime(time.CLOCK_REALTIME, time.clock_gettime(time.CLOCK_MONOTONIC_RAW) + float(sys.argv[1]) + float(sys.argv[2]))' "$OFFSET" "$1"; }
KEEP=no
cleanup() {
  trap - EXIT INT TERM
  [ $CLOCK = 0 ] || set_clock 0
  [ $ZONE_CHANGED = no ] || systemsetup -settimezone "$ZONE" > /dev/null 2>&1
  rm -f /tmp/poorrichard-unlock
  if [ $KEEP = no ]; then scripts/uninstall.sh --test --approved > /dev/null 2>&1; fi
}
trap cleanup EXIT; trap 'exit 130' INT TERM

if [ "${3:-}" = --prepare-uninstall ]; then
  copy 2026-11-01T10:00:00 1; sleep 2
  say "test copy: $([ -n "$(app)" ] && echo PASS || echo FAIL)"; KEEP=yes
  exit 0
fi

say "== 1. release app: install and remove"
KEEP_SIGNING=$(mktemp -d); HOME_FOLDER=$(eval echo "~$UNAME"); DATA="$HOME_FOLDER/Library/Application Support/PoorRichard"
[ -d "$DATA" ] && ditto "$DATA" "$KEEP_SIGNING/data"
say "$("build/release/$INSTALL" "$U" 2>&1)"; sleep 4
say "daemon: $([ -n "$(pid system/com.kenjasoft.poorrichard.daemon)" ] && echo PASS || echo FAIL), app: $([ -n "$(pid "gui/$U/com.kenjasoft.poorrichard.agent")" ] && echo PASS || echo FAIL)"
say "connected: $(/usr/bin/log show --last 15s --style compact --predicate 'subsystem == "com.kenjasoft.poorrichard" AND eventMessage == "the app is connected"' 2>/dev/null | grep -c connected)"
say "$(scripts/uninstall.sh 2>&1)"
say "files left: $(ls -d /Library/LaunchDaemons/com.kenjasoft.poorrichard.daemon.plist "/Library/Application Support/PoorRichard" "$DATA" 2>/dev/null | wc -l | tr -d ' ')"
# Keep the signing certificate and the notes of the developer.
[ -d "$KEEP_SIGNING/data" ] && { ditto "$KEEP_SIGNING/data" "$DATA"; chown -R "$U" "$DATA"; }
rm -rf "$KEEP_SIGNING"

say "== 2. protection during a lock"
copy 2026-11-01T21:29:58 1 wall; sleep 6
say "app: $([ -n "$(app)" ] && echo PASS || echo FAIL)"
for action in "echo x >> '$FOLDER/state/state.json'" "cat '$FOLDER/state/state.json'" "rm -f '$FOLDER/agent.plist'" "launchctl bootout system/$ID.daemon" "kill -9 $(pid system/$ID.daemon)"; do
  if asuser /bin/sh -c "$action" > /dev/null 2>&1; then say "FAIL, the user can: $action"; else say "PASS, the user cannot: $action"; fi
done
P=$(app); asuser kill -9 "$P"; back "$P" "kill the app"; sleep 2
P=$(app); asuser launchctl bootout "gui/$U/$ID.agent"; back "$P" "unload the agent"; sleep 2
P=$(app); asuser launchctl disable "gui/$U/$ID.agent"; asuser launchctl bootout "gui/$U/$ID.agent"; back "$P" "disable and unload the agent"; sleep 2
say "uninstall during the lock: $(scripts/uninstall.sh --test > /dev/null 2>&1 && echo "FAIL, allowed" || echo "PASS, refused")"
T=$(mktemp -d /private/tmp/poorrichard-changed.XXXXXX); ditto "$FOLDER/Poor Richard.app" "$T/P.app"; plutil -replace CFBundleVersion -string 999 "$T/P.app/Contents/Info.plist"
codesign -f -s - "$T/P.app" 2>/dev/null; mkdir "$T/data"; chown -R "$U" "$T"
asuser "$T/P.app/Contents/MacOS/PoorRichard" --service $ID.daemon --privileged --folder "$T/data" > /dev/null 2>&1 & sleep 4
pkill -f "$T/P.app"; N=$(/usr/bin/log show --last 5s --info --style compact --predicate 'subsystem == "com.kenjasoft.poorrichard" AND eventMessage BEGINSWITH "no answer"' 2>/dev/null | grep -c "no answer")
say "changed app: $([ "$N" -gt 0 ] && echo "PASS, refused $N times" || echo FAIL)"; rm -rf "$T"
state "before the clock change"
CLOCK=120; set_clock 120; sleep 5; set_clock 0; CLOCK=0; sleep 2
state "PASS if tamper has one or two clockChanged and settled is False"
# With the automatic time zone, the daemon accepts the new zone. The times of an open night do not change.
ZONE_CHANGED=yes; systemsetup -settimezone Pacific/Honolulu > /dev/null 2>&1; sleep 3; systemsetup -settimezone "$ZONE" > /dev/null 2>&1; ZONE_CHANGED=no; sleep 2
/usr/bin/log show --last 40s --style compact --predicate 'subsystem == "com.kenjasoft.poorrichard" AND category == "daemon" AND (eventMessage CONTAINS "zone" OR eventMessage CONTAINS "clock")' 2>/dev/null | sed 's/.*daemon\] //' | tail -n +2 | tee -a "$LOG"

reboot_mac "simulated restart during the lock"; sleep 4
state "PASS if settled is False and power has shutdown and unattendedWake"
scripts/uninstall.sh --test --approved > /dev/null 2>&1 # The lock must not cover the next question.

say "== 3. sleep"
echo; echo "SLEEP 1: do NOT touch the Mac for 80 seconds after the screen goes dark. Then press a key and log in."
read -r -p "Press Return to start. " _
copy 2026-11-01T17:00:00 720; sleep 1; pmset sleepnow > /dev/null
for _ in $(seq 1 60); do sleep 2; grep -q '"isSettled" : true' "$FOLDER/state/state.json" && break; done
state "away night: PASS if settled is True, check-in False, and power has no userWake"
echo; echo "SLEEP 2: wait until the screen is dark for 20 seconds, then press a key and log in."
echo "The lock screen of Poor Richard then stays for less than one minute."
read -r -p "Press Return to start. " _
copy 2026-11-01T17:00:00 720; sleep 1; pmset sleepnow > /dev/null
for _ in $(seq 1 60); do sleep 2; grep -q '"isSettled" : true' "$FOLDER/state/state.json" && break; done
state "wake at night: PASS if settled is True, check-in False, and power has a userWake"

say "== 4. display fallback"
echo "The screen goes dark two or three times. Do not touch the Mac for 30 seconds."
copy 2026-11-01T21:29:58 1; sleep 5
mv "$FOLDER/Poor Richard.app" "$FOLDER/away.app"; kill -9 "$(app)"; sleep 20
N=$(/usr/bin/log show --last 22s --style compact --predicate 'subsystem == "com.kenjasoft.poorrichard" AND eventMessage BEGINSWITH "the lock does not show"' 2>/dev/null | grep -c "does not show")
say "fallback: $([ "$N" -gt 0 ] && echo "PASS, $N times" || echo FAIL), display off: $(pmset -g log | grep -E 'Display is turned (on|off)' | tail -2 | sed 's/.*Display is turned/turned/' | tr -s ' \t\n' ' ')"
state "PASS if tamper has filesDeleted"
rm -rf "/Library/Application Support/PoorRichardTest/away.app"

say "== 5. simulated restart in the day"
copy 2026-11-01T10:00:00 1; KEEP=yes; sleep 3; caffeinate -u -t 1
reboot_mac "simulated restart in the day"
read -r -p "Press Return to finish. " _ # This is the first real input after the restart.
sleep 3
state "PASS if log has shutdown, unattendedWake, and userWake"
echo; echo "Done. The results are in $LOG"
echo "The test copy stays (a moon in the menu bar) for the test of its Uninstall button. Its clock starts at 10:00, so it does not lock the Mac tonight."
