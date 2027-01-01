import NetworkExtension
import XCTest

final class StoredProfileObservingTests: XCTestCase {
    private let calls = ScriptedCalls()
    private let keychain = FakeKeychain()
    private lazy var store = ProfileStore(
        secrets: KeychainSecretStore(client: keychain, accessGroup: nil),
        preferences: NETunnelProviderSystem(calls: calls)
    )
    private lazy var system = StoredProfileObserving(calls: calls, store: store)

    // MARK: - Stored profile

    func testReloadWithoutAProfileChecksForInterruptedImports() async throws {
        let profile = try await system.savedProfile()
        XCTAssertNil(profile)
        XCTAssertEqual(keychain.attributeQueries.count, 1)
    }

    func testFailedDuplicateRetirementPreservesTheReferencedSecret() async throws {
        let old = PreparedProfile(displayName: "First", configurationText: "first synthetic profile")
        try await store.save(old)
        let previous = try XCTUnwrap(calls.record)
        calls.ownedRecords.append(previous)
        calls.removeOwnedError = CocoaError(.fileWriteUnknown)

        try await store.save(PreparedProfile(displayName: "Next", configurationText: "next synthetic profile"))

        XCTAssertEqual(calls.ownedRecords.count, 2)
        XCTAssertEqual(keychain.items.count, 2)
    }

    func testFailedSystemRemovalPreservesTheReferencedSecret() async throws {
        try await store.save(PreparedProfile(displayName: "First", configurationText: "synthetic profile"))
        calls.removeOwnedError = CocoaError(.fileWriteUnknown)

        await store.remove()

        let profile = try await store.restore()
        XCTAssertEqual(profile?.displayName, "First")
    }

    func testFailedEnumerationLeavesOldSecretsUntouched() async {
        let secrets = InMemoryKeychain()
        let store = ProfileStore(secrets: secrets, preferences: NETunnelProviderSystem(calls: calls))
        let reference = Data([1])
        await secrets.seed(reference, service: ProfileStore.defaultService)
        calls.ownedLoadError = CocoaError(.fileReadUnknown)

        await store.cleanupOrphans()

        let retained = await secrets.secret(for: reference)
        XCTAssertNotNil(retained)
    }

    func testCleanupPreservesEveryReferenceInSystemPreferences() async {
        let first = Data([1])
        let second = Data([2])
        calls.ownedRecords = [
            SystemTunnelRecord(profileReference: first, displayName: "First"),
            SystemTunnelRecord(profileReference: second, displayName: "Second"),
        ]
        let secrets = InMemoryKeychain()
        let store = ProfileStore(secrets: secrets, preferences: NETunnelProviderSystem(calls: calls))
        await secrets.seed(second, service: ProfileStore.defaultService)
        await store.cleanupOrphans()
        let retained = await secrets.secret(for: second)
        XCTAssertNotNil(retained)
    }

    func testNothingIsSavedUntilAProfileIsInstalled() async throws {
        let profile = try await system.savedProfile()

        XCTAssertNil(profile)
    }

    func testTheSavedProfileIsTheOneTheStoreRestores() async throws {
        try await store.save(PreparedProfile(displayName: "Office", configurationText: "synthetic wg-quick text"))

        let profile = try await system.savedProfile()

        XCTAssertEqual(
            profile,
            StoredProfile(displayName: "Office", configurationText: "synthetic wg-quick text")
        )
    }

    /// A failed configuration read must reach the caller as an error; an
    /// unconfigured tunnel is a different state and must never mask it.
    func testAFailedLoadIsThrownInsteadOfReadingAsNoProfile() async {
        calls.loadError = CocoaError(.fileReadUnknown)

        do {
            _ = try await system.savedProfile()
            XCTFail("a failed load must not read as no saved profile")
        } catch let error as CocoaError {
            XCTAssertEqual(error.code, .fileReadUnknown)
        } catch {
            XCTFail("unexpected error \(error)")
        }
    }

    // MARK: - Status

    func testTheCurrentStatusComesFromTheSystem() async {
        calls.currentStatus = .connected
        let active = await system.currentStatus()

        calls.currentStatus = .disconnected
        let inactive = await system.currentStatus()

        XCTAssertEqual(active, .active)
        XCTAssertEqual(inactive, .inactive)
    }

    func testACurrentTransitionReportsTheStateItStartedFrom() async {
        calls.currentStatus = .disconnecting
        let stopping = await system.currentStatus()

        calls.currentStatus = .connecting
        let starting = await system.currentStatus()

        XCTAssertEqual(stopping, .active, "a tunnel still up must read as active")
        XCTAssertEqual(starting, .inactive, "a tunnel not yet up must read as inactive")
    }

    func testTheStreamSkipsSignalsThatLeaveTheStateSettled() async {
        let received = Collected<TunnelSystemStatus>()
        let stream = system.statusStream()
        let collector = Task {
            for await status in stream {
                await received.append(status)
            }
        }
        defer { collector.cancel() }

        var reads = 0
        for status: NEVPNStatus in [.connecting, .connected, .reasserting, .disconnecting, .disconnected] {
            calls.currentStatus = status
            calls.signalStatusChange()
            reads += 1
            let caughtUp = await calls.waitForStatusReads(reads)
            XCTAssertTrue(caughtUp, "the stream consumer fell behind")
        }

        let settled = await received.waitForCount(3)
        XCTAssertEqual(
            settled, [.active, .active, .inactive],
            "transitions publish nothing; each settled status publishes its state"
        )
    }
}
