#!/bin/bash
# Development only: tests the network restrictions with the real root daemon. It takes 3 to 10 minutes.
# Usage: make app && sudo scripts/test-network.sh [UID] [block]
# "block" tests only the block list.
# It uses the DEBUG test copy with a fake clock. Open pages and downloads of the user stop for a short time. Everything is reverted at the end.
set -u
cd "$(dirname "$0")/.." || exit 1
[ "$(id -u)" = 0 ] || { echo "Run: sudo scripts/test-network.sh"; exit 1; }
U=${1:-${SUDO_UID:-}}
[[ "$U" =~ ^[0-9]+$ ]] && [ "$U" -ge 500 ] || { echo "Usage: sudo scripts/test-network.sh [UID]"; exit 1; }
[ ! -e /Library/LaunchDaemons/com.kenjasoft.poorrichard.daemon.plist ] || { echo "Poor Richard is installed. Uninstall it first."; exit 1; }
UNAME=$(id -un "$U"); LOG=build/test-network.log; ID=com.kenjasoft.poorrichard.test; FOLDER="/Library/Application Support/PoorRichardTest"
ANCHOR=com.apple/250.PoorRichard
: > "$LOG"; chown "$U" "$LOG"
T=$(mktemp -d /private/tmp/poorrichard-network.XXXXXX); chown "$U" "$T"
say() { echo "$*" | tee -a "$LOG"; }
check() { if [ "$2" = yes ]; then say "PASS  $1"; else say "FAIL  $1  ($3)"; fi; }
asuser() { launchctl asuser "$U" sudo -u "$UNAME" "$@"; }
code() { asuser curl -s -m "${2:-5}" -o /dev/null -w '%{http_code}' "$1"; }
opens() { local c site; for site in "$@"; do c=$(code "$site"); [ "$c" -ge 200 ] && [ "$c" -lt 400 ] || { echo no; return; }; done; echo yes; }
fails() { local site; for site in "$@"; do [ "$(code "$site")" = 000 ] || { echo no; return; }; done; echo yes; }
# The network code of macOS, which Safari also uses. It prints the number of bytes, or 0.
system() { asuser osascript -l JavaScript -e "ObjC.import('Foundation'); const d = \$.NSData.dataWithContentsOfURL(\$.NSURL.URLWithString('$1')); d.isNil() ? 0 : Number(d.length)"; }
grows() { local a; a=$(tail -1 "$1"); sleep 2.5; [ "$(tail -1 "$1")" != "$a" ] && echo yes || echo no; }
mbps() { asuser curl -s -m 12 -o /dev/null -w '%{speed_download}' "https://speed.cloudflare.com/__down?bytes=$1" | awk '{printf "%.1f", $1 * 8 / 1e6}'; }
is() { awk "BEGIN { exit !($1) }" && echo yes || echo no; }
same() { [ "$1" = "$2" ] && echo yes || echo no; }
cp /etc/hosts "$T/hosts"
tokens() { pfctl -s References 2>/dev/null | grep -cE '[0-9]{8,}'; }
TOKENS=$(tokens)
PF=$(pfctl -s info 2>/dev/null | head -1 | cut -d' ' -f1-2)
cleanup() {
  trap - EXIT INT TERM
  kill $(jobs -p) 2>/dev/null
  pkill -9 -f "$T/" # The test browsers. No other process has this folder in its arguments.
  rm -f /tmp/poorrichard-unlock
  scripts/uninstall.sh --test --approved > /dev/null 2>&1
  # The fallback for a fault in the code under test.
  if ! cmp -s "$T/hosts" /etc/hosts; then say "FAIL  the hosts file is different; the old one is back"; cat "$T/hosts" > /etc/hosts; fi
  pfctl -q -a $ANCHOR -F rules 2>/dev/null; pfctl -q -a $ANCHOR -F dummynet 2>/dev/null
  rm -rf "$T"; chown "$U" "$LOG"
}
trap cleanup EXIT; trap 'exit 130' INT TERM

