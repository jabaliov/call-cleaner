#!/bin/bash
# Installs the latest Call Cleaner release in /Applications.
# Nothing is installed unless the checksum and the signing certificate both match.
set -euo pipefail

main() {
  local base="https://github.com/jabaliov/call-cleaner/releases/latest/download"
  local cert="b1ebc3dba9d2522dc33b817d3499e514efd67ff5"
  local app="/Applications/Call Cleaner.app"

  [[ "$(uname)" == Darwin ]] || { echo "Call Cleaner is a Mac app."; exit 1; }
  local major; major=$(sw_vers -productVersion | cut -d. -f1)
  (( major >= 26 )) || { echo "Call Cleaner needs macOS 26 or later. This Mac has $(sw_vers -productVersion)."; exit 1; }

  tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
  echo "Downloading Call Cleaner..."
  curl -fsSL --proto '=https' "$base/CallCleaner.zip" -o "$tmp/CallCleaner.zip"
  curl -fsSL --proto '=https' "$base/CallCleaner.zip.sha256" -o "$tmp/CallCleaner.zip.sha256"

  echo "Checking the download..."
  (cd "$tmp" && shasum -a 256 -c CallCleaner.zip.sha256 >/dev/null) || { echo "The checksum doesn't match. Nothing was installed."; exit 1; }
  ditto -x -k "$tmp/CallCleaner.zip" "$tmp/app"
  codesign --verify --strict --deep -R="identifier \"io.github.jabaliov.callcleaner\" and certificate leaf = H\"$cert\"" "$tmp/app/Call Cleaner.app" \
    || { echo "The signature doesn't match. Nothing was installed."; exit 1; }

  if pgrep -xq "Call Cleaner"; then osascript -e 'tell application id "io.github.jabaliov.callcleaner" to quit' >/dev/null 2>&1 || true; for _ in $(seq 20); do pgrep -xq "Call Cleaner" || break; sleep 0.5; done; sleep 1; fi
  rm -rf "$app"
  ditto "$tmp/app/Call Cleaner.app" "$app"
  touch "$app"  # makes macOS refresh the icon
  echo "Installed. Opening Call Cleaner..."
  for _ in 1 2 3 4 5; do open "$app" 2>/dev/null && break; sleep 1; done  # macOS can refuse just after a quit
}
main
