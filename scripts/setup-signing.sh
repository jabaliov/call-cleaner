#!/bin/zsh
# Creates a self-signed certificate so that macOS keeps the app's permissions between builds.
# It lives in its own keychain file, outside this repository. Run it once per Mac.
set -euo pipefail
DIR="${CALLCLEANER_SIGNING_DIR:-$HOME/Library/Application Support/CallCleanerSigning}"
[[ -f "$DIR/signing.keychain-db" ]] && { echo "Already set up in $DIR"; exit 0; }
umask 077
mkdir -p "$DIR"; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
openssl rand -hex 24 > "$DIR/password"
PASS=$(<"$DIR/password")
/usr/bin/openssl req -x509 -newkey rsa:3072 -sha256 -days 7300 -nodes -keyout "$T/key.pem" -out "$T/cert.pem" -subj "/CN=Call Cleaner Signing" \
  -addext "keyUsage=critical,digitalSignature" -addext "extendedKeyUsage=critical,codeSigning" -addext "basicConstraints=critical,CA:false" 2>/dev/null
/usr/bin/openssl pkcs12 -export -inkey "$T/key.pem" -in "$T/cert.pem" -out "$T/id.p12" -passout "pass:$PASS"
security create-keychain -p "$PASS" "$DIR/signing.keychain-db"
security set-keychain-settings "$DIR/signing.keychain-db"
security import "$T/id.p12" -k "$DIR/signing.keychain-db" -P "$PASS" -T /usr/bin/codesign >/dev/null
security set-key-partition-list -S apple-tool:,apple: -s -k "$PASS" "$DIR/signing.keychain-db" >/dev/null
echo "Created $DIR. Back it up: updates signed with a different certificate are refused by the app."