# $1 = steps as JSON, $2 = other settings as JSON. The clock starts at 20:30, so a step with 60 minutes is active.
night() {
  launchctl bootout "system/$ID.daemon" 2>/dev/null
  # The daemon reverts the network when it ends, and it needs its state for that.
  for _ in $(seq 1 50); do launchctl print "system/$ID.daemon" > /dev/null 2>&1 || break; sleep 0.2; done
  rm -rf "$FOLDER/state"; mkdir -p "$FOLDER/state"
  /usr/bin/python3 -I - "$FOLDER/state/state.json" "$1" "$2" <<'P'
import json, sys
settings = {"lockTime": "21:30", "bedtime": "22:30", "wakeTime": "06:30", "windDownMinutes": 90, "morningWindowStart": "07:00", "morningWindowEnd": "10:00", "blockMinutes": 15,
  "interestRate": 3, "repaymentLimit": 60, "checklist": [], "enabledCategories": ["history", "chess", "wisdom"], "siteGroups": [],
  "windDownSteps": [{"restriction": r, "minutesBefore": m, "level": l} for r, m, l in json.loads(sys.argv[2])]}
settings.update(json.loads(sys.argv[3]))
json.dump({"version": 1, "currentDay": "2026-11-01", "firstDay": "2026-11-01", "debt": 0, "nights": [], "plans": [], "powerLog": [], "tamperLog": [],
  "reward": {"morningsSinceBonus": 0, "optionLevel": 3}, "settings": settings}, open(sys.argv[1], "w"))
P
  local base; base=$(/usr/bin/python3 -I -c 'import time; print(time.clock_gettime(time.CLOCK_MONOTONIC_RAW))')
  "build/debug/Poor Richard.app/Contents/Resources/Install/install.sh" "$U" --test --start "${START:-2026-11-01T20:30:00}" --speed "${SPEED:-1}" --base "$base" > /dev/null || say "FAIL  install"
  sleep "${WAIT:-3}"
}

if [ "${2:-}" != block ]; then
say "== 1. speed and delay"
FAST=$(mbps 10000000); PING=$(ping -c 3 -i 0.3 -q 1.1.1.1 | awk -F/ 'END { print $5 }')
night '[["networkSpeed",60,2],["networkDelay",60,300]]' '{}'
SLOW=$(mbps 1000000); SLOWPING=$(ping -c 3 -i 0.3 -q 1.1.1.1 | awk -F/ 'END { print $5 }')
check "speed limit 2 Mbps: $FAST before, $SLOW now" "$(is "$SLOW > 0.5 && $SLOW < 2.3")" "$SLOW"
check "delay 300 ms: $PING ms before, $SLOWPING ms now" "$(is "$SLOWPING - $PING > 250 && $SLOWPING - $PING < 400")" "$SLOWPING"
pfctl -q -a $ANCHOR -F rules; pfctl -q -a $ANCHOR -F dummynet; sleep 17
check "deleted rules come back" "$(pfctl -a $ANCHOR -s dummynet 2>/dev/null | grep -q 'pipe 4202' && echo yes || echo no)" "no rules"

fi

say "== 2. block list"
FX=/Applications/Firefox.app/Contents/MacOS/firefox; CH="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
# The browsers start before the block list, because an open browser must also follow it.
if [ -x "$FX" ]; then
  for mode in 0 2 3; do
    asuser mkdir "$T/fx$mode"
    printf 'user_pref("network.trr.mode", %s);\nuser_pref("network.trr.uri", "https://mozilla.cloudflare-dns.com/dns-query");\nuser_pref("marionette.port", %s);\nuser_pref("datareporting.policy.dataSubmissionEnabled", false);\nuser_pref("dom.serviceWorkers.enabled", false);\n' $mode $((2840 + mode)) | asuser tee "$T/fx$mode/user.js" > /dev/null
    asuser "$FX" --headless --marionette --no-remote --profile "$T/fx$mode" > /dev/null 2>&1 &
  done
fi
if [ -x "$CH" ]; then
  asuser mkdir "$T/ch"; echo '{"dns_over_https":{"mode":"secure","templates":"https://cloudflare-dns.com/dns-query"}}' | asuser tee "$T/ch/Local State" > /dev/null
  asuser "$CH" --headless=new --remote-debugging-port=9333 --user-data-dir="$T/ch" --no-first-run about:blank > /dev/null 2>&1 &
fi
cat > "$T/browse.py" <<'P'
# browse.py firefox PORT FLAGFILE SECONDS | chrome PORT : prints the result for YouTube and Wikipedia
import json, os, socket, sys, time, urllib.request
kind, port = sys.argv[1], int(sys.argv[2])
sites = ["https://www.youtube.com/", "https://www.wikipedia.org/"]
if kind == "chrome":
    out = []
    for site in sites:
        page = json.load(urllib.request.urlopen(urllib.request.Request(f"http://127.0.0.1:{port}/json/new?{site}", method="PUT"), timeout=5))
        for _ in range(16):
            time.sleep(0.5)
            title = next((p["title"] for p in json.load(urllib.request.urlopen(f"http://127.0.0.1:{port}/json/list", timeout=5)) if p["id"] == page["id"]), "")
            if title and not title.startswith(("http", "www.", "about")): break
        out.append(title)
    print(" | ".join(out)); sys.exit()
for attempt in range(60): # Firefox needs some seconds to start.
    try: s = socket.create_connection(("127.0.0.1", port), timeout=15); break
    except ConnectionRefusedError: time.sleep(0.5)
