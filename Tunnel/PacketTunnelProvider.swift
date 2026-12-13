import NetworkExtension
import os

/// Minimal start/stop path. The provider resolves the saved Keychain
/// reference through the shared bootstrap contract and reports a precise
/// failure instead of raising a half-configured interface. Bringing the
/// WireGuard engine up arrives with the profile store work (plan task 2).
final class PacketTunnelProvider: NEPacketTunnelProvider {
    private static let log = Logger(subsystem: "com.eugenehil.bridger", category: "tunnel")

    /// Resolves a saved reference to the stored WireGuard configuration.
    /// The shared profile store replaces this placeholder.
    var secretResolver: (Data) -> Data? = { _ in nil }

    override func startTunnel(options: [String: NSObject]?, completionHandler: @escaping (Error?) -> Void) {
        let activationAttemptId = options?["activationAttemptId"] as? String
        let source = activationAttemptId == nil ? "OS directly" : "app"
        Self.log.info("Starting tunnel from the \(source, privacy: .public)")

        let configuration = (protocolConfiguration as? NETunnelProviderProtocol)?.providerConfiguration
        let secret = TunnelBootstrap.profileReference(inProviderConfiguration: configuration).flatMap(secretResolver)

        switch TunnelBootstrap.startDecision(providerConfiguration: configuration, storedSecret: secret) {
        case .needsProfileImport:
            Self.log.info("Start refused: no profile has been imported")
            completionHandler(TunnelStartError.needsProfileImport)
        case .brokenProfileReference:
            Self.log.error("Start refused: the saved profile reference does not resolve")
            completionHandler(TunnelStartError.brokenProfileReference)
        case .readyToConnect:
            Self.log.info("Start deferred: the tunnel engine is not wired yet")
            completionHandler(TunnelStartError.engineNotWired)
        }
    }

    override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        Self.log.info("Stopped with system reason \(reason.rawValue)")
        completionHandler()
    }
}

/// Start failures the host can surface without leaking configuration details.
enum TunnelStartError: Error {
    case needsProfileImport
    case brokenProfileReference
    case engineNotWired
}
