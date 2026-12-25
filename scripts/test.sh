#!/bin/zsh
# Runs the unit tests. If something fails, shows why; the full log is in build/test.log.
set -euo pipefail
cd "${0:A:h}/.."
mkdir -p build
CODE=0
xcodebuild -project CallCleaner.xcodeproj -scheme CallCleaner -derivedDataPath build/dd -destination 'platform=macOS' test > build/test.log 2>&1 || CODE=$?
grep -E 'error:|✘|Test run|\*\* TEST' build/test.log || true
if (( CODE )); then
  # A compiler crash has no "error:" line, only a stack dump that names the place.
  grep -E '^[0-9]+\.|Stack dump|Assertion|signal|While ' build/test.log | cut -c1-600 | head -40 || true
fi
exit $CODE
