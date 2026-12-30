import XCTest

final class ProfileStoreTests: XCTestCase {
    private var keychain: InMemoryKeychain!
    private var preferences: ScriptedPreferences!
    private var store: ProfileStore!

    override func setUp() {
        super.setUp()
        keychain = InMemoryKeychain()
        preferences = ScriptedPreferences()
        store = ProfileStore(secrets: keychain, preferences: preferences)
    }

    // MARK: - Fixtures

    private func makeProfile(name: String = "Office") -> PreparedProfile {
        PreparedProfile(displayName: name, configurationText: "synthetic wg-quick text")
    }

    private func installAndExpectSuccess() async {
        do {
            try await store.save(makeProfile())
        } catch {
            XCTFail("install failed: \(error)")
        }
    }

    private func currentReference() async -> Data? {
        try? await preferences.savedProfileReference()
    }

    private func secret(for reference: Data) async -> Data? {
        await keychain.secret(for: reference)
    }

    // MARK: - Install

    func testInstallSavesTheSecretAndItsReferenceInPreferences() async throws {
        try await store.save(makeProfile())

        let maybeReference = await currentReference()
        let reference = try XCTUnwrap(maybeReference)
        let secret = await secret(for: reference)
        XCTAssertNotNil(secret, "the secret must stay in the device-only Keychain")
        XCTAssertEqual(preferences.savedDisplayName, "Office")
    }

    func testFailedReplacementKeepsThePreviousProfileUsable() async throws {
        await installAndExpectSuccess()
        let maybeOld = await currentReference()
        let oldReference = try XCTUnwrap(maybeOld)
        preferences.saveResults.append(ProfileStoreError.permissionDenied)

        do {
            try await store.save(makeProfile(name: "Broken"))
            XCTFail("replace must fail")
        } catch let error as ProfileStoreError {
            XCTAssertEqual(error, .permissionDenied)
        }

        let maybeCurrent = await currentReference()
        XCTAssertEqual(maybeCurrent, oldReference, "preferences must still point at the old profile")
        let oldSecret = await secret(for: oldReference)
        XCTAssertNotNil(oldSecret, "the old profile must remain usable after a failed save")
        let references = await keychain.references(ownedBy: ProfileStore.defaultService)
        XCTAssertEqual(references.count, 1, "the staged replacement must be retired after the failure")
    }

    func testFirstInstallDeniedLeavesNothingBehind() async throws {
        preferences.saveResults.append(ProfileStoreError.permissionDenied)

        do {
            try await store.save(makeProfile())
            XCTFail("install must fail when the system denies permission")
        } catch let error as ProfileStoreError {
            XCTAssertEqual(error, .permissionDenied)
        }

        let references = await keychain.references(ownedBy: ProfileStore.defaultService)
        XCTAssertTrue(references.isEmpty, "the staged secret must be retired after a denial")
        XCTAssertNil(preferences.savedReference)
    }

    // MARK: - Replacement

    func testSuccessfulReplacementRetiresThePreviousItem() async throws {
        await installAndExpectSuccess()
        let maybeOld = await currentReference()
        let oldReference = try XCTUnwrap(maybeOld)

        try await store.save(makeProfile(name: "Other"))

        let maybeCurrent = await currentReference()
        let reference = try XCTUnwrap(maybeCurrent)
        XCTAssertNotEqual(reference, oldReference)
        let oldSecret = await secret(for: oldReference)
        XCTAssertNil(oldSecret, "the retired secret must be deleted after a successful save")
        XCTAssertEqual(preferences.savedDisplayName, "Other")
    }

    // MARK: - Removal

    func testConfirmedRemovalDeletesTheConfigurationAndTheSecret() async throws {
        await installAndExpectSuccess()
        let maybeCurrent = await currentReference()
        let reference = try XCTUnwrap(maybeCurrent)

        try await store.remove()

        XCTAssertNil(preferences.savedReference)
        let secret = await secret(for: reference)
        XCTAssertNil(secret, "the secret must be deleted once the configuration is gone")
    }

    // MARK: - Restore

    func testRestoreReturnsTheSavedProfileAfterRelaunch() async throws {
        try await store.save(makeProfile(name: "Office"))

        let restored = try await store.restore()

        XCTAssertEqual(restored?.displayName, "Office")
        XCTAssertEqual(restored?.configurationText, "synthetic wg-quick text")
    }

    func testRestoreWithoutAConfigurationReturnsNothing() async throws {
        let restored = try await store.restore()

        XCTAssertNil(restored)
    }

