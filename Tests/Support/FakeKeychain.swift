import Foundation
import Security

/// An in-memory Keychain that applies the attribute keys the secret store
/// relies on: class, service, account, access group and data.
final class FakeKeychain: KeychainClient, @unchecked Sendable {
    private var storedItems: [[String: Any]] = []
    private var storedReadQueries: [[String: Any]] = []
    private var storedAttributeQueries: [[String: Any]] = []
    private var storedDeleteQueries: [[String: Any]] = []
    private let lock = NSLock()

    /// When set, every add fails with this status.
    var addFailure: OSStatus?

    var items: [[String: Any]] {
        lock.lock()
        defer { lock.unlock() }
        return storedItems
    }

    /// The queries the store sent through the read, list and delete paths.
    var readQueries: [[String: Any]] {
        lock.lock()
        defer { lock.unlock() }
        return storedReadQueries
    }

    var attributeQueries: [[String: Any]] {
        lock.lock()
        defer { lock.unlock() }
        return storedAttributeQueries
    }

    var deleteQueries: [[String: Any]] {
        lock.lock()
        defer { lock.unlock() }
        return storedDeleteQueries
    }

    func add(_ attributes: [String: Any]) -> OSStatus {
        lock.lock()
        defer { lock.unlock() }
        if let addFailure {
            return addFailure
        }
        let duplicates = storedItems.contains { Self.locates($0, in: attributes) }
        if duplicates {
            return errSecDuplicateItem
        }
        var item = attributes
        item[kSecAttrCreationDate as String] = Date()
        storedItems.append(item)
        return errSecSuccess
    }

    func data(matching query: [String: Any]) -> Data? {
        lock.lock()
        storedReadQueries.append(query)
        defer { lock.unlock() }
        return storedItems.first { Self.locates($0, in: query) }?[kSecValueData as String] as? Data
    }

    func attributes(matching query: [String: Any]) -> [[String: Any]]? {
        lock.lock()
        storedAttributeQueries.append(query)
        defer { lock.unlock() }
        let matches = storedItems.filter { Self.locates($0, in: query) }
        return matches.isEmpty ? nil : matches.map { item in item.filter { $0.key != (kSecValueData as String) } }
    }

    func delete(_ query: [String: Any]) -> OSStatus {
        lock.lock()
        storedDeleteQueries.append(query)
        defer { lock.unlock() }
        let count = storedItems.count
        storedItems.removeAll { Self.locates($0, in: query) }
        return storedItems.count == count ? errSecItemNotFound : errSecSuccess
    }

    /// Whether an item carries every restriction the query names.
    private static func locates(_ item: [String: Any], in query: [String: Any]) -> Bool {
        for (key, value) in query {
            let requestOptions: Set<String> = Set([kSecReturnAttributes, kSecReturnData, kSecMatchLimit]
                .map { $0 as String })
            guard !requestOptions.contains(key) else { continue }
            if let expected = value as? String, item[key] as? String != expected {
                return false
            }
        }
        return true
    }
}
