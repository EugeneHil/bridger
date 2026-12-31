#!/usr/bin/env bash
# Builds WireGuardKit's Go bridge (libwg-go.a) for the Xcode target running this
# script. WireGuardKit cannot build the bridge itself, so every target that links
# it runs this script before compiling sources. See docs/adr/0002-wireguardkit-go-bridge.md.
set -euo pipefail

for setting in BUILD_DIR CONFIGURATION_BUILD_DIR CONFIGURATION_TEMP_DIR SDKROOT; do
    if [ -z "${!setting:-}" ]; then
        echo "error: $setting is not set; Xcode build phases provide it" >&2
        exit 1
    fi
done

# GO_BIN_DIR selects the only toolchain consulted: falling back to PATH could
# build with another Go than the one asked for. Otherwise prefer the Go version
# pinned in mise.toml, which Xcode may not have on PATH, before falling back to PATH.
root=${SRCROOT:-$(cd "$(dirname "$0")/.." && pwd)}
mise_bin=$(command -v mise || true)
[ -n "$mise_bin" ] || for candidate in /opt/homebrew/bin/mise "$HOME/.local/bin/mise"; do
    if [ -x "$candidate" ]; then mise_bin=$candidate; break; fi
done
if [ -n "${GO_BIN_DIR:-}" ]; then
    if [ ! -x "$GO_BIN_DIR/go" ]; then
        echo "error: no Go in GO_BIN_DIR ($GO_BIN_DIR). Point it at a directory that holds go, or unset it." >&2
        exit 1
    fi
    PATH="$GO_BIN_DIR:$PATH"
elif [ -n "$mise_bin" ]; then
    if go_dir=$(cd "$root" && "$mise_bin" exec -- sh -c 'command -v go' 2>/dev/null); then
        PATH="${go_dir%/*}:$PATH"
    fi
fi
if ! command -v go >/dev/null 2>&1; then
    echo "error: Go is not installed. Run \`mise install\` in $root or set GO_BIN_DIR." >&2
    exit 1
fi

# WireGuardKit is vendored at a pinned upstream revision (ADR-0002).
checkout="$root/external/wireguard-apple/Sources/WireGuardKitGo"
if [ ! -d "$checkout" ]; then
    echo "error: the vendored wireguard-apple bridge sources were not found at $checkout" >&2
    exit 1
fi

# Targets of one platform share a products directory, so only one may write the bridge.
mkdir -p "$CONFIGURATION_BUILD_DIR"
lock="$CONFIGURATION_BUILD_DIR/wireguard-go-bridge.lock"
until mkdir "$lock" 2>/dev/null; do
    if [ "$SECONDS" -ge 900 ]; then
        echo "error: timed out waiting for $lock; delete it if no build is running" >&2
        exit 1
    fi
    sleep 1
done
trap 'rmdir "$lock"' EXIT
trap 'exit 1' HUP INT TERM

make -C "$checkout" build version-header

# The Makefile patches Go's runtime so that timers account for time spent
# asleep. It forces the patch in, so confirm that it really landed.
goroot="$CONFIGURATION_TEMP_DIR/wireguard-go-bridge/goroot/src/runtime"
for file in sys_darwin.go sys_darwin_amd64.s sys_darwin_arm64.s; do
    if ! grep -q 'libc_mach_continuous_time' "$goroot/$file"; then
        echo "error: WireGuardKit's Go runtime patch did not apply to $(go version | awk '{print $3}'); use the Go version pinned in mise.toml" >&2
        exit 1
    fi
done

echo "WireGuardKit Go bridge: $(go version | awk '{print $3}') for ${PLATFORM_NAME:-$SDKROOT} -> $CONFIGURATION_BUILD_DIR/libwg-go.a"
