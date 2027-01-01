#!/usr/bin/env bash
# CI runs both suites: the iOS suite on an available iPhone simulator
# by default, and the host suite with --macos. Simulator runs close no
# device checks.
set -euo pipefail
cd "$(dirname "$0")/.."

if [ "${1:-}" = "--macos" ]; then
    echo "UI tests on macOS host"
    mise exec -- tuist generate --no-open
    # No signing overrides here: the runner needs its Automation
    # entitlements preserved, and the Debug default (Sign to Run Locally)
    # keeps them while staying certificate-free.
    xcodebuild test -project Bridger.xcodeproj -scheme BridgerUITestsMac \
        -configuration Debug -destination 'platform=macOS' \
        -derivedDataPath build/uitests-macos
    exit 0
fi

if [ $# -gt 0 ]; then
    echo "error: unknown argument '$1' (supported: --macos)" >&2
    exit 2
fi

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