buffer = b""
def read():
    global buffer
    while b":" not in buffer: buffer += s.recv(65536)
    size, buffer = buffer.split(b":", 1)
    while len(buffer) < int(size): buffer += s.recv(65536)
    data, buffer = buffer[:int(size)], buffer[int(size):]
    return json.loads(data)
number = 0
def call(name, **values):
    global number
    number += 1
    data = json.dumps([0, number, name, values]).encode()
    s.sendall(str(len(data)).encode() + b":" + data)
    return read()
read()
call("WebDriver:NewSession", pageLoadStrategy="eager") # It does not wait for all pictures.
call("WebDriver:SetTimeouts", pageLoad=12000)
def visit():
    out = []
    for site in sites:
        # YouTube also navigates by itself in a new profile. This can cancel the request for the next site, so the request is sent again.
        domain = site.split("/")[2].removeprefix("www.")
        for attempt in range(5):
            error = call("WebDriver:Navigate", url=site)[2]
            if error: result = error["error"] + ": " + error["message"].split("&")[0][:50]; break
            url = call("WebDriver:GetCurrentURL")[3]["value"]
            result = call("WebDriver:GetTitle")[3]["value"]
            if domain in url.split("?")[0] and result: break
            result = "another page is open: " + url[:50]
            time.sleep(1)
        out.append(result)
    print(time.strftime("%H:%M:%S"), " | ".join(out), flush=True)
    return out
visit()
while not os.path.exists(sys.argv[3]): time.sleep(0.2) # The same browser continues after the change.
# Firefox keeps an address for some minutes, so it tries again and again.
start = time.time()
while True:
    result = visit()
    if "error page" in result[0] or time.time() - start > int(sys.argv[4]): break
    time.sleep(10)
print("after %.0f s: %s" % (time.time() - start, " | ".join(result)), flush=True)
call("Marionette:Quit", flags=["eForceQuit"])
P
night '[]' '{}'
for mode in 0 2 3; do [ -x "$FX" ] && { /usr/bin/python3 -I "$T/browse.py" firefox $((2840 + mode)) "$T/go" ${LIMIT:-420} > "$T/fx$mode.txt" 2>&1 & }; done
[ -x "$CH" ] && R=$(/usr/bin/python3 -I "$T/browse.py" chrome 9333 2>&1 | tail -1) && check "Chrome before: $R" "$([[ "$R" == *YouTube*Wikipedia* ]] && echo yes || echo no)" "see the titles"
for _ in $(seq 1 60); do [ -s "$T/fx0.txt" ] && [ -s "$T/fx2.txt" ] && [ -s "$T/fx3.txt" ] && break; sleep 0.5; done
for mode in 0 2 3; do
  [ -x "$FX" ] || continue
  R=$(head -1 "$T/fx$mode.txt"); check "Firefox before, secure DNS mode $mode: $R" "$([[ "$R" == *YouTube*Wikipedia* ]] && echo yes || echo no)" "$(tail -1 "$T/fx$mode.txt")"
done
check "the network code of macOS before" "$(is "$(system https://www.youtube.com/) > 0")" "0 bytes"
# An open connection to a site in the list. It must end.
# It has a small buffer. With a large buffer, a slow client continues for a long time with data that the Mac already has.
cat > "$T/download.py" <<'P'
import socket, ssl, time
raw = socket.socket(); raw.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 32768); raw.settimeout(40); raw.connect(("speed.cloudflare.com", 443))
s = ssl._create_unverified_context().wrap_socket(raw, server_hostname="speed.cloudflare.com")
s.sendall(b"GET /__down?bytes=50000000 HTTP/1.1\r\nHost: speed.cloudflare.com\r\nUser-Agent: curl/8\r\n\r\n")
total, start = 0, time.time()
try:
    while time.time() - start < 90:
        data = s.recv(16384)
        if not data: break
        total += len(data); print(total, flush=True); time.sleep(0.2)
    print("end", flush=True)