    func testRestoreWithAnUnresolvableReferenceReportsABrokenProfile() async throws {
        await installAndExpectSuccess()
        let maybeCurrent = await currentReference()
        let reference = try XCTUnwrap(maybeCurrent)
        await keychain.delete(reference)

        do {
            _ = try await store.restore()
            XCTFail("restore must report a broken reference")
        } catch let error as ProfileStoreError {
            XCTAssertEqual(error, .brokenProfileReference)
        }
    }

    /// A failed configuration read is a failure, not an unconfigured tunnel.
    func testRestoreThrowsOnALoadFailureInsteadOfReadingAsNoProfile() async throws {
        await installAndExpectSuccess()
        preferences.loadError = CocoaError(.fileReadUnknown)

        do {
            _ = try await store.restore()
            XCTFail("restore must not read a failed load as no profile")
        } catch let error as CocoaError {
            XCTAssertEqual(error.code, .fileReadUnknown)
        }
    }

    /// A save that cannot read the previous reference must fail: reading the
    /// failure as "nothing was saved" would retire nothing and orphan the
    /// old item while the new one replaces it in preferences.
    func testASaveDuringALoadFailureFailsWithoutLosingThePreviousProfile() async throws {
        await installAndExpectSuccess()
        let maybeOld = await currentReference()
        let oldReference = try XCTUnwrap(maybeOld)
        preferences.loadError = CocoaError(.fileReadUnknown)

        do {
            try await store.save(makeProfile(name: "Other"))
            XCTFail("a save that cannot read the previous reference must fail")
        } catch let error as CocoaError {
            XCTAssertEqual(error.code, .fileReadUnknown)
        }

        XCTAssertEqual(preferences.savedReference, oldReference, "the previous configuration must stay")
        let references = await keychain.references(ownedBy: ProfileStore.defaultService)
        XCTAssertEqual(references.count, 1, "the failed replacement must leave the previous item untouched")
    }

    /// When the configuration cannot be
    /// read, nothing is changed, so the item waits for the next successful
    /// removal or save instead of being deleted blind.
    func testARemovalDuringALoadFailureChangesNothing() async throws {
        await installAndExpectSuccess()
        let maybeReference = await currentReference()
        let reference = try XCTUnwrap(maybeReference)
        preferences.loadError = CocoaError(.fileReadUnknown)

        do {
            try await store.remove()
            XCTFail("Expected a failed preference read")
        } catch {
            XCTAssertEqual((error as? CocoaError)?.code, .fileReadUnknown)
        }

        let secret = await secret(for: reference)
        XCTAssertNotNil(secret, "a removal that cannot read the configuration must not delete the secret")
        XCTAssertNotNil(preferences.savedReference, "the configuration must stay untouched")
    }

    // MARK: - Orphan cleanup

    func testCleanupRetiresOnlyStaleAppOwnedItems() async throws {
        await installAndExpectSuccess()
        let maybeCurrent = await currentReference()
        let current = try XCTUnwrap(maybeCurrent)
        let stalePayload = Data("stale".utf8)
        let freshPayload = Data("fresh".utf8)
        let foreignPayload = Data("foreign".utf8)
        let staleAppItem = try await keychain.save(stalePayload, service: ProfileStore.defaultService)
        await keychain.ageItem(staleAppItem, bySeconds: 301)
        let freshAppItem = try await keychain.save(freshPayload, service: ProfileStore.defaultService)
        let foreignItem = try await keychain.save(foreignPayload, service: "other.app.service")
        await keychain.ageItem(foreignItem, bySeconds: 4000)

        await store.cleanupOrphans()

        let secretsForCurrent = await secret(for: current)
        XCTAssertNotNil(secretsForCurrent, "the installed profile must survive cleanup")
        let freshSecret = await secret(for: freshAppItem)
        XCTAssertNotNil(freshSecret, "fresh staged items keep their grace period")
        let foreignSecret = await keychain.rawSecret(for: foreignItem)
        XCTAssertNotNil(foreignSecret, "cleanup must not touch items owned by other apps")
        let staleSecret = await keychain.rawSecret(for: staleAppItem)
        XCTAssertNil(staleSecret, "stale app-owned items must be retired")
    }

    func testCleanupAfterAnInterruptedReplacementRetiresTheOldItem() async throws {
        await installAndExpectSuccess()
        let maybeOld = await currentReference()
        let oldReference = try XCTUnwrap(maybeOld)
        let staged = try await keychain.save(Data("new".utf8), service: ProfileStore.defaultService)
        preferences.savedReference = staged
        await keychain.ageItem(oldReference, bySeconds: 301)

        await store.cleanupOrphans()

        let oldSecret = await secret(for: oldReference)
        XCTAssertNil(oldSecret, "the orphaned previous item must be retired")
        let stagedSecret = await keychain.rawSecret(for: staged)
        XCTAssertNotNil(stagedSecret, "the now-installed item must stay")
    }

