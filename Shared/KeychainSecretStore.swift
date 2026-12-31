import Foundation
import Security

/// The Keychain calls behind the secret store. Tests substitute a fake: the
/// real calls need the signed access group.
protocol KeychainClient: Sendable {
    /// Adds an item, or returns `errSecDuplicateItem` when one with the same
    /// class, service and account exists.
    func add(_ attributes: [String: Any]) -> OSStatus
    /// The data of the first match, or nil when there is none.
    func data(matching query: [String: Any]) -> Data?
    /// The attributes of every match, or nil when the query fails.
    func attributes(matching query: [String: Any]) -> [[String: Any]]?
    /// Deletes every match; `errSecItemNotFound` is reported, not hidden.
    func delete(_ query: [String: Any]) -> OSStatus
}

/// SecItem behind `KeychainClient`.
struct SecurityKeychainClient: KeychainClient {
    func add(_ attributes: [String: Any]) -> OSStatus {
        SecItemAdd(attributes as CFDictionary, nil)
    }

    func data(matching query: [String: Any]) -> Data? {
        var result: AnyObject?
        let query = Self.matching(query, returning: kSecReturnData, limit: kSecMatchLimitOne)
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess else { return nil }
        return result as? Data
    }

    func attributes(matching query: [String: Any]) -> [[String: Any]]? {
        var result: AnyObject?
        let query = Self.matching(query, returning: kSecReturnAttributes, limit: kSecMatchLimitAll)
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess else { return nil }
        return result as? [[String: Any]]
    }

    func delete(_ query: [String: Any]) -> OSStatus {
        SecItemDelete(query as CFDictionary)
    }

    private static func matching(
        _ query: [String: Any],
        returning returned: CFString,
        limit: CFString
    ) -> [String: Any] {
        var matching = query
        matching[returned as String] = true
        matching[kSecMatchLimit as String] = limit
        return matching
    }
}

enum KeychainSecretStoreError: Error, Equatable {
    /// The Keychain refused to store the payload.
    case saveFailed(OSStatus)
}

/// Device-only Keychain storage for the access group the host shares with
/// its tunnel extension. A reference is the item's random account name:
/// opaque, and still valid after a Keychain restore where a persistent
/// reference would break.
struct KeychainSecretStore: ProfileSecretStoring {
    let client: any KeychainClient
    /// nil uses the process's default access group, as unsigned builds do.
    let accessGroup: String?
    /// The service string every read and delete is scoped to; it must match
    /// the service items were saved under.
    let service: String

    init(
        client: any KeychainClient,
        accessGroup: String?,
        service: String = ProfileStore.defaultService
    ) {
        self.client = client
        self.accessGroup = accessGroup
        self.service = service
    }

    /// The access group shared by the host and its tunnel extension, or nil
    /// when the bundle carries no application identifier prefix.
    static func sharedAccessGroup(applicationIdentifierPrefix prefix: String?) -> String? {
        guard let prefix, !prefix.isEmpty else { return nil }
        return prefix + TunnelBootstrap.keychainAccessGroupName
    }

    func save(_ payload: Data, service: String) async throws -> Data {
        let account = UUID().uuidString
        var attributes: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: payload,
        ]
        if let accessGroup {
            attributes[kSecAttrAccessGroup as String] = accessGroup
        }
        Self.addMacOSDataProtection(&attributes)
        let status = client.add(attributes)
        guard status == errSecSuccess else { throw KeychainSecretStoreError.saveFailed(status) }
        return Data(account.utf8)
    }

    /// The synchronous read for callers outside the async store, the tunnel
    /// provider among them.
    func syncSecret(for reference: Data) -> Data? {
        Self.account(for: reference).flatMap { account in
            client.data(matching: Self.itemQuery(account: account, service: service))
        }
    }

    func secret(for reference: Data) async -> Data? {
        syncSecret(for: reference)
    }

    func delete(_ reference: Data) async {
        guard let account = Self.account(for: reference) else { return }
        _ = client.delete(Self.itemQuery(account: account, service: service))
    }

    func references(ownedBy service: String) async -> [OwnedSecretReference] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
        ]
        Self.addMacOSDataProtection(&query)
        let matches = client.attributes(matching: query) ?? []
        return matches.compactMap { item in
            guard let account = item[kSecAttrAccount as String] as? String else { return nil }
            return OwnedSecretReference(
                reference: Data(account.utf8),
                createdAt: item[kSecAttrCreationDate as String] as? Date ?? Date()
            )
        }
    }

    /// macOS keeps the data-protection keychain behind an opt-in key;
    /// without it the device-only accessibility class and the access group
    /// do not behave the way they do on iOS. iOS ignores the key.
    private static func addMacOSDataProtection(_ attributes: inout [String: Any]) {
        #if os(macOS)
            attributes[kSecUseDataProtectionKeychain as String] = true
        #endif
    }

    /// The reference as the item's account; a reference that is not text is
    /// not one of ours.
    private static func account(for reference: Data) -> String? {
        guard let account = String(data: reference, encoding: .utf8), !account.isEmpty else { return nil }
        return account
    }

    private static func itemQuery(account: String, service: String) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        addMacOSDataProtection(&query)
        return query
    }
}
