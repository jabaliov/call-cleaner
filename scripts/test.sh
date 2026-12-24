#!/bin/zsh
# Runs the unit tests.
set -euo pipefail
cd "${0:A:h}/.."
xcodebuild -project CallCleaner.xcodeproj -scheme CallCleaner -derivedDataPath build/dd -destination 'platform=macOS' test | grep -E 'error:|✘|Test run|\*\* TEST'
