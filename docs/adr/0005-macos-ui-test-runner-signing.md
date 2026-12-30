# ADR-0005: macOS UI tests run with the default Debug signing

## Status

Accepted (2026-12-17)

## Context

The UI tests must run against the unsigned macOS host the same way the iOS
suite runs against the iPhone simulator, so the dashboard can be exercised
without the owner's signing identifiers. Xcode builds the UI test runner
from the system's `XCTRunner` template, and on macOS a runner that cannot
establish its automation connection dies before the first test.

Two overrides that work on the iOS simulator both break the macOS runner:

- `CODE_SIGNING_ALLOWED=NO` produces a fully unsigned runner; the kernel
  kills it at launch ("Test crashed with signal kill before establishing
  connection").
- `CODE_SIGN_IDENTITY=-` re-signs the runner ad hoc but strips the
  XCTRunner's Automation entitlements (the `com.apple.axserver` mach
  lookup among them); the launch fails the same way.

## Decision

`scripts/ui_tests.sh --macos` passes no signing overrides at all. The Debug
default on macOS ("Sign to Run Locally") signs ad hoc while preserving the
runner's entitlements, so the runner starts and the suite runs
certificate-free.

The runner still reads the accessibility hierarchy without a TCC grant, but
posting clicks and keystrokes requires the system Accessibility permission.
Tests that post events call `AXIsProcessTrusted()` and skip with that
reason; a runner granted the permission exercises them unchanged.

## Consequences

- The macOS UI suite runs unattended and unsigned, like the simulator suite.
- A local run needs no certificate; CI needs no additional secrets.
- The interaction tests stay skipped until the owner grants the runner the
  Accessibility permission; the skip is recorded per test, never a silent
  pass.
- If Xcode changes how the Debug default signs the runner, the failure
  signature is the early-exit crash above; revisit this record first.

<!-- ci-path-filter probe: documentation-only pull request, safe to close without merging. -->
