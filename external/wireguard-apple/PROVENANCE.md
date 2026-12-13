# WireGuardKit provenance

- Upstream: <https://git.zx2c4.com/wireguard-apple>
- Revision: `ccc7472fd7d1c7c19584e6a30c45a56b8ba57790` (the parent of the
  final release tag `1.0.16-27`; the tag's own package manifest no longer
  compiles with current Swift toolchains)
- Vendored on: 2026-12-13, via `git archive` of exactly this revision
- Files: `COPYING`, `Sources/WireGuardKit`, `Sources/WireGuardKitC`,
  `Sources/WireGuardKitGo`, plus this package manifest (written for the
  vendored copy; upstream's `swift-tools-version:5.3` manifest uses platform
  constants unavailable to current tools)

## Local modifications

- `Sources/WireGuardKitC/WireGuardKitC.h`: added `#include <sys/types.h>`.
  The header uses the BSD typedefs `u_char`, `u_int16_t` and `u_int32_t`
  without including the header that defines them, which fails under current
  SDKs ("declaration of 'u_int32_t' must be imported from module
  '_DarwinFoundation1.unsigned_types...'"). See ADR-0002.

Everything else is byte-identical to the upstream revision. The Go bridge is
not built by this manifest: `scripts/build-wireguard-go-bridge.sh` runs the
vendored `Makefile` from Xcode script phases and produces `libwg-go.a`, which
the `WireGuardKitGo` module links through its `link "wg-go"` directive.

To refresh the vendored copy, repeat the `git archive` extraction at a new
revision, reapply the documented patch, and update this file and ADR-0002.
