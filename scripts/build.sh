#!/bin/zsh
# Builds build/CallCleaner.zip and its checksum. "--install" also copies the app to /Applications.
set -euo pipefail
cd "${0:A:h}/.."
DIR="${CALLCLEANER_SIGNING_DIR:-$HOME/Library/Application Support/CallCleanerSigning}"
APP="build/dd/Build/Products/Release/Call Cleaner.app"
xcodebuild -quiet -project CallCleaner.xcodeproj -scheme CallCleaner -configuration Release -derivedDataPath build/dd \
  -destination 'generic/platform=macOS' ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO \
  OTHER_SWIFT_FLAGS="-file-prefix-map ${(q)PWD}=." build
# Remove debug symbols: they contain the builder's folder names.
strip -S -x "$APP/Contents/MacOS/Call Cleaner"
if grep -rqaF "$HOME" "$APP"; then echo "The app contains your home folder path. Stopped."; exit 1; fi
if [[ -f "$DIR/signing.keychain-db" ]]; then
  K="$DIR/signing.keychain-db"
  security unlock-keychain -p "$(<"$DIR/password")" "$K"
  ID=$(security find-certificate -c "Call Cleaner Signing" -Z "$K" | awk '/SHA-1/{print $NF}')
  # codesign only looks in the search list, so add the keychain for a moment and then restore the list.
  OLD=("${(@f)$(security list-keychains -d user | sed -E 's/^ *"(.*)"$/\1/')}")
  trap 'security list-keychains -d user -s "${OLD[@]}"' EXIT
  security list-keychains -d user -s "${OLD[@]}" "$K"
  codesign --force --options runtime --timestamp=none --entitlements Resources/CallCleaner.entitlements --keychain "$K" -s "$ID" "$APP"
else
  codesign --force --options runtime --entitlements Resources/CallCleaner.entitlements -s - "$APP"
  echo "No signing certificate, so this copy is signed ad hoc and loses its permissions on every rebuild. See scripts/setup-signing.sh."
fi
codesign --verify --strict --deep "$APP"
rm -f build/CallCleaner.zip
touch "$APP"  # a new date makes macOS refresh the icon after an update
ditto -c -k --norsrc --noextattr --keepParent "$APP" build/CallCleaner.zip
(cd build && shasum -a 256 CallCleaner.zip > CallCleaner.zip.sha256 && cat CallCleaner.zip.sha256)
if [[ "${1:-}" == --install ]]; then
  osascript -e 'tell application id "io.github.jabaliov.callcleaner" to quit' 2>/dev/null || true
  for _ in {1..20}; do pgrep -xq "Call Cleaner" || break; sleep 0.5; done
  rm -rf "/Applications/Call Cleaner.app"; ditto "$APP" "/Applications/Call Cleaner.app"
  for _ in 1 2 3 4 5; do open "/Applications/Call Cleaner.app" 2>/dev/null && break; sleep 1; done  # macOS can refuse just after a quit
fi
