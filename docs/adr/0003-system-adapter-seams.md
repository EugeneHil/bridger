# ADR-0003. System adapters behind narrow seams and a status-only provider channel

Status: accepted

## Context

- Only the packet tunnel extension may run the engine, and the host should
  never hold key material. The WireGuardKit revision pinned by ADR-0002
  exposes neither a wg-quick parser nor a handshake query: its only runtime
  accessor, `getRuntimeConfiguration`, returns a dump that includes the
  private and preshared keys.
- `NETunnelProviderManager` and `SecItem` calls need the Network Extension
  entitlement and a signed access group. They cannot run in unit tests or in
  unsigned builds, and `NETunnelProviderManager` is not `Sendable` under
  Swift 6.

## Decision

1. The provider is the only process that touches the engine. The host asks
   for status through `NETunnelProviderSession.sendProviderMessage` with
   one message, `TunnelProviderMessage.lastHandshake`. The provider parses
   the engine's runtime dump inside the extension (`RuntimeHandshake`) and
   answers with eight bytes: the timestamp, or nothing.
2. Adapters sit between the domain ports (`ProfileSecretStoring`,
   `TunnelPreferencesStoring`, `TunnelSystemObserving`,
   `TunnelProviderControlling`) and narrow system seams (`KeychainClient`,
   `TunnelSystemCalling`) that exchange `Sendable` values only. Tests drive
   the adapters through fakes of the seams; the production seam
   implementations are the only lines no unit test executes.
3. Duplicates of the app's one configuration are reconciled through the
   `TunnelSystemCalling` seam: `loadOwnedRecords` enumerates every owned
   configuration as a `Sendable` record and `removeOwnedRecords(at:)`
   retires positions of that same load, because `NETunnelProviderManager`
   itself is not `Sendable` and cannot cross the seam. The reconciliation
   policy lives in the tested adapter (a save keeps exactly the saved
   record, collapsing identical duplicates onto the first; a confirmed
   removal retires every owned configuration), while the positional
   production wrapper stays thin and waits for the signed-host checks like
   the other seam implementations.
4. A Keychain reference is the item's random account name rather than a
   persistent reference, which a Keychain restore can invalidate. Items are
   `AfterFirstUnlockThisDeviceOnly` under
   `<AppIdentifierPrefix>com.eugenehil.bridger.shared`; the prefix is read
   from the bundle at runtime, so no Team ID is compiled in. The matching
   entitlements wait for the owner's signing decisions.
5. A failed operation is reported as a permission denial only for the
   system's own codes: `NEVPNError.configurationDisabled` and the tunnel
   manager's historical permission-denied domain and code.

## Consequences

Domain behaviour stays unit-tested without a signed host. The cost is that
the seam implementations (thin `SecItem` and `NETunnelProviderManager`
wrappers) are verified only by the signed-host checks in the plan. The
provider stays callback-based at the platform boundary: its packet pump is
an immutable object because the system's completion handler is `@Sendable`
and offers no cancellation. If a later WireGuardKit revision gains a
handshake accessor, `RuntimeHandshake` changes and the host does not.
