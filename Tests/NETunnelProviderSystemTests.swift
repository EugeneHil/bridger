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

    func testSavedProfileComesFromTheOwnedRecord() async {
        calls.record = SystemTunnelRecord(profileReference: Data([1]), displayName: "Office")

        let reference = await system.savedProfileReference()
        let name = await system.savedDisplayName()

        XCTAssertEqual(reference, Data([1]))
        XCTAssertEqual(name, "Office")
    }

    func testAFailedLoadReadsAsNoSavedProfile() async {
        calls.record = SystemTunnelRecord(profileReference: Data([1]), displayName: "Office")
        calls.loadError = CocoaError(.fileReadUnknown)

        let reference = await system.savedProfileReference()
        let name = await system.savedDisplayName()

        XCTAssertNil(reference)
        XCTAssertNil(name)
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

    func testRemovalIgnoresAFailure() async {
        calls.removeError = vpnError(.configurationStale)

        await system.removeProfile()

        XCTAssertEqual(calls.removeCalls, 1)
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
