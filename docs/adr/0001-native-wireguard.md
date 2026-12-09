# ADR-0001. Native WireGuard client and Guardian engineering baseline

Status: accepted

## Context

The existing VPS runs WireGuard. Bridgewright needs a common client implementation for two Apple platforms and the Guardian family's development standards.

## Decision

Use SwiftUI, Network Extension, device Keychain and the official WireGuardKit with its Go bridge. Pin the verified revision when creating the native targets. Generate projects with Tuist. Reuse Guardian quality tooling and its versioned design tokens. Keep platform signing and extension packaging decisions in separate ADRs during the first milestone.

## Consequences

The app owns profile lifecycle and presentation. WireGuardKit supplies the protocol engine. Signed physical-device verification requires a Mac, signing access and a distinct peer for each device. Record future dependency additions or changes of architectural direction in a numbered ADR with context, decision and consequences.
