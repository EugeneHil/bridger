#if DEBUG
    import Foundation
    #if os(macOS)
        import AppKit
    #endif

    /// Deterministic in-memory graph for the UI tests: a launch argument
    /// picks the scenario and the fakes answer, so no signed tunnel is
    /// needed. Compiled into the Debug hosts only and never shipped. The
    /// same launch-argument contract serves the iOS and the macOS host.
    enum UITestFixtures {
        /// The synthetic profile every seeded scenario stores.
        private enum FixtureProfile {
            static let reference = Data("fixture-reference".utf8)

            static var text: String {
                [
                    "[Interface]",
                    "PrivateKey = \(Data(repeating: 7, count: 32).base64EncodedString())",
                    "Address = 10.7.0.2/32",
                    "DNS = 203.0.113.53",
                    "",
                    "[Peer]",
                    "PublicKey = \(Data(repeating: 9, count: 32).base64EncodedString())",
                    "AllowedIPs = 0.0.0.0/0, ::/0",
                    "Endpoint = 203.0.113.7:51820",
                ].joined(separator: "\n")
            }

            static var file: ProfileFile {
                ProfileFile(suggestedName: "office", data: Data(text.utf8))
            }
        }

        enum Scenario: String {
            case empty
            case ready
            case connecting
            case connectedRecent = "connected-recent"
            case connectedStale = "connected-stale"
            case denied

            var seedsProfile: Bool {
                self != .empty
            }
        }

        /// The model for the requested scenario, or nil without the launch
        /// argument.
        @MainActor
        static func modelIfRequested() -> AppModel? {
            guard let name = UserDefaults.standard.string(forKey: "UITestScenario") else { return nil }
            guard let scenario = Scenario(rawValue: name) else {
                preconditionFailure("unknown UITestScenario \(name)")
            }
            return makeModel(scenario)
        }

        #if os(macOS)
            /// The initial window size a macOS UI test may request as
            /// "width x height", or nil without the launch argument.
            static func windowSizeIfRequested() -> CGSize? {
                guard let text = UserDefaults.standard.string(forKey: "UITestWindowSize") else {
                    return nil
                }
                let parts = text.split(separator: "x").compactMap { Double($0) }
                guard parts.count == 2, parts[0] > 0, parts[1] > 0 else {
                    preconditionFailure("malformed UITestWindowSize \(text)")
                }
                return CGSize(width: parts[0], height: parts[1])
            }
        #endif

        /// The appearance name a UI test may request ("light" or "dark"),
        /// or nil without the launch argument. Both hosts honor it: the iOS
        /// host through `preferredColorScheme`, the macOS host through the
        /// application appearance.
        static func appearanceIfRequested() -> String? {
            let name = UserDefaults.standard.string(forKey: "UITestAppearance")
            if let name, name != "light", name != "dark" {
                preconditionFailure("unknown UITestAppearance \(name)")
            }
            return name
        }

        @MainActor
        private static func makeModel(_ scenario: Scenario) -> AppModel {
            let preferences = FixturePreferences()
            if scenario.seedsProfile {
                preferences.seed(reference: FixtureProfile.reference, displayName: "Office")
            }
            let secrets = FixtureSecrets(
                items: scenario.seedsProfile ? [FixtureProfile.reference: Data(FixtureProfile.text.utf8)] : [:]
            )
            let store = ProfileStore(secrets: secrets, preferences: preferences)
            let system = FixtureSystem(
                store: store,
                status: isConnected(scenario) ? .active : .inactive,
                handshake: scenario == .connectedRecent ? .recorded(Date()) :
                    (scenario == .connectedStale ? .recorded(Date(timeIntervalSince1970: 0)) : .none),
                startError: scenario == .denied ? TunnelControllerError.permissionDenied : nil,
                pendStart: scenario == .connecting
            )
            let model = AppModel(
                controller: TunnelController(system: system, provider: system),
                store: store,
                pickFile: { FixtureProfile.file },
                // Parked on purpose: the fixture never ticks the handshake clock.
                sleep: { _ in try await Task.sleep(nanoseconds: 3_600_000_000_000) }
            )
            model.start()
            if scenario == .connecting {
                // Refresh first, or the connect request would race the
                // initial one and be dropped.
                Task {
                    await model.refresh()
                    await model.primaryAction()
                }
            }
            return model
        }

        private static func isConnected(_ scenario: Scenario) -> Bool {
            scenario == .connectedRecent || scenario == .connectedStale
        }
    }

    /// An in-memory tunnel system and provider session, scripted per
    /// scenario. The saved profile reads through the store, so a removal is
    /// reflected on the next refresh instead of resurrecting the seed.
    private final class FixtureSystem: TunnelSystemObserving, TunnelProviderControlling, @unchecked Sendable {
        private let store: ProfileStore
        private let status: TunnelSystemStatus
        private let handshake: HandshakeInfo
        private let startError: Error?
        private let pendStart: Bool

        init(
            store: ProfileStore,
            status: TunnelSystemStatus,
            handshake: HandshakeInfo,
            startError: Error?,
            pendStart: Bool
        ) {
            self.store = store
            self.status = status
            self.handshake = handshake
            self.startError = startError
            self.pendStart = pendStart
        }

        func currentStatus() async -> TunnelSystemStatus {
            status
        }

        func statusStream() -> AsyncStream<TunnelSystemStatus> {
            // The fixture never changes status after launch.
            AsyncStream { _ in }
        }

        func savedProfile() async throws -> StoredProfile? {
            try await store.restore()
        }

        func start() async throws {
            if pendStart {
                // Park forever: the launch shows the connecting state.
                try await Task.sleep(nanoseconds: 3_600_000_000_000)
            }
            if let startError {
                throw startError
            }
        }

        func stop() async {}

        func requestHandshake() async -> HandshakeInfo {
            handshake
        }
    }

    /// Pre-seeded device-only secrets.
    private struct FixtureSecrets: ProfileSecretStoring {
        let items: [Data: Data]

        func save(_: Data, service _: String) async throws -> Data {
            throw FixtureStubs.refused
        }

        func secret(for reference: Data) async -> Data? {
            items[reference]
        }

        func delete(_: Data) async {}

        func references(ownedBy _: String) async -> [OwnedSecretReference] {
            items.keys.map { OwnedSecretReference(reference: $0, createdAt: Date()) }
        }
    }

    /// Pre-seeded system preferences.
    private final class FixturePreferences: TunnelPreferencesStoring, @unchecked Sendable {
        private var reference: Data?
        private var displayName: String?

        func seed(reference: Data, displayName: String) {
            self.reference = reference
            self.displayName = displayName
        }

        func savedProfileReference() async throws -> Data? {
            reference
        }

        func savedProfileReferences() async throws -> Set<Data> {
            guard let reference = try await savedProfileReference() else { return [] }
            return [reference]
        }

        func savedDisplayName() async throws -> String? {
            displayName
        }

        func saveProfile(reference _: Data, displayName _: String) async throws {
            throw FixtureStubs.refused
        }

        func removeProfile() async {
            reference = nil
            displayName = nil
        }
    }

    /// Nothing is ever stored through the fixtures.
    private enum FixtureStubs: Error {
        case refused
    }

    #if os(macOS)
        /// Pins the application appearance a UI test requested. The view
        /// level `preferredColorScheme` suppresses a macOS `WindowGroup`
        /// window, so the pin goes through AppKit and colors the whole
        /// application the way the system appearance would.
        @MainActor
        enum FixtureAppearancePinner {
            static func applyIfRequested() {
                guard let name = UITestFixtures.appearanceIfRequested() else { return }
                precondition(name == "dark" || name == "light", "unknown UITestAppearance \(name)")
                NSApplication.shared.appearance = NSAppearance(named: name == "dark" ? .darkAqua : .aqua)
            }
        }
    #endif
#endif
