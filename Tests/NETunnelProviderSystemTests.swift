import NetworkExtension
import XCTest

final class NETunnelProviderSystemTests: XCTestCase {
    private let calls = ScriptedCalls()
    private lazy var system = NETunnelProviderSystem(calls: calls)

    /// The denial a refused permission prompt has always produced.
    private func deniedPermission() -> NSError {
        NSError(domain: "NETunnelProviderManagerErrorDomain", code: 1)
    }

    private func vpnError(_ code: NEVPNError.Code) -> NEVPNError {
        NEVPNError(_nsError: NSError(domain: NEVPNErrorDomain, code: code.rawValue))
    }

    // MARK: - Saved configuration

    func testSavedProfileComesFromTheOwnedRecord() async throws {
        calls.record = SystemTunnelRecord(profileReference: Data([1]), displayName: "Office")

        let reference = try await system.savedProfileReference()
        let name = try await system.savedDisplayName()

        XCTAssertEqual(reference, Data([1]))
        XCTAssertEqual(name, "Office")
    }

    func testAFailedLoadIsThrownInsteadOfReadingAsNoProfile() async {
        calls.record = SystemTunnelRecord(profileReference: Data([1]), displayName: "Office")
        calls.loadError = CocoaError(.fileReadUnknown)

        do {
            _ = try await system.savedProfileReference()
            XCTFail("a failed load must not read as no saved profile")
        } catch let error as CocoaError {
            XCTAssertEqual(error.code, .fileReadUnknown)
        } catch {
            XCTFail("unexpected error \(error)")
        }
    }

    func testSavingStoresTheReferenceAndTheDisplayName() async throws {
        try await system.saveProfile(reference: Data([2]), displayName: "Home")

        XCTAssertEqual(calls.saved, SystemTunnelRecord(profileReference: Data([2]), displayName: "Home"))
    }

    func testASystemPermissionDenialIsReportedAsPermissionDenied() async {
        calls.saveError = deniedPermission()

        do {
            try await system.saveProfile(reference: Data([2]), displayName: "Home")
            XCTFail("save must fail when the system denies permission")
        } catch let error as ProfileStoreError {
            XCTAssertEqual(error, .permissionDenied)
        } catch {
            XCTFail("unexpected error \(error)")
        }
    }

    func testAVPUDisabledByPolicyIsReportedAsPermissionDenied() async {
        calls.saveError = vpnError(.configurationDisabled)

        do {
            try await system.saveProfile(reference: Data([2]), displayName: "Home")
            XCTFail("save must fail when a policy disables VPN")
        } catch let error as ProfileStoreError {
            XCTAssertEqual(error, .permissionDenied)
        } catch {
            XCTFail("unexpected error \(error)")
        }
    }

    func testOtherSaveFailuresPassThroughUnchanged() async {
        calls.saveError = CocoaError(.fileWriteUnknown)

        do {
            try await system.saveProfile(reference: Data([2]), displayName: "Home")
            XCTFail("save must fail when the system fails")
        } catch let error as CocoaError {
            XCTAssertEqual(error.code, .fileWriteUnknown)
        } catch {
            XCTFail("unexpected error \(error)")
        }
    }

    // MARK: - Duplicate reconciliation

    /// Saving must leave exactly one owned configuration: duplicates from
    /// interrupted saves carry a different record and retire after the
    /// successful save. The save updates the first entry in place, so the
    /// stale first record becomes the saved one.
    func testSavingRetiresDuplicatesThatDifferFromTheSavedRecord() async throws {
        let saved = SystemTunnelRecord(profileReference: Data([2]), displayName: "Home")
        let stale = SystemTunnelRecord(profileReference: Data([1]), displayName: "Office")
        calls.ownedRecords = [stale, saved, stale]

        try await system.saveProfile(reference: Data([2]), displayName: "Home")

        XCTAssertEqual(calls.saved, saved)
        XCTAssertEqual(calls.removedPositions, IndexSet([1, 2]))
    }

    func testReorderingBetweenLoadsCannotDeleteTheSavedRecord() async throws {
        let saved = SystemTunnelRecord(profileReference: Data([2]), displayName: "Home")
        let stale = SystemTunnelRecord(profileReference: Data([1]), displayName: "Office")
        calls.ownedRecords = [stale, stale]
        calls.reverseOnSecondLoad = true

        try await system.saveProfile(reference: Data([2]), displayName: "Home")

        XCTAssertEqual(calls.ownedRecords, [saved])
    }

    /// Duplicates identical to the saved record collapse onto the first, so
    /// a repeated interrupted save cannot accumulate entries.
    func testSavingCollapsesIdenticalDuplicatesOntoOne() async throws {
        let saved = SystemTunnelRecord(profileReference: Data([2]), displayName: "Home")
        calls.ownedRecords = [saved, saved, saved]

        try await system.saveProfile(reference: Data([2]), displayName: "Home")

        XCTAssertEqual(calls.removedPositions, IndexSet([1, 2]))
    }

