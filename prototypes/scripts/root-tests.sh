#!/bin/bash
# Phase 0 tests that need root. Run it through scripts/run.sh, or: sudo scripts/root-tests.sh
# Every change is reverted by the cleanup function, also after an error or Ctrl-C.
set -u
[ "$(id -u)" = 0 ] || { echo "Run this script with sudo."; exit 1; }
[ -n "${SUDO_UID:-}" ] && [ "$SUDO_UID" != 0 ] || { echo "Run this script with sudo from the normal user account."; exit 1; }
cd "$(dirname "$0")/.." || exit 1
U=$SUDO_UID; UNAME=$(id -un "$U")
L=com.kenjasoft.poorrichard.probe
DIR="/Library/Application Support/PoorRichardProbe"
DAEMON=/Library/LaunchDaemons/$L.daemon.plist
AGENT="$DIR/$L.agent.plist"
APP="$DIR/PRProbe.app"; BIN="$APP/Contents/MacOS/PRProbe"
ANCHOR=com.apple/250.PoorRichardProbe
P1=4201; P2=4202
OUT=build/results; mkdir -p "$OUT"; chown "$U" build "$OUT"; LOG=$OUT/root.log; : > "$LOG"; chown "$U" "$LOG"
say(){ echo "$*" | tee -a "$LOG"; }
head2(){ say ""; say "== $*"; }
asuser(){ launchctl asuser "$U" sudo -u "$UNAME" "$@"; }
TOKEN=""; HOSTS_COPY=""; CLOCK=0; TZ_OLD=""; BG=""
# Wall clock minus monotonic clock. Restore uses this value, so it is correct also if macOS changes the clock during the test.
OFFSET=$(/usr/bin/python3 -I -c 'import time; print(repr(time.time()-time.clock_gettime(time.CLOCK_MONOTONIC)))')
set_clock(){ /usr/bin/python3 -I -c "import time,sys; time.clock_settime(time.CLOCK_REALTIME, time.clock_gettime(time.CLOCK_MONOTONIC)+float(sys.argv[1])+float(sys.argv[2]))" "$OFFSET" "$1"; }
net_off(){ pfctl -q -a $ANCHOR -F all 2>/dev/null; pfctl -q -a $ANCHOR -F dummynet 2>/dev/null; dnctl -q pipe delete $P1 2>/dev/null; dnctl -q pipe delete $P2 2>/dev/null; }
cleanup(){
  trap - EXIT INT TERM
  [ -n "$BG" ] && kill $BG 2>/dev/null
  net_off; [ -n "$TOKEN" ] && pfctl -q -X "$TOKEN" 2>/dev/null
  [ -n "$HOSTS_COPY" ] && { cat "$HOSTS_COPY" > /etc/hosts; rm -f "$HOSTS_COPY"; dscacheutil -flushcache; killall -HUP mDNSResponder; }
  [ "$CLOCK" != 0 ] && set_clock 0
  [ -n "$TZ_OLD" ] && systemsetup -settimezone "$TZ_OLD" >/dev/null 2>&1
  [ -f "$DIR/state/events.log" ] && { cp "$DIR/state/events.log" "$OUT/daemon-events.log"; chown "$U" "$OUT/daemon-events.log"; }
  launchctl bootout "system/$L.daemon" 2>/dev/null
  launchctl bootout "gui/$U/$L.agent" 2>/dev/null; launchctl enable "gui/$U/$L.agent" 2>/dev/null
  rm -f "$DAEMON"; rm -rf "$DIR"
  head2 "cleanup"; say "daemon files left: $(ls -d "$DAEMON" "$DIR" 2>/dev/null | wc -l | tr -d ' ')"
  say "anchor rules left: $( { pfctl -a $ANCHOR -s rules; pfctl -a $ANCHOR -s dummynet; } 2>/dev/null | wc -l | tr -d ' ')"
  say "pipes left: $(dnctl list 2>/dev/null | grep -cE "^0*($P1|$P2):")"; say "pf: $(pfctl -s info 2>/dev/null | head -1)"
  say "hosts entry left: $(grep -c PoorRichardProbe /etc/hosts)"
}
trap cleanup EXIT; trap 'exit 130' INT TERM

