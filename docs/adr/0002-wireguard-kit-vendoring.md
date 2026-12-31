# ADR-0002. Vendored WireGuardKit with a local Go bridge build

Status: accepted

## Context

ADR-0001 pins the official WireGuardKit. Upstream has had no commits since
February 2023 and no longer builds with current toolchains:

- The `swift-tools-version:5.3` package manifest of the final tag
  `1.0.16-27` (`2fec12a6`) uses platform constants (`.macOS(.v12)`,
  `.iOS(.v15)`) that current Swift Package Manager rejects, so the package
  cannot even resolve.
- `WireGuardKitC.h` uses the BSD typedefs `u_char`, `u_int16_t` and
  `u_int32_t` without including `<sys/types.h>`. Current SDKs no longer
  expose these transitively, so building the module's precompiled header
  fails on current Xcode (Xcode 27.0 verified). A bridging header on the
  consuming target does not help (the C module builds standalone), and
  disabling explicit modules does not reach Swift package targets.

WireGuardKit's Go bridge cannot be built by Swift Package Manager at all;
upstream's guide requires a hand-built `libwg-go.a` per platform.

## Decision

1. Vendor WireGuardKit into `external/wireguard-apple` as a path-based Swift
   package at upstream revision `ccc7472f` (the tag's parent; the package
   sources differ only in copyright comments). The manifest is rewritten for
   current tools; `PROVENANCE.md` records the exact revision, the diff and
   the refresh procedure.
2. Apply one local patch: `WireGuardKitC.h` includes `<sys/types.h>` so the
   header is self-contained under explicit modules.
3. Build the Go bridge out of band: every target that links WireGuardKit
   runs `scripts/build-wireguard-go-bridge.sh` as a pre-build script phase.
   The script drives the vendored upstream `Makefile` (`libwg-go.a` plus the
   Go runtime patch), serializes concurrent targets through a lock in the
   shared products directory, verifies the runtime patch landed, and finds
   Go through the version pinned in `mise.toml` (`GO_BIN_DIR` overrides).
   Targets resolve `-lwg-go` via `LIBRARY_SEARCH_PATHS =
   $(CONFIGURATION_BUILD_DIR)`.
4. Vendored sources are exempt from the repository's lint and coverage
   gates: SwiftLint/SwiftFormat never include `external/`, and the coverage
   gate excludes `external/` paths.

## Consequences

Clean clones and CI reproduce the build without patching a package checkout
at build time, and Xcode cannot discard the fix by re-resolving packages.
The cost is drift from upstream: refreshing means re-extracting a new
revision, reapplying the documented patch and re-verifying; record that in
`PROVENANCE.md` and supersede this ADR if the integration model changes.
The pin remains the official revision, satisfying ADR-0001; if upstream
resumes maintenance and supports current toolchains, prefer returning to a
URL-pinned dependency. Third-party code inside `external/` predates Swift 6
strict concurrency and is excluded from repository linting by design.
