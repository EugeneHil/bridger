import Foundation

/// Builds the app's real object graph around the system adapters.
enum AppGraph {
    private static let unsignedHost = "com.eugenehil.bridger"

    @MainActor
    static func makeModel() -> AppModel {
        let calls = NETunnelProviderCalls(providerIdentifier: providerBundleIdentifier)
        let prefix = Bundle.main.object(forInfoDictionaryKey: "AppIdentifierPrefix") as? String
        let store = ProfileStore(
            secrets: KeychainSecretStore(
                client: SecurityKeychainClient(),
                accessGroup: KeychainSecretStore.sharedAccessGroup(applicationIdentifierPrefix: prefix)
            ),
            preferences: NETunnelProviderSystem(calls: calls)
        )
        let system = NETunnelProviderSystem(calls: calls)
        return AppModel(
            controller: TunnelController(
                system: StoredProfileObserving(calls: calls, store: store),
                provider: system,
                clock: TunnelController.systemClock
            ),
            store: store,
            pickFile: { await TunnelFileImporter.importConfiguration() },
            sleep: { seconds in
                try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            }
        )
    }

    /// The tunnel extension embedded in this host, by bundle identifier.
    private static var providerBundleIdentifier: String {
        let host = Bundle.main.bundleIdentifier ?? unsignedHost
        return TunnelBootstrap.providerBundleIdentifier(hostBundleIdentifier: host)
    }
}
