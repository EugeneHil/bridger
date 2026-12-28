import Foundation
import NetworkExtension

/// `TunnelSystemCalling` over `NETunnelProviderManager`. Every call reloads
/// the saved configurations and picks the one whose provider is this app's
/// tunnel extension, so the app never touches a VPN it does not own.
final class NETunnelProviderCalls: TunnelSystemCalling {
    /// The system requires a server address and shows it in Settings; the
    /// real endpoint stays in the Keychain-protected profile.
    private static let unspecifiedServer = "Unspecified"

    private let providerIdentifier: String

    init(providerIdentifier: String) {
        self.providerIdentifier = providerIdentifier
    }

    var statusChanges: AsyncStream<Void> {
        AsyncStream { continuation in
            let observer = Task {
                let notifications = NotificationCenter.default.notifications(named: .NEVPNStatusDidChange)
                for await _ in notifications {
                    continuation.yield()
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in observer.cancel() }
        }
    }

    func loadRecord() async throws -> SystemTunnelRecord? {
        try await Self.record(ownedManagers().first)
    }

    func save(_ record: SystemTunnelRecord) async throws {
        let manager = try await ownedManagers().first ?? NETunnelProviderManager()
        manager.protocolConfiguration = Self.makeProviderProtocol(
            providerIdentifier: providerIdentifier,
            reference: record.profileReference
        )
        manager.localizedDescription = record.displayName ?? "Bridger"
        manager.isEnabled = true
        try await manager.saveToPreferences()
    }

    func loadOwnedRecords() async throws -> [SystemTunnelRecord] {
        // Every owned manager matches through its protocol configuration,
        // so the record mapping cannot drop one.
        try await ownedManagers().compactMap(Self.record(_:))
    }

    func removeOwnedRecords(at positions: IndexSet) async throws {
        // Positions address the most recent load; the local array never
        // changes while the loop removes, so every position stays valid.
        let managers = try await ownedManagers()
        for position in positions where managers.indices.contains(position) {
            try await managers[position].removeFromPreferences()
        }
    }

    func status() async -> NEVPNStatus {
        let manager = await (try? ownedManagers())?.first
        return (manager?.connection as? NETunnelProviderSession)?.status ?? .invalid
    }

    func start() async throws {
        guard let manager = try await ownedManagers().first else { throw TunnelSystemCallError.configurationMissing }
        // Reload so the session is attached before it is started.
        try await manager.loadFromPreferences()
        let session = try Self.session(of: manager)
        try session.startTunnel(options: nil)
    }

    func stop() async {
        let manager = await (try? ownedManagers())?.first
        (manager?.connection as? NETunnelProviderSession)?.stopTunnel()
    }

    func send(_ message: Data) async -> Data? {
        let manager = await (try? ownedManagers())?.first
        let session = manager.flatMap { $0.connection as? NETunnelProviderSession }
        guard let session, session.status == .connected else { return nil }
        return await withCheckedContinuation { (continuation: CheckedContinuation<Data?, Never>) in
            do {
                try session.sendProviderMessage(message) { reply in
                    continuation.resume(returning: reply)
                }
            } catch {
                continuation.resume(returning: nil)
            }
        }
    }

    /// The tunnel protocol pointing at this app's extension and carrying the
    /// Keychain reference. The system requires a server address and shows it
    /// in Settings; the real endpoint stays in the Keychain-protected
    /// profile. A plain model object, safe to build without a signed host.
    static func makeProviderProtocol(providerIdentifier: String, reference: Data?) -> NETunnelProviderProtocol {
        let tunnel = NETunnelProviderProtocol()
        tunnel.providerBundleIdentifier = providerIdentifier
        tunnel.providerConfiguration = Self.providerConfiguration(reference: reference)
        tunnel.serverAddress = Self.unspecifiedServer
        return tunnel
    }

    /// Every saved configuration owned by the tunnel extension, in the
    /// system's order. Duplicates of one configuration can exist after an
    /// interrupted save; the adapter reconciles them.
    private func ownedManagers() async throws -> [NETunnelProviderManager] {
        try await NETunnelProviderManager.loadAllFromPreferences().filter {
            ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == providerIdentifier
        }
    }

    /// The provider session of a loaded manager; the system refuses to
    /// start anything without a usable configuration.
    private static func session(of manager: NETunnelProviderManager) throws -> NETunnelProviderSession {
        guard let session = manager.connection as? NETunnelProviderSession else {
            throw TunnelSystemCallError.configurationMissing
        }
        return session
    }

    private static func record(_ manager: NETunnelProviderManager?) -> SystemTunnelRecord? {
        guard let manager else { return nil }
        let configuration = (manager.protocolConfiguration as? NETunnelProviderProtocol)?.providerConfiguration
        return SystemTunnelRecord(
            profileReference: TunnelBootstrap.profileReference(inProviderConfiguration: configuration),
            displayName: manager.localizedDescription
        )
    }

    private static func providerConfiguration(reference: Data?) -> [String: Any] {
        var configuration = [String: Any]()
        if let reference {
            configuration[TunnelBootstrap.profileReferenceKey] = reference
        }
        return configuration
    }
}

enum TunnelSystemCallError: Error {
    /// No saved configuration belongs to this app's tunnel extension.
    case configurationMissing
}
