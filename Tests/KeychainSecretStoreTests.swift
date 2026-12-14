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
