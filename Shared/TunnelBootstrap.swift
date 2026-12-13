import Foundation

/// The contract between the host, which writes the system configuration, and
/// the packet tunnel provider, which reads it back. The WireGuard secret
/// never passes through system preferences: only its device-only Keychain
/// reference does.
enum TunnelBootstrap {
    /// Provider-configuration key holding the Keychain reference to the saved
    /// WireGuard configuration.
    static let profileReferenceKey = "profileReference"

    /// What starting the tunnel can conclude from the saved state alone.
    enum StartDecision: Equatable {
        /// Nothing is saved: the user has not imported a profile yet.
        case needsProfileImport
        /// A reference is saved but the secret does not resolve; the profile
        /// must be imported again.
        case brokenProfileReference
        /// The reference and its secret both resolved; the engine may connect.
        case readyToConnect
    }

    /// Extracts the saved reference from a tunnel protocol's provider
    /// configuration, rejecting absent, empty and non-data values.
    static func profileReference(inProviderConfiguration configuration: [String: Any]?) -> Data? {
        guard let data = configuration?[profileReferenceKey] as? Data, !data.isEmpty else { return nil }
        return data
    }

    /// Combines the saved reference with the secret resolved through it.
    static func startDecision(providerConfiguration: [String: Any]?, storedSecret: Data?) -> StartDecision {
        guard profileReference(inProviderConfiguration: providerConfiguration) != nil else {
            return .needsProfileImport
        }
        guard let storedSecret, !storedSecret.isEmpty else { return .brokenProfileReference }
        return .readyToConnect
    }
}
