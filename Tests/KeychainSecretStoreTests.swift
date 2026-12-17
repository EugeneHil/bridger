import Security
import XCTest

final class KeychainSecretStoreTests: XCTestCase {
    private let service = "com.eugenehil.bridger.profiles"
    private let payload = Data("synthetic wg-quick text".utf8)
    private let keychain = FakeKeychain()
    private lazy var store = KeychainSecretStore(client: keychain, accessGroup: nil)

    private func savedItem(_ reference: Data) throws -> [String: Any] {
        try keychain.items
            .first { $0[kSecAttrAccount as String] as? String == String(data: reference, encoding: .utf8) }
            .unwrap("the item for the saved reference")
    }

    // MARK: - Saving

    func testSaveStoresADeviceOnlyItemUnderTheOwningService() async throws {
        let reference = try await store.save(payload, service: service)

        let item = try savedItem(reference)
        XCTAssertEqual(item[kSecClass as String] as? String, kSecClassGenericPassword as String)
        XCTAssertEqual(item[kSecAttrService as String] as? String, service)
        XCTAssertEqual(
            item[kSecAttrAccessible as String] as? String, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String
        )
        XCTAssertEqual(item[kSecValueData as String] as? Data, payload)
    }

    func testTheSharedAccessGroupIsSetOnlyWhenSigned() async throws {
        let group = "ABCDE12345.com.eugenehil.bridger.shared"
        let signed = KeychainSecretStore(client: keychain, accessGroup: group)

        let unsignedReference = try await store.save(payload, service: service)
        let signedReference = try await signed.save(payload, service: service)

        XCTAssertNil(try savedItem(unsignedReference)[kSecAttrAccessGroup as String])
        XCTAssertEqual(try savedItem(signedReference)[kSecAttrAccessGroup as String] as? String, group)
    }

    func testASaveTheKeychainRefusesThrowsAndLeavesNothingBehind() async {
        keychain.addFailure = errSecInteractionNotAllowed

        do {
            _ = try await store.save(payload, service: service)
            XCTFail("save must fail when the Keychain refuses")
        } catch let error as KeychainSecretStoreError {
            XCTAssertEqual(error, .saveFailed(errSecInteractionNotAllowed))
        } catch {
            XCTFail("unexpected error \(error)")
        }

        XCTAssertTrue(keychain.items.isEmpty)
    }

    // MARK: - Reading

    func testASavedReferenceReadsThePayloadBackAndStrangersReadNothing() async throws {
        let reference = try await store.save(payload, service: service)

        let secret = await store.secret(for: reference)
        XCTAssertEqual(secret, payload)
        let stranger = await store.secret(for: Data("not-a-saved-reference".utf8))
        XCTAssertNil(stranger)
    }

    func testDeleteRemovesTheItemAndToleratesAnUnknownReference() async throws {
        let reference = try await store.save(payload, service: service)

        await store.delete(reference)
        await store.delete(Data([0xFF]))

        let secret = await store.secret(for: reference)
        XCTAssertNil(secret)
    }

    func testReferencesListOnlyTheOwningServicesItemsWithTheirCreationDates() async throws {
        let ours = try await store.save(payload, service: service)
        _ = try await store.save(payload, service: "other.app.service")

        let references = await store.references(ownedBy: service)

        XCTAssertEqual(references.map(\.reference), [ours])
        let createdAt = try XCTUnwrap(references.first?.createdAt)
        XCTAssertEqual(createdAt.timeIntervalSinceNow, 0, accuracy: 5)
    }

    /// The read and delete queries must be scoped to the owning service, or
    /// an item under another service that shares the account string would
    /// answer the read and vanish on the delete.
    func testReadsAndDeletesScopeToTheOwningService() async throws {
        let reference = try await store.save(payload, service: service)
        let account = try String(data: reference, encoding: .utf8)
            .unwrap("the reference is its account string")
        XCTAssertEqual(
            keychain.add([
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: "com.eugenehil.stranger",
                kSecAttrAccount as String: account,
                kSecValueData as String: Data("stranger payload".utf8),
            ]),
            errSecSuccess
        )

        let read = await store.secret(for: reference)
        XCTAssertEqual(read, payload, "the stranger item must not answer the read")

        await store.delete(reference)
        let afterDelete = await store.secret(for: reference)
        XCTAssertNil(afterDelete, "the saved item must be gone")
        let strangerSurvives = keychain.items.contains {
            ($0[kSecAttrService as String] as? String) == "com.eugenehil.stranger"
                && ($0[kSecAttrAccount as String] as? String) == account
        }
        XCTAssertTrue(strangerSurvives, "delete must not reach another service's item")
    }

    /// On macOS the data-protection keychain is opt-in; without it the
    /// device-only accessibility class and the access group do not behave
    /// the way they do on iOS. Every query the store sends must opt in:
    /// a single path left out would silently touch the file keychain.
    func testMacOSQueriesOptIntoTheDataProtectionKeychain() async throws {
        let reference = try await store.save(payload, service: service)
        _ = await store.secret(for: reference)
        _ = await store.references(ownedBy: service)
        await store.delete(reference)

        #if os(macOS)
            let queries = keychain.readQueries + keychain.attributeQueries + keychain.deleteQueries
            XCTAssertFalse(queries.isEmpty, "every path must go through the client")
            for query in queries {
                XCTAssertEqual(query[kSecUseDataProtectionKeychain as String] as? Bool, true)
            }
        #else
            _ = reference
        #endif
    }

    // MARK: - Access group

    func testTheSharedAccessGroupFollowsTheApplicationIdentifierPrefix() {
        XCTAssertEqual(
            KeychainSecretStore.sharedAccessGroup(applicationIdentifierPrefix: "ABCDE12345."),
            "ABCDE12345.com.eugenehil.bridger.shared"
        )
        XCTAssertNil(KeychainSecretStore.sharedAccessGroup(applicationIdentifierPrefix: nil))
        XCTAssertNil(KeychainSecretStore.sharedAccessGroup(applicationIdentifierPrefix: ""))
    }
}

private extension Optional {
    /// The wrapped value, failing the test with `message` when absent.
    func unwrap(_ message: String) throws -> Wrapped {
        try XCTUnwrap(self, message)
    }
}
