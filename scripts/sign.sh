#!/bin/bash
# Signs an app or a program with a local certificate that stays the same on this Mac, so macOS keeps the privacy permissions after an update.
# Usage: scripts/sign.sh path
#
# The certificate and its keychain stay in one private folder. codesign uses this folder as its HOME,
# so the script never changes the user's own keychains.
set -euo pipefail
umask 077
APP=$1
KEEP="$HOME/Library/Application Support/PoorRichard/signing"
KEYCHAIN="$KEEP/Library/Keychains/build.keychain-db"
CERT="$KEEP/cert.pem"
IS_NEW=no

if [ ! -f "$KEYCHAIN" ]; then
  IS_NEW=yes
  mkdir -p "$KEEP/Library/Keychains" "$KEEP/Library/Preferences"
  printf '%s\n' '[req]' 'distinguished_name = name' 'x509_extensions = usage' 'prompt = no' \
    '[name]' 'CN = Poor Richard Local Build' \
    '[usage]' 'basicConstraints = critical, CA:false' 'keyUsage = critical, digitalSignature' \
    'extendedKeyUsage = critical, codeSigning' > "$KEEP/request.cnf"
  /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 7300 -config "$KEEP/request.cnf" \
    -keyout "$KEEP/key.pem" -out "$CERT" 2>/dev/null
  /usr/bin/openssl pkcs12 -export -inkey "$KEEP/key.pem" -in "$CERT" -out "$KEEP/identity.p12" -passout pass:local
  # A permission that belongs to another certificate blocks a new permission request.
  tccutil reset Accessibility com.kenjasoft.poorrichard >/dev/null 2>&1 || true
  echo "Made a local signing certificate."
fi

HASH=$(/usr/bin/openssl x509 -in "$CERT" -noout -fingerprint -sha1 | sed 's/.*=//; s/://g')
export HOME="$KEEP" CFFIXED_USER_HOME="$KEEP"
if [ "$IS_NEW" = yes ]; then
  security create-keychain -p local "$KEYCHAIN"
  security list-keychains -d user -s "$KEYCHAIN"
  security unlock-keychain -p local "$KEYCHAIN"
  security import "$KEEP/identity.p12" -k "$KEYCHAIN" -P local -T /usr/bin/codesign >/dev/null
  security set-key-partition-list -S apple-tool:,apple: -s -k local "$KEYCHAIN" >/dev/null 2>&1
fi
security unlock-keychain -p local "$KEYCHAIN"
# The hardened runtime stops other code from entering the process.
codesign --force --options runtime --sign "$HASH" "$APP" 2>/dev/null
codesign --verify --strict "$APP"
