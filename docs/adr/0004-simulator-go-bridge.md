# ADR-0004. Simulator builds of the Go bridge need one more vendored line

Status: accepted

## Context

ADR-0002 vendors WireGuardKit and builds its Go bridge from Xcode script
phases. The UI tests (and any simulator run) build the tunnel extension for
`iphonesimulator`, but the vendored bridge Makefile maps only `macosx` and
`iphoneos` to a `GOOS`: a simulator build left `GOOS` empty, Go fell back to
`darwin`, and linking failed with `_darwin_arm_init_thread_exception_port`
undefined — the darwin-flavored archive references the iOS-device symbol
that the simulator SDK's libSystem does not export, while a `GOOS=ios`
archive defines and resolves it internally (verified with an `nm` probe of
both c-archives).

## Decision

Add one line to the vendored Makefile, `GOOS_iphonesimulator := ios`, as a
second documented local patch (PROVENANCE.md). No shim, no build-script
change: with `GOOS=ios`, cgo compiles the iOS flavor of the bridge, whose
own object defines the symbol, and the linker resolves the references
inside the archive. The simulator slice is used for UI tests only; the
engine start itself stays a signed-host check, and a simulator run closes
no device checkbox.

## Consequences

Simulator builds of both hosts link the Go bridge, which the UI tests need.
The cost is a second patch to reapply when refreshing the vendored revision;
the refresh procedure in PROVENANCE.md already lists them. If upstream ever
ships a simulator-capable Makefile, this patch and ADR-0002's header patch
can be dropped together by superseding ADR-0002.