head2 "3. daemon install"
rm -rf "$DIR"; mkdir -p "$DIR/state"; cp -R build/PRProbe.app build/prprobed "$DIR/"; chown -R root:wheel "$DIR"; chmod -R go-w "$DIR"
HASH=$(codesign -dvvv "$APP" 2>&1 | sed -n 's/^CDHash=//p')
cat > "$AGENT" <<X
<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict>
<key>Label</key><string>$L.agent</string><key>KeepAlive</key><true/><key>ThrottleInterval</key><integer>1</integer>
<key>ProgramArguments</key><array><string>$BIN</string><string>menubar</string></array></dict></plist>
X
cat > "$DAEMON" <<X
<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict>
<key>Label</key><string>$L.daemon</string><key>KeepAlive</key><true/><key>RunAtLoad</key><true/><key>ThrottleInterval</key><integer>1</integer>
<key>MachServices</key><dict><key>$L.xpc</key><true/></dict>
<key>ProgramArguments</key><array><string>$DIR/prprobed</string><string>--service</string><string>$L.xpc</string>
<string>--state</string><string>$DIR/state</string><string>--cdhash</string><string>$HASH</string>
<string>--watch</string><string>gui/$U/$L.agent</string><string>--watch-plist</string><string>$AGENT</string></array></dict></plist>
X
chown root:wheel "$AGENT" "$DAEMON"; chmod 644 "$AGENT" "$DAEMON"
launchctl bootstrap system "$DAEMON"; say "bootstrap result=$?"; sleep 3
say "ad-hoc app to root daemon: $(asuser "$BIN" xpc --privileged --service $L.xpc | cut -c31-)"
T=$(mktemp -d); cp -R build/PRProbe.app "$T/"; /usr/bin/plutil -replace CFBundleVersion -string 999 "$T/PRProbe.app/Contents/Info.plist"
codesign -f -s - "$T/PRProbe.app" 2>/dev/null; chmod 755 "$T"; chmod -R a+rX "$T/PRProbe.app"
say "changed app to root daemon: $(asuser "$T/PRProbe.app/Contents/MacOS/PRProbe" xpc --privileged --service $L.xpc | cut -c31-)"; rm -rf "$T"
if asuser /bin/sh -c "echo x >> '$DIR/state/events.log'" 2>/dev/null; then say "state: the user CAN edit it"; else say "state: the user cannot edit it"; fi

head2 "3. watchdog"
apid(){ launchctl print "gui/$U/$L.agent" 2>/dev/null | sed -n 's/^[[:space:]]*pid = //p' | head -1; }
back(){ # $1 = old pid, $2 = text
  local s; s=$(/usr/bin/python3 -I -c 'import time;print(time.time())'); local i p
  for i in $(seq 1 100); do p=$(apid); [ -n "$p" ] && [ "$p" != "$1" ] && break; sleep 0.1; done
  say "$2: $( [ -n "$p" ] && [ "$p" != "$1" ] && echo back || echo NOT back) after $(/usr/bin/python3 -I -c "import time;print(f'{time.time()-$s:.1f} s')")"; }
o=$(apid); say "agent pid at start: ${o:-none}"
asuser kill -9 "$o"; back "$o" "user kills the app"
o=$(apid); asuser launchctl bootout "gui/$U/$L.agent"; back "$o" "user unloads the agent"
o=$(apid); asuser launchctl disable "gui/$U/$L.agent"; asuser launchctl bootout "gui/$U/$L.agent"; back "$o" "user disables and unloads the agent"
if asuser launchctl bootout "system/$L.daemon" 2>/dev/null; then say "user CAN unload the daemon without sudo"; else say "user cannot unload the daemon without sudo"; fi

