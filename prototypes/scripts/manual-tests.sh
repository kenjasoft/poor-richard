#!/bin/bash
# Phase 0 tests that need a person to look at the screen. No root.
set -u
cd "$(dirname "$0")/.." || exit 1
ROOT=$PWD; OUT=$ROOT/build/results; mkdir -p "$OUT"; LOG=$OUT/manual.log; : > "$LOG"
APP=$ROOT/build/PRProbe.app; BIN=$APP/Contents/MacOS/PRProbe
ask(){ local a; read -r -p "$1 [y/n, or a short comment] " a; echo "Q: $1 | A: $a" >> "$LOG"; ANSWER=$a; }
undo(){ "$BIN" grayscale --off >/dev/null 2>&1; tccutil reset Accessibility com.kenjasoft.poorrichard.certprobe >/dev/null 2>&1; }
trap undo EXIT

echo; echo "=== Lock overlay (60 seconds) ==="
echo "The screen shows a list of escapes. Try each one. Press Esc three times to end early."
read -r -p "Press Return to start. " _
rm -f "$OUT/overlay.log"; open -n -W "$APP" --args overlay --manual --seconds 60 --log "$OUT/overlay.log"
ask "Did anything appear in front of the lock screen? If yes, what?"
ask "Did a log-out dialog appear?"
ask "Did a trackpad swipe or Ctrl-arrow move the lock screen away, also for a moment?"

echo; echo "=== Display effects ==="
echo "Grayscale for 3 seconds."; "$BIN" grayscale --seconds 3 >> "$LOG"; ask "Did the full screen turn gray, then return to color?"
echo "Dim for 3 seconds."; "$BIN" gamma --seconds 3 >> "$LOG"; ask "Did the full screen get darker, then return to normal?"
echo "Warm color for 3 seconds."; "$BIN" gamma --warm --seconds 3 >> "$LOG"; ask "Did the full screen get orange, then return to normal?"

echo; echo "=== Wallpaper ==="
STORE="$HOME/Library/Application Support/com.apple.wallpaper/Store/Index.plist"
echo "This test changes the wallpaper, then restores it. It keeps a backup of the wallpaper settings:"
echo "  $OUT/wallpaper-backup.plist"
ask "Run the wallpaper test?"
if [[ "$ANSWER" == y* ]] && cp "$STORE" "$OUT/wallpaper-backup.plist"; then
  IMG=$(ls "/System/Library/Desktop Pictures/Solid Colors/"*.png | grep -m1 -i teal || ls "/System/Library/Desktop Pictures/Solid Colors/"*.png | head -1)
  "$BIN" wallpaper --image "$IMG" | tee -a "$LOG"; sleep 2
  ask "Is the wallpaper one solid color now?"
  cp "$OUT/wallpaper-backup.plist" "$STORE"; killall WallpaperAgent; sleep 4
  ask "Is your old wallpaper back?"
fi

echo; echo "=== Scroll speed and Accessibility permission ==="
C=$ROOT/build/cert/PRProbeCert.app; rm -rf "$C"; cp -R build/cert/v1.app "$C"
scroll(){ rm -f "$OUT/scroll.log"; open -n -W "$C" --args scroll --seconds 8 --log "$OUT/scroll.log" "$@"; sed "s/^/$TAG: /" "$OUT/scroll.log" | tee -a "$LOG"; }
TAG="build 1, no permission"; scroll --prompt
echo "System Settings opens. Turn on PRProbeCert in Privacy & Security > Accessibility."
read -r -p "Press Return after that. Then scroll in any window for 8 seconds. " _
TAG="build 1, permission"; scroll; ask "Was the scroll slower?"
rm -rf "$C"; cp -R build/cert/v2.app "$C"
echo "Now a different build with the same certificate. Scroll again for 8 seconds."
TAG="build 2, same certificate"; scroll; ask "Was the scroll slower again, with no new permission request?"
echo "The manual tests are complete."
