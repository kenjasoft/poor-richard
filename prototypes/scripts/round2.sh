#!/bin/bash
# Phase 0, second round: only the items that round 1 did not answer. No root.
set -u
cd "$(dirname "$0")/.." || exit 1
OUT=$PWD/build/results2; mkdir -p "$OUT"; LOG=$OUT/round2.log; FROM=${1:-1}
[ "$FROM" = 1 ] && : > "$LOG"
make app >/dev/null 2>&1 && scripts/prepare-cert-builds.sh >/dev/null || { echo "The build failed."; exit 1; }
BIN=$PWD/build/PRProbe.app/Contents/MacOS/PRProbe; PID=""
ask(){ local a; read -r -p "$1 [y/n, or a short comment] " a; echo "Q: $1 | A: $a" >> "$LOG"; }
forget(){ tccutil reset Accessibility com.kenjasoft.poorrichard.certprobe >/dev/null 2>&1; }
undo(){ "$BIN" grayscale --off >/dev/null 2>&1; [ -n "$PID" ] && kill $PID 2>/dev/null; forget; }
trap undo EXIT; trap 'exit 130' INT TERM

if [ "$FROM" -le 1 ]; then
echo; echo "=== 1. Grayscale, two methods ==="
read -r -p "Look at something colorful. Press Return: method A, 4 seconds. " _
"$BIN" grayscale --seconds 4 >> "$LOG"; ask "Method A: did the color disappear?"
read -r -p "Press Return: method B, 4 seconds. " _
"$BIN" grayscale --ua --seconds 4 >> "$LOG"; ask "Method B: did the color disappear?"; ask "Is the color normal now?"

fi; if [ "$FROM" -le 2 ]; then
echo; echo "=== 2. Scroll speed ==="
C=$PWD/build/cert/PRProbeCert.app; rm -rf "$C"; cp -R build/cert/v1.app "$C"
scroll(){ rm -f "$OUT/scroll.log"; open -n -W "$C" --args scroll --log "$OUT/scroll.log" "$@"; sed "s/^/$TAG: /" "$OUT/scroll.log" >> "$LOG"; tail -1 "$OUT/scroll.log" | cut -c31-; }
forget # An old record blocks a new registration.
echo "A macOS dialog appears. Click Open System Settings, then turn on PRProbeCert in the Accessibility list."
echo "If it is not in the list: click +, press Cmd-Shift-G, paste this path, and click Open:"; echo "  $C"
echo "The test starts when the permission is on. Then scroll in a long page for 10 seconds."
TAG="build 1"; scroll --prompt --wait 300 --seconds 10; ask "Was the scroll slower during the 10 seconds?"
rm -rf "$C"; cp -R build/cert/v2.app "$C"
read -r -p "Now a second build with the same certificate. Press Return, then scroll for 10 seconds. " _
TAG="build 2"; scroll --seconds 10; ask "Was the scroll slower again?"

fi; if [ "$FROM" -le 3 ]; then
echo; echo "=== 3. Lock screen escapes, step by step (70 seconds) ==="
echo "The screen gives one instruction each 5 seconds."
read -r -p "Press Return to start. " _
rm -f "$OUT/overlay.log"; open -n -W "$PWD/build/PRProbe.app" --args overlay --guided --seconds 70 --log "$OUT/overlay.log"
ask "Did anything appear in front of the lock screen? If yes, at which step?"
ask "Are the Dock and the menu bar normal now?"

fi
echo; echo "=== 4. Wake with a key ==="
echo "The Mac goes to sleep. LINE can delay this by 30 seconds, so quit LINE first if it is open."
echo "Wait until the screen is dark for 15 seconds. Then press a key."
read -r -p "Press Return to start. " _
rm -rf "$OUT/power"; build/prprobed --service x.unused --state "$OUT/power" >/dev/null 2>&1 & PID=$!
sleep 2; pmset sleepnow >/dev/null
for _ in $(seq 1 120); do grep -q 'B hasPoweredOn' "$OUT/power/events.log" && break; sleep 1; done
sleep 4; kill $PID; PID=""
grep -q 'B hasPoweredOn' "$OUT/power/events.log" && echo "The wake was recorded." || echo "No wake was recorded."
echo; echo "Done. Results: $OUT"
