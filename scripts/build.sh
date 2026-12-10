#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

mise exec -- tuist generate --no-open
xcodebuild build -project Bridger.xcodeproj -scheme Bridger-iOS \
  -configuration Debug -destination 'generic/platform=iOS' -derivedDataPath build/ios \
  CODE_SIGNING_ALLOWED=NO
xcodebuild build -project Bridger.xcodeproj -scheme Bridger-macOS \
  -configuration Debug -destination 'platform=macOS' -derivedDataPath build/macos \
  CODE_SIGNING_ALLOWED=NO
