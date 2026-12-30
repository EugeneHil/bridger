import Foundation

/// A profile the user has confirmed in the import preview, ready to be saved.
struct PreparedProfile: Sendable {
    let displayName: String
    let configurationText: String
}

/// A stored profile as restored from the system configuration.
struct StoredProfile: Equatable, Sendable {
    let displayName: String
    let configurationText: String
}

enum ProfileStoreError: Error, Equatable {
    /// The system refused to install or change the VPN configuration.
    case permissionDenied
    /// A saved reference no longer resolves to a Keychain item.
    case brokenProfileReference
}

/// One Keychain item owned by this app's host/provider pair.
struct OwnedSecretReference: Sendable {
    let reference: Data
    let createdAt: Date
}

/// Device-only secret storage. The real implementation wraps SecItem with a
/// `ThisDeviceOnly` accessibility class shared by the host and its tunnel
/// extension; tests replace it with an in-memory store.
protocol ProfileSecretStoring: Sendable {
    /// Stores the payload and returns an opaque reference to it.
    func save(_ payload: Data, service: String) async throws -> Data
    func secret(for reference: Data) async -> Data?
    func delete(_ reference: Data) async
    func references(ownedBy service: String) async -> [OwnedSecretReference]
}

/// The system VPN preferences (NETunnelProviderManager in the host adapter).
/// Saving may raise the system permission prompt; a denied or failed save
/// must leave the previously stored configuration untouched.
protocol TunnelPreferencesStoring: Sendable {
    /// The saved configuration's Keychain reference, or nil when nothing is
    /// saved. A failed read is thrown, never read as "nothing is saved".
    func savedProfileReference() async throws -> Data?
    func savedDisplayName() async throws -> String?
    /// Persists the configuration that carries the Keychain reference. May
    /// throw `ProfileStoreError.permissionDenied` or a system error.
    func saveProfile(reference: Data, displayName: String) async throws
    func removeProfile() async throws
}

/// Owns the single imported profile: one device-only Keychain item holding
/// the WireGuard configuration, referenced from the system preferences.
///
/// Replacement stages the new item before switching the saved reference and
/// retires the previous item only after a successful save, so a failed save
/// keeps the previous profile usable. `cleanupOrphans` retires items the
/// interrupted runs left behind; it touches only items under this app's
/// service and only after their grace period expires.
actor ProfileStore {
    /// Service string scoping the app-owned Keychain items. Must match the
    /// shared access group of the host/provider pair once signing is set.
    static let defaultService = "com.eugenehil.bridger.profiles"

    static let orphanGracePeriod: TimeInterval = 5 * 60

    private let secrets: any ProfileSecretStoring
    private let preferences: any TunnelPreferencesStoring
    private let service: String
    private let orphanGracePeriod: TimeInterval

    // Actor isolation alone does not span an await. Keep each preference
    // transaction together, including the Keychain reads and retirement.
    private var operationActive = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    private func acquire() async {
        if operationActive {
            await withCheckedContinuation { waiting.append($0) }
        } else {
            operationActive = true
        }
    }

    private func release() {
        if waiting.isEmpty {
            operationActive = false
        } else {
            waiting.removeFirst().resume()
        }
    }

    init(
        secrets: any ProfileSecretStoring,
        preferences: any TunnelPreferencesStoring,
        service: String = ProfileStore.defaultService,
        orphanGracePeriod: TimeInterval = ProfileStore.orphanGracePeriod
    ) {
        self.secrets = secrets
        self.preferences = preferences
        self.service = service
        self.orphanGracePeriod = orphanGracePeriod
    }

    /// Installs the first profile or replaces the installed one. A
    /// replacement stages the new item before switching the saved reference.
    /// A failed read of the previous reference fails the save: treating it
    /// as "nothing was saved" would retire nothing and orphan the old item.
    func save(_ profile: PreparedProfile) async throws {
        await acquire()
        defer { release() }
        let previous = try await preferences.savedProfileReference()
        try await stage(profile, retiring: previous)
    }

    /// Only retire the secret after the system confirms removal.
    func remove() async throws {
        await acquire()
        defer { release() }
        let reference = try await preferences.savedProfileReference()
        try await preferences.removeProfile()
        if let reference {
            await secrets.delete(reference)
        }
    }

    /// Restores the profile after relaunch. Returns nil when nothing is
    /// saved and throws `brokenProfileReference` when the saved reference no
    /// longer resolves; the profile must then be imported again.
    func restore() async throws -> StoredProfile? {
        await acquire()
        defer { release() }
        guard let reference = try await preferences.savedProfileReference() else { return nil }
        let payload = await secrets.secret(for: reference)
        let text = payload.flatMap { String(data: $0, encoding: .utf8) }.flatMap { $0.isEmpty ? nil : $0 }
        guard let configurationText = text else {
            throw ProfileStoreError.brokenProfileReference
        }
        let displayName = try await preferences.savedDisplayName()
        return StoredProfile(displayName: displayName ?? "", configurationText: configurationText)
    }

    /// Retires interrupted leftovers: app-owned items that are not the saved
    /// reference and whose creation predates the grace period. A failed read
    /// of the saved reference skips the whole cleanup: with the saved
    /// reference unknown, an installed item is indistinguishable from an
    /// orphan, and a false "nothing is saved" must not retire it.
    func cleanupOrphans() async {
        await acquire()
        defer { release() }
        guard let current = try? await preferences.savedProfileReference() else { return }
        let cutoff = Date().addingTimeInterval(-orphanGracePeriod)
        for owned in await secrets.references(ownedBy: service) {
            if owned.reference == current {
                continue
            }
            if owned.createdAt < cutoff {
                await secrets.delete(owned.reference)
            }
        }
    }

    private func stage(_ profile: PreparedProfile, retiring previous: Data? = nil) async throws {
        guard let payload = profile.configurationText.data(using: .utf8), !payload.isEmpty else {
            throw ProfileStoreError.brokenProfileReference
        }
        let reference = try await secrets.save(payload, service: service)
        do {
            try await preferences.saveProfile(reference: reference, displayName: profile.displayName)
        } catch {
            await secrets.delete(reference)
            throw error
        }
        if let previous {
            await secrets.delete(previous)
        }
    }
}
