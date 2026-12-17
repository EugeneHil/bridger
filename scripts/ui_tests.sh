#!/usr/bin/env bash
# Runs the UI tests in the iOS Simulator: boots one available iPhone,
# waits for the boot to settle, runs the BridgerUITests scheme, and shuts
# the simulator down. Called by CI's macos-ui-tests job; a simulator run
# still closes no device checkbox in the plan.
set -euo pipefail
cd "$(dirname "$0")/.."

# Pick one available iPhone by UDID: a name-only destination means the
# latest runtime, and the named device may exist only on an older one.
line=$(xcrun simctl list devices available | grep -E '^    iPhone .* \(.*\)' | head -1)
udid=$(echo "$line" | grep -oE '\([0-9A-F-]{36}\)' | tr -d '()')
name=$(echo "$line" | sed -E 's/^    //; s/ \(.*//')
if [ -z "$udid" ]; then
    echo "error: no available iPhone simulator found" >&2
    exit 1
fi
echo "UI tests on simulator: $name ($udid)"

xcrun simctl boot "$udid" 2>/dev/null || true
# A just-booted device answers the first interactions flakily; bootstatus
# blocks until the boot settles, and returns immediately on an already
# booted device.
xcrun simctl bootstatus "$udid" -b
shutdown() {
    xcrun simctl shutdown "$udid" 2>/dev/null || true
}
trap shutdown EXIT

mise exec -- tuist generate --no-open
xcodebuild test -project Bridger.xcodeproj -scheme BridgerUITests \
    -configuration Debug -destination "id=$udid" \
    -derivedDataPath build/uitests CODE_SIGNING_ALLOWED=NO