    /// Cleanup is best effort: a failed read of the saved reference leaves
    /// every item in place, because cleanup cannot tell orphans from the
    /// installed profile.
    func testACleanupDuringALoadFailureLeavesEverythingAlone() async throws {
        await installAndExpectSuccess()
        let maybeReference = await currentReference()
        let reference = try XCTUnwrap(maybeReference)
        let stalePayload = Data("stale".utf8)
        let staleAppItem = try await keychain.save(stalePayload, service: ProfileStore.defaultService)
        await keychain.ageItem(staleAppItem, bySeconds: 301)
        preferences.loadError = CocoaError(.fileReadUnknown)

        await store.cleanupOrphans()

        let installedSecret = await secret(for: reference)
        XCTAssertNotNil(installedSecret, "the installed profile must survive a failed cleanup")
        let staleSecret = await keychain.rawSecret(for: staleAppItem)
        XCTAssertNotNil(staleSecret, "no item may be retired when the saved reference is unreadable")
    }
}

// MARK: - Fixtures

private actor InMemoryKeychain: ProfileSecretStoring {
    private struct Item {
        let service: String
        var payload: Data
        var createdAt: Date
    }

    private var items: [Data: Item] = [:]

    func save(_ payload: Data, service: String) async throws -> Data {
        let reference = Data(UUID().uuidString.utf8)
        items[reference] = Item(service: service, payload: payload, createdAt: Date())
        return reference
    }

    func secret(for reference: Data) async -> Data? {
        items[reference]?.payload
    }

    func delete(_ reference: Data) async {
        items.removeValue(forKey: reference)
    }

    func references(ownedBy service: String) async -> [OwnedSecretReference] {
        items.compactMap { key, item in
            guard item.service == service else { return nil }
            return OwnedSecretReference(reference: key, createdAt: item.createdAt)
        }
    }

    func ageItem(_ reference: Data, bySeconds seconds: TimeInterval) {
        items[reference]?.createdAt.addTimeInterval(-seconds)
    }

    /// Reads an item regardless of the service it belongs to.
    func rawSecret(for reference: Data) async -> Data? {
        items[reference]?.payload
    }
}

/// Queues scripted outcomes for preference saves, one per call.
private final class ScriptedPreferences: TunnelPreferencesStoring, @unchecked Sendable {
    var savedReference: Data?
    var savedDisplayName: String?
    var saveResults: [Error] = []
    var refuseRemoval = false
    var loadError: (any Error)?

    func savedProfileReference() async throws -> Data? {
        if let loadError {
            throw loadError
        }
        return savedReference
    }

    func savedDisplayName() async throws -> String? {
        if let loadError {
            throw loadError
        }
        return savedDisplayName
    }

    func saveProfile(reference: Data, displayName: String) async throws {
        if saveResults.isEmpty {
            savedReference = reference
            savedDisplayName = displayName
            return
        }
        throw saveResults.removeFirst()
    }

    func removeProfile() async throws {
        // Mirrors the production adapter: a failed enumeration removes
        // nothing.
        if refuseRemoval { throw CocoaError(.fileWriteUnknown) }
        savedReference = nil
        savedDisplayName = nil
    }
}

extension ProfileStoreTests {
    func testConcurrentReplacementsLeaveOnlyTheInstalledItem() async throws {
        let target = try XCTUnwrap(store)
        let first = makeProfile(name: "First")
        let second = makeProfile(name: "Second")
        async let firstSave: Void = target.save(first)
        async let secondSave: Void = target.save(second)
        _ = try await (firstSave, secondSave)

        let references = await keychain.references(ownedBy: ProfileStore.defaultService)
        let current = await currentReference()
        let installed = try XCTUnwrap(current)
        XCTAssertEqual(references.map(\.reference), [installed])
    }

    func testFailedRemovalKeepsTheInstalledSecret() async throws {
        try await store.save(makeProfile())
        preferences.refuseRemoval = true
        do {
            try await store.remove()
            XCTFail("Expected a failed removal")
        } catch {
            XCTAssertEqual((error as? CocoaError)?.code, .fileWriteUnknown)
        }
        let restored = try await store.restore()
        XCTAssertEqual(restored?.displayName, "Office")
    }
}