    /// The save has landed when reconciliation runs, so a failed reload is
    /// not a save failure; the duplicates retire on the next save.
    func testAFailedReloadAfterASuccessfulSaveIsNotASaveFailure() async throws {
        calls.ownedLoadError = CocoaError(.fileReadUnknown)

        try await system.saveProfile(reference: Data([2]), displayName: "Home")

        XCTAssertTrue(calls.removedPositions.isEmpty)
    }

    /// If the reload does not show the saved record, the preferences changed
    /// mid-flight; reconciliation must not delete everything it sees.
    func testAReloadWithoutTheSavedRecordRetiresNothing() async throws {
        let stale = SystemTunnelRecord(profileReference: Data([1]), displayName: "Office")
        calls.ownedRecordsAfterSave = [stale]

        try await system.saveProfile(reference: Data([2]), displayName: "Home")

        XCTAssertTrue(calls.removedPositions.isEmpty)
    }

    /// A confirmed removal must retire every owned configuration, not only
    /// the first match, so duplicates cannot outlive the removal.
    func testRemovalRetiresEveryOwnedConfiguration() async {
        let stale = SystemTunnelRecord(profileReference: Data([1]), displayName: "Office")
        calls.ownedRecords = [stale, stale, stale]

        await system.removeProfile()

        XCTAssertEqual(calls.removedPositions, IndexSet([0, 1, 2]))
    }

    /// A removal that cannot enumerate the configurations leaves them for a
    /// later removal instead of removing an arbitrary subset.
    func testARemovalThatCannotEnumerateLeavesEverythingAlone() async {
        calls.ownedLoadError = CocoaError(.fileReadUnknown)

        await system.removeProfile()

        XCTAssertTrue(calls.removedPositions.isEmpty)
    }

    // MARK: - Session

    func testADeniedPermissionOnStartIsReportedAsPermissionDenied() async {
        calls.startError = deniedPermission()

        do {
            try await system.start()
            XCTFail("start must fail when the system denies permission")
        } catch let error as TunnelControllerError {
            XCTAssertEqual(error, .permissionDenied)
        } catch {
            XCTFail("unexpected error \(error)")
        }
    }

    func testAVPUDisabledByPolicyIsAPermissionDenialOnStart() async {
        calls.startError = vpnError(.configurationDisabled)

        do {
            try await system.start()
            XCTFail("start must fail when a policy disables VPN")
        } catch let error as TunnelControllerError {
            XCTAssertEqual(error, .permissionDenied)
        } catch {
            XCTFail("unexpected error \(error)")
        }
    }

    func testOtherStartFailuresReadAsStartFailed() async {
        calls.startError = CocoaError(.fileReadUnknown)

        do {
            try await system.start()
            XCTFail("start must fail when the system fails")
        } catch let error as TunnelControllerError {
            XCTAssertEqual(error, .startFailed)
        } catch {
            XCTFail("unexpected error \(error)")
        }
    }

    func testTheHandshakeComesFromTheProvidersReply() async {
        calls.reply = TunnelProviderMessage.handshakeReply(Date(timeIntervalSince1970: 1_700_000_000))
        let recorded = await system.requestHandshake()

        calls.reply = Data()
        let none = await system.requestHandshake()

        calls.reply = nil
        let unavailable = await system.requestHandshake()

        XCTAssertEqual(calls.sentMessages, [Data([1]), Data([1]), Data([1])])
        XCTAssertEqual(recorded, .recorded(Date(timeIntervalSince1970: 1_700_000_000)))
        XCTAssertEqual(none, HandshakeInfo.none)
        XCTAssertEqual(unavailable, HandshakeInfo.unavailable)
    }

    // MARK: - Status

    func testPermissionIsOnlyRecognizedFromTheSystemsOwnDenials() {
        XCTAssertTrue(NETunnelProviderSystem.isPermissionDenied(deniedPermission()))
        XCTAssertTrue(NETunnelProviderSystem.isPermissionDenied(vpnError(.configurationDisabled)))
        XCTAssertFalse(NETunnelProviderSystem.isPermissionDenied(vpnError(.configurationInvalid)))
        XCTAssertFalse(NETunnelProviderSystem.isPermissionDenied(CocoaError(.fileReadUnknown)))
    }

    func testTransitionalStatusesPublishNothingAndSettledOnesPublishTheirState() {
        XCTAssertNil(NETunnelProviderSystem.change(from: .connecting))
        XCTAssertNil(NETunnelProviderSystem.change(from: .disconnecting))
        XCTAssertEqual(NETunnelProviderSystem.change(from: .connected), .active)
        XCTAssertEqual(NETunnelProviderSystem.change(from: .reasserting), .active)
        XCTAssertEqual(NETunnelProviderSystem.change(from: .disconnected), .inactive)
        XCTAssertEqual(NETunnelProviderSystem.change(from: .invalid), .inactive)
    }
}
