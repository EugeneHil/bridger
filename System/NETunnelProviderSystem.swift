import NetworkExtension

/// One saved VPN configuration, reduced to what the app reads from it.
struct SystemTunnelRecord: Equatable, Sendable {
    var profileReference: Data?
    var displayName: String?
}

/// The NetworkExtension calls behind the system adapters, bound to this
/// app's tunnel extension. The production implementation wraps
/// `NETunnelProviderManager`; tests substitute a fake because the real calls
/// need the Network Extension entitlement.
protocol TunnelSystemCalling: Sendable {
    /// The saved configuration owned by the tunnel extension, if any.
    func loadRecord() async throws -> SystemTunnelRecord?
    /// Creates or updates that configuration. Saving may raise the system
    /// VPN permission prompt.
    func save(_ record: SystemTunnelRecord) async throws
    /// Every saved configuration owned by the tunnel extension, in the
    /// system's order. More than one can exist after an interrupted save.
    func loadOwnedRecords() async throws -> [SystemTunnelRecord]
    /// Removes the owned configurations at the given positions of the most
    /// recent `loadOwnedRecords` result. Positions are only meaningful
    /// against that result, so callers use them immediately after a load.
    func removeOwnedRecords(at positions: IndexSet) async throws
    /// The provider session's status, `.invalid` when nothing is saved.
    func status() async -> NEVPNStatus
    func start() async throws
    func stop() async
    /// Sends a message to the running provider; nil when it cannot answer.
    func send(_ message: Data) async -> Data?
    /// Signals whenever a VPN status may have changed.
    var statusChanges: AsyncStream<Void> { get }
}

/// The app's tunnel as the domain sees it: the saved configuration and the
/// provider session that starts, stops and queries it. System failures are
/// translated into the domain's vocabulary; a permission is reported as
/// denied only when the system itself said so.
struct NETunnelProviderSystem: TunnelPreferencesStoring, TunnelProviderControlling {
    let calls: any TunnelSystemCalling

    // MARK: - TunnelPreferencesStoring

    func savedProfileReference() async throws -> Data? {
        try await calls.loadRecord()?.profileReference
    }

    func savedDisplayName() async throws -> String? {
        try await calls.loadRecord()?.displayName
    }

    func saveProfile(reference: Data, displayName: String) async throws {
        let record = SystemTunnelRecord(profileReference: reference, displayName: displayName)
        do {
            try await calls.save(record)
            try await retireDuplicates(of: record)
        } catch {
            throw Self.isPermissionDenied(error) ? ProfileStoreError.permissionDenied : error
        }
    }

    func removeProfile() async {
        // A configuration the system no longer lists is already removed;
        // every duplicate must go, so a confirmed removal leaves nothing
        // owned. Best effort like the removal itself: a failed enumeration
        // leaves the configurations for the next removal.
        guard let owned = try? await calls.loadOwnedRecords() else { return }
        try? await calls.removeOwnedRecords(at: IndexSet(owned.indices))
    }

    /// After a successful save the system must carry exactly one owned
    /// configuration: the saved one. Duplicates from interrupted saves carry
    /// a different record and retire; duplicates identical to the saved
    /// record collapse onto the first. Best effort: the save itself has
    /// landed, so a failed reconciliation is not a save failure and whatever
    /// survives retires on the next save. A reload without the saved record
    /// means the preferences changed mid-flight and nothing may be removed.
    private func retireDuplicates(of saved: SystemTunnelRecord) async throws {
        guard let owned = try? await calls.loadOwnedRecords(), owned.contains(saved) else { return }
        var keptTheSavedRecord = false
        var stale = IndexSet()
        for (position, owned) in owned.enumerated() {
            if owned == saved, !keptTheSavedRecord {
                keptTheSavedRecord = true
            } else {
                stale.insert(position)
            }
        }
        try? await calls.removeOwnedRecords(at: stale)
    }

    // MARK: - TunnelProviderControlling

    func start() async throws {
        do {
            try await calls.start()
        } catch {
            throw Self.isPermissionDenied(error) ? TunnelControllerError.permissionDenied : .startFailed
        }
    }

    func stop() async {
        await calls.stop()
    }

    func requestHandshake() async -> HandshakeInfo {
        guard let reply = await calls.send(TunnelProviderMessage.lastHandshake.requestData) else {
            return .unavailable
        }
        return TunnelProviderMessage.handshake(fromReply: reply)
    }

    // MARK: - Status translation

    /// The settled state a status change announces, or nil while the system
    /// is still transitioning: the controller already carries the pending
    /// direction and must not lose it.
    static func change(from status: NEVPNStatus) -> TunnelSystemStatus? {
        switch status {
        case .connecting, .disconnecting:
            nil
        case .connected, .reasserting:
            .active
        case .invalid, .disconnected:
            .inactive
        @unknown default:
            nil
        }
    }

    /// The denial a refused permission prompt has always produced for the
    /// tunnel manager; the current SDK no longer names these constants.
    private static let managerDenialDomain = "NETunnelProviderManagerErrorDomain"
    private static let managerPermissionDenied = 1

    /// Whether the user or a device policy refused the VPN operation. Only
    /// the system's own denial codes count.
    static func isPermissionDenied(_ error: any Error) -> Bool {
        if let error = error as? NEVPNError {
            return error.code == .configurationDisabled
        }
        let nsError = error as NSError
        return nsError.domain == managerDenialDomain && nsError.code == managerPermissionDenied
    }

    private func ownedRecord() async throws -> SystemTunnelRecord? {
        try await calls.loadRecord()
    }
}

/// The system's view of the tunnel together with the stored profile the
/// controller shows next to it.
struct StoredProfileObserving: TunnelSystemObserving {
    let calls: any TunnelSystemCalling
    let store: ProfileStore

    func currentStatus() async -> TunnelSystemStatus {
        switch await calls.status() {
        case .connected, .reasserting, .disconnecting:
            .active
        case .invalid, .disconnected, .connecting:
            .inactive
        @unknown default:
            .inactive
        }
    }

    func statusStream() -> AsyncStream<TunnelSystemStatus> {
        AsyncStream { continuation in
            let consumer = Task {
                for await _ in calls.statusChanges {
                    let change = await NETunnelProviderSystem.change(from: calls.status())
                    if let change {
                        continuation.yield(change)
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in consumer.cancel() }
        }
    }

    /// The stored profile, or nil when nothing is saved; a failed read is
    /// thrown, never read as "nothing is saved".
    func savedProfile() async throws -> StoredProfile? {
        try await store.restore()
    }
}
