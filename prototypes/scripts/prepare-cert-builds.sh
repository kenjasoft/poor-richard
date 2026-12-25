#!/bin/bash
# Makes two different builds that have the same local self-signed certificate.
# The certificate lives in a temporary keychain with a private HOME, so the user's keychains do not change.
set -eu
cd "$(dirname "$0")/.."; ROOT=$PWD; O=$ROOT/build/cert
# A new certificate makes the old permission record invalid, so keep the existing builds. Use --force to replace them.
[ -d "$O/v1.app" ] && [ -d "$O/v2.app" ] && [ "${1:-}" != --force ] && exit 0
rm -rf "$O"; mkdir -p "$O"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; mkdir -p "$T/Library/Keychains" "$T/Library/Preferences"
printf '[req]\ndistinguished_name=dn\nx509_extensions=v3\nprompt=no\n[dn]\nCN=Poor Richard Local Build\n[v3]\nbasicConstraints=critical,CA:false\nkeyUsage=critical,digitalSignature\nextendedKeyUsage=critical,codeSigning\n' > "$T/c.cnf"
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$T/c.cnf" -keyout "$T/k.pem" -out "$T/c.pem" 2>/dev/null
/usr/bin/openssl pkcs12 -export -inkey "$T/k.pem" -in "$T/c.pem" -out "$T/c.p12" -passout pass:probe
SHA=$(/usr/bin/openssl x509 -in "$T/c.pem" -noout -fingerprint -sha1 | sed 's/.*=//;s/://g')
export HOME=$T CFFIXED_USER_HOME=$T; K=$T/Library/Keychains/probe.keychain-db
security create-keychain -p probe "$K"; security unlock-keychain -p probe "$K"; security list-keychains -d user -s "$K"
security import "$T/c.p12" -k "$K" -P probe -T /usr/bin/codesign >/dev/null
security set-key-partition-list -S apple-tool:,apple: -s -k probe "$K" >/dev/null 2>&1
for n in 1 2; do
  A=$O/v$n.app; cp -R build/PRProbe.app "$A"
  plutil -replace CFBundleIdentifier -string com.kenjasoft.poorrichard.certprobe "$A/Contents/Info.plist"
  plutil -replace CFBundleName -string PRProbeCert "$A/Contents/Info.plist"
  plutil -replace CFBundleVersion -string $n "$A/Contents/Info.plist"
  codesign -f -s "$SHA" "$A" 2>/dev/null; codesign -d -r- "$A" 2>&1 | grep designated; codesign -dvvv "$A" 2>&1 | grep ^CDHash
done
security delete-keychain "$K"