head2 "8. network"
say "pf before: $(pfctl -s info 2>/dev/null | head -1)"
say "main rules use com.apple/*: $(pfctl -s rules 2>/dev/null | grep -c 'anchor "com.apple/\*"') filter, $(pfctl -s dummynet 2>/dev/null | grep -c 'com.apple/\*') dummynet"
TOKEN=$(pfctl -E 2>&1 | sed -n 's/^Token : //p'); say "pf enable token: $([ -n "$TOKEN" ] && echo yes || echo NO)"
if ! pfctl -s dummynet 2>/dev/null | grep -q 'com.apple/\*'; then pfctl -q -f /etc/pf.conf 2>/dev/null; say "the main rules were not loaded; /etc/pf.conf loaded, result=$?"; fi
URL='https://speed.cloudflare.com/__down?bytes='
speed(){ say "$1 curl: $(asuser curl -s -m 12 -o /dev/null -w '%{http_code} %{speed_download}' "$URL$2" | awk '{printf "status=%s %.1f Mbps", $1, $2*8/1e6}')"
         say "$1 $(asuser "$BIN" fetch --url "$URL$2" --seconds 12 | cut -c31-)"; }
speed "no limit" 10000000
dnctl pipe $P1 config bw 2Mbit/s; dnctl pipe $P2 config bw 2Mbit/s
printf 'no dummynet quick on lo0 all\ndummynet in quick all pipe %s\ndummynet out quick all pipe %s\n' $P1 $P2 | pfctl -q -a $ANCHOR -f - 2>&1 | grep -vE 'ALTQ|Use of -f|present in the main|See /etc/pf.conf|^$' | tee -a "$LOG"
speed "limit 2 Mbps" 1000000
say "ping before delay: $(ping -c 3 -q 1.1.1.1 | tail -1)"
dnctl pipe $P1 config delay 150ms; dnctl pipe $P2 config delay 150ms
say "ping with 2x150 ms: $(ping -c 3 -q 1.1.1.1 | tail -1)"
net_off
code(){ asuser curl -s -m 4 -o /dev/null -w '%{http_code}' "$1"; }
IPS=$( { dig +short example.com A; dig +short example.com AAAA; } | grep -E '^[0-9a-f.:]+$' | paste -sd, -)
printf 'table <prblock> { %s }\nblock return quick from any to <prblock>\n' "$IPS" | pfctl -q -a $ANCHOR -f - 2>&1 | grep -vE 'ALTQ|Use of -f|present in the main|See /etc/pf.conf|^$' | tee -a "$LOG"
say "block table: example.com=$(code https://example.com) wikipedia.org=$(code https://www.wikipedia.org)"
AL=$(dig +short www.wikipedia.org A | grep -E '^[0-9.]+$' | paste -sd, -)
printf 'table <prallow> { %s }\npass quick on lo0 all\npass quick proto { tcp udp } from any to any port 53\npass quick from any to <prallow>\nblock return quick all\n' "$AL" | pfctl -q -a $ANCHOR -f - 2>&1 | grep -vE 'ALTQ|Use of -f|present in the main|See /etc/pf.conf|^$' | tee -a "$LOG"
say "allow list: example.com=$(code https://example.com) wikipedia.org=$(code https://www.wikipedia.org)"
net_off
F=$(mktemp); chown "$U" "$F"; asuser curl -s -m 25 --limit-rate 100k -o "$F" "${URL}5000000" & BG=$!; sleep 3
printf 'pass quick on lo0 all\nblock return quick all\n' | pfctl -q -a $ANCHOR -f - 2>&1 | grep -vE 'ALTQ|Use of -f|present in the main|See /etc/pf.conf|^$' | tee -a "$LOG"
say "disconnect: new connection=$(code https://www.wikipedia.org) loopback=$(ping -c1 -t2 127.0.0.1 >/dev/null && echo ok || echo blocked)"
a=$(stat -f %z "$F"); say "disconnect: the open download had $a bytes"; sleep 2; b=$(stat -f %z "$F"); say "disconnect: open download grew by $((b-a)) bytes in 2 s"
pfctl -q -k 0.0.0.0/0 -k 0.0.0.0/0 2>/dev/null; pfctl -q -k ::/0 -k ::/0 2>/dev/null
sleep 1; a=$(stat -f %z "$F"); sleep 2; b=$(stat -f %z "$F"); say "after state kill: open download grew by $((b-a)) bytes in 2 s"
kill $BG 2>/dev/null; wait $BG 2>/dev/null; BG=""; rm -f "$F"; net_off
say "after removal: example.com=$(code https://example.com)"
HOSTS_COPY=$(mktemp); cat /etc/hosts > "$HOSTS_COPY"
printf '\n0.0.0.0 example.com # PoorRichardProbe\n:: example.com # PoorRichardProbe\n' >> /etc/hosts; dscacheutil -flushcache; killall -HUP mDNSResponder; sleep 1
say "hosts file: curl example.com=$(code https://example.com)"
C="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
if [ -x "$C" ]; then T=$(asuser mktemp -d); echo '{"dns_over_https":{"mode":"secure","templates":"https://cloudflare-dns.com/dns-query"}}' | asuser tee "$T/Local State" >/dev/null
  R=$(asuser perl -e 'alarm 15; exec @ARGV' "$C" --headless=new --user-data-dir="$T" --no-first-run --disable-gpu --dump-dom https://example.com 2>/dev/null | grep -c 'Example Domain')
  say "hosts file: Chrome with secure DNS: $([ "$R" -gt 0 ] && echo 'NOT blocked' || echo blocked)"; rm -rf "$T"; fi

head2 "13. clock (120 s forward for 3 s, then back)"
CLOCK=120; set_clock 120; sleep 3; set_clock 0; CLOCK=0; sleep 2
TZ_OLD=$(readlink /etc/localtime | sed 's/.*zoneinfo\///'); systemsetup -settimezone Pacific/Honolulu >/dev/null 2>&1; sleep 2
say "time zone during test: $(readlink /etc/localtime | sed 's/.*zoneinfo\///')"; systemsetup -settimezone "$TZ_OLD" >/dev/null 2>&1; sleep 2
say "time zone restored: $([ "$(readlink /etc/localtime | sed 's/.*zoneinfo\///')" = "$TZ_OLD" ] && echo yes || echo NO)"; TZ_OLD=""
say "automatic time zone still active: $(plutil -extract Active raw /Library/Preferences/com.apple.timezone.auto.plist 2>/dev/null)"
grep -E 'CLOCK|TIMEZONE' "$DIR/state/events.log" | cut -c12- | tee -a "$LOG"

if [ "${1:-}" != "--no-sleep" ]; then
head2 "6. sleep and wake"
echo; echo "The Mac will sleep two times. Save your work."
echo "  Sleep 1: do not touch the Mac. It wakes by itself after about 25 seconds."
echo "           If the screen is still dark after 45 seconds, press a key."
echo "  Sleep 2: wait 10 seconds, then press a key to wake it."
read -r -p "Press Return to start, or type s and Return to skip: " A
if [ "$A" != s ]; then
  N=$(wc -l < "$DIR/state/events.log")
  pmset relative wake 25 >/dev/null; pmset sleepnow >/dev/null; sleep 18
  say "-- sleep 1 (timer wake)"; tail -n +"$((N+1))" "$DIR/state/events.log" | cut -c12- | tee -a "$LOG"
  N=$(wc -l < "$DIR/state/events.log"); echo "Sleep 2 starts now. Press a key after 10 seconds."; sleep 2
  pmset sleepnow >/dev/null; sleep 18
  say "-- sleep 2 (user wake)"; tail -n +"$((N+1))" "$DIR/state/events.log" | cut -c12- | tee -a "$LOG"
fi; fi