except Exception as error: print("ended after %.0f s:" % (time.time() - start), repr(error), flush=True)
P
asuser /usr/bin/python3 -I "$T/download.py" > "$T/open" 2>&1 &
sleep 1; check "an open download before" "$(grows "$T/open")" "it does not run"
night '[["blockSites",60,1]]' '{"siteGroups": ["video"], "blockedSites": ["example.com"]}'
check "blocked: example.com, youtube.com, m.youtube.com" "$(fails https://example.com https://www.youtube.com https://m.youtube.com)" "a site opened"
check "open: wikipedia.org, google.com" "$(opens https://www.wikipedia.org https://www.google.com)" "a site did not open"
check "the network code of macOS: YouTube is blocked, Wikipedia opens" "$(is "$(system https://www.youtube.com/) == 0 && $(system https://www.wikipedia.org/) > 0")" "wrong result"
for _ in $(seq 1 20); do grep -q '^end' "$T/open" && break; sleep 1; done
R=$(tail -1 "$T/open"); check "the open download stopped: $R" "$([[ "$R" == "ended after"* ]] && echo yes || echo no)" "it continues"
touch "$T/go"
[ -x "$CH" ] && R=$(/usr/bin/python3 -I "$T/browse.py" chrome 9333 2>&1 | tail -1) && check "Chrome with secure DNS: $R" "$([[ "$R" != *YouTube* && "$R" == *Wikipedia* ]] && echo yes || echo no)" "see the titles"
# This can take 7 minutes, because YouTube gives its addresses for 5 minutes.
for _ in $(seq 1 460); do [ "$(grep -lE '^after|^Traceback' "$T"/fx?.txt | wc -l)" -ge 3 ] && break; sleep 1; done
for mode in 0 2 3; do
  [ -x "$FX" ] || continue
  # A timeout is no proof of a block, only the error page of Firefox is.
  # Mode 3 never uses the DNS of the Mac. It then shows a page with a button to continue, for all sites.
  R=$(grep '^after' "$T/fx$mode.txt"); check "Firefox, secure DNS mode $mode, $R" "$([[ "$R" == *"error page"* ]] && [[ $mode = 3 || "$R" == *Wikipedia* ]] && echo yes || echo no)" "$(tail -1 "$T/fx$mode.txt")"
done

if [ "${2:-}" = block ]; then say "failures: $(grep -c '^FAIL' "$LOG")"; exit; fi

say "== 3. crash of the daemon"
OLD=$(launchctl print "system/$ID.daemon" | sed -n 's/^[[:space:]]*pid = //p' | head -1); kill -9 "$OLD"; sleep 4
check "the rules stay after a crash" "$(fails https://example.com)" "the site opened"
check "only one pf token after the crash" "$(same "$(tokens)" $((TOKENS + 1)))" "$(pfctl -s References 2>/dev/null | tr '\n' ' ')"

say "== 4. allow list, and no network"
night '[["allowSites",60,1]]' '{"allowedSites": ["wikipedia.org"]}'
check "allowed: wikipedia.org and its pictures" "$(is "$(code https://en.wikipedia.org/wiki/Moon) == 200 && $(code https://upload.wikimedia.org/) >= 200")" "it did not open"
check "not allowed: example.com, apple.com" "$(fails https://example.com https://www.apple.com)" "a site opened"
night '[["disconnect",60,1]]' '{}'
check "no network" "$(fails https://www.wikipedia.org)" "a site opened"
check "the Mac itself answers" "$(ping -c 1 -t 2 127.0.0.1 > /dev/null && echo yes || echo no)" "no answer"

say "== 5. the end of the night"
# The clock runs 3600 times faster, so wake time comes after 10 seconds.
touch /tmp/poorrichard-unlock # No lock screen during this test.
SPEED=3600 START=2026-11-01T20:31:00 WAIT=12 night '[["disconnect",60,1],["blockSites",60,1]]' '{"siteGroups": ["video"]}'
check "wake time: the network works" "$(opens https://www.wikipedia.org)" "no connection"
check "wake time: the hosts file is the same as before" "$(cmp -s "$T/hosts" /etc/hosts && echo yes || echo no)" "different"
check "wake time: pf is as before ($PF)" "$(same "$(pfctl -s info 2>/dev/null | head -1 | cut -d' ' -f1-2)" "$PF")" "$(pfctl -s info 2>/dev/null | head -1)"
check "wake time: the pf token is gone" "$(same "$(tokens)" "$TOKENS")" "$(tokens) tokens"
check "wake time: no rules and no pipes" "$(same "$( { pfctl -a $ANCHOR -s rules; pfctl -a $ANCHOR -s dummynet; dnctl list | grep -E '^0*420[12]:'; } 2>/dev/null | wc -l | tr -d ' ')" 0)" "some are left"
rm -f /tmp/poorrichard-unlock

say "== 6. uninstall during the restrictions"
night '[["disconnect",60,1],["blockSites",60,1]]' '{"siteGroups": ["video"]}'
check "no network before" "$(fails https://www.wikipedia.org)" "a site opened"
scripts/uninstall.sh --test --approved > /dev/null 2>&1
check "uninstall: the network works, and the hosts file is the same" "$([ "$(opens https://www.wikipedia.org)" = yes ] && cmp -s "$T/hosts" /etc/hosts && echo yes || echo no)" "not reverted"
say "failures: $(grep -c '^FAIL' "$LOG")"
