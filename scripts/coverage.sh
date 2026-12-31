#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

mise exec -- tuist generate --no-open
mkdir -p build
report_dir=$(mktemp -d "$PWD/build/coverage.XXXXXXXX")

xcodebuild test -project Bridger.xcodeproj -scheme BridgerTests \
  -configuration Debug -destination 'platform=macOS' -derivedDataPath build/tests \
  -enableCodeCoverage YES -resultBundlePath "$report_dir/BridgerTests.xcresult" \
  CODE_SIGNING_ALLOWED=NO
xcrun xccov view --report --json "$report_dir/BridgerTests.xcresult" > "$report_dir/coverage.json"
python3 -I -B scripts/coverage_gate.py --min 80 --exclude "[Ee]xternal/" --exclude "/UI/" "$report_dir/coverage.json"
