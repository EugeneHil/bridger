import NetworkExtension
import XCTest

@MainActor
final class AppModelTests: XCTestCase {
    private let calls = ScriptedCalls()
    private let keychain = FakeKeychain()
    private let picker = FilePicker()
    private let clock = FakeClock()
    private var store: ProfileStore!
    private var model: AppModel!

    override func setUp() async throws {
        store = ProfileStore(
            secrets: KeychainSecretStore(client: keychain, accessGroup: nil),
            preferences: NETunnelProviderSystem(calls: calls)
        )
        model = AppModel(
            controller: TunnelController(
                system: StoredProfileObserving(calls: calls, store: store),
                provider: NETunnelProviderSystem(calls: calls)
            ),
            store: store,
            pickFile: { [picker] in await picker.pick() },
            sleep: { [clock] _ in try await clock.next() }
        )
    }

    override func tearDown() async throws {
        await clock.finish()
    }

    // MARK: - Fixtures

    private func startWithAnInstalledProfile(connected: Bool = false) async throws {
        try await store.save(PreparedProfile(displayName: "Office", configurationText: SyntheticProfile.text))
        calls.currentStatus = connected ? .connected : .disconnected
        model.start()
        let wanted: TunnelConnection = connected ? .connected : .disconnected
        _ = await model.settle { $0.hasProfile && $0.connection == wanted }
    }

    /// Publishes a settled status and waits for the model to follow.
    private func publish(_ status: NEVPNStatus) async {
        let before = calls.statusReads
        calls.currentStatus = status
        calls.signalStatusChange()
        _ = await calls.waitForStatusReads(before + 1)
    }

    /// Waits for the first refresh, whose result equals the initial state
    /// when nothing is saved.
    private func settleAfterRefresh() async throws {
        _ = await calls.waitForStatusReads(1)
        try? await Task.sleep(nanoseconds: 60_000_000)
    }

    /// Releases one clock round and waits until the model waits again.
    private func advanceClock() async {
        await clock.advance()
        for _ in 0 ..< 100 {
            if await clock.isWaiting() {
                return
            }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    // MARK: - Start

    func testStartWithoutAProfileOffersTheImportAction() async throws {
        model.start()
        try await settleAfterRefresh()
        let state = model.state

        XCTAssertEqual(state.dashboard.actionTitle, "Add a tunnel")
        XCTAssertFalse(state.canEditProfile)
    }

    func testStartShowsTheSavedProfileAsReadyToConnect() async throws {
        try await startWithAnInstalledProfile()
        let state = model.state

        XCTAssertTrue(state.hasProfile)
        XCTAssertEqual(state.connection, TunnelConnection.disconnected)
        XCTAssertEqual(state.dashboard.statusText, "Office")
        XCTAssertTrue(state.canEditProfile)
    }

    // MARK: - Foreground refresh

    func testRefreshPicksUpAChangeMadeWhileNoSignalWasDelivered() async throws {
        model.start()
        try await settleAfterRefresh()
        let initialHasProfile = model.state.hasProfile
        XCTAssertFalse(initialHasProfile)

        // A profile appears without the change stream firing.
        try await store.save(PreparedProfile(displayName: "Office", configurationText: SyntheticProfile.text))

        await model.refresh()
        let refreshed = model.state

        XCTAssertTrue(refreshed.hasProfile, "the refresh must pick up what the stream missed")
        XCTAssertEqual(refreshed.dashboard.statusText, "Office")
        XCTAssertEqual(refreshed.dashboard.actionTitle, "Connect")
    }

    func testRefreshWhileConnectedRereadsTheHandshake() async throws {
        try await startWithAnInstalledProfile(connected: true)
        let requestsBefore = calls.sentMessages.count

        calls.reply = TunnelProviderMessage.handshakeReply(Date())
        await model.refresh()
        let refreshed = await model.settle { $0.dashboard.handshakeLine != nil }

        XCTAssertGreaterThan(
            calls.sentMessages.count, requestsBefore,
            "a foreground refresh must ask the provider for the handshake again"
        )
        XCTAssertEqual(refreshed.dashboard.handshakeLine, "Last handshake 0 min ago")
    }

    // MARK: - Configuration load failures

    /// A failed configuration read must surface as an actionable notice
    /// instead of the empty state an unconfigured tunnel shows.
    func testALoadFailureAtLaunchShowsANoticeInsteadOfAnEmptyState() async {
        calls.loadError = CocoaError(.fileReadUnknown)
        model.start()

        let failed = await model.settle { $0.notice != nil }

        XCTAssertEqual(failed.notice, AppNotice.loadFailed)
        XCTAssertFalse(failed.hasProfile)
    }

    /// The next successful refresh retires the notice and restores the state.
    func testARecoveredLoadClearsTheNoticeOnTheNextRefresh() async throws {
        calls.loadError = CocoaError(.fileReadUnknown)
        model.start()
        _ = await model.settle { $0.notice != nil }

        calls.loadError = nil
        try await store.save(PreparedProfile(displayName: "Office", configurationText: SyntheticProfile.text))
        await model.refresh()

        let recovered = model.state
        XCTAssertNil(recovered.notice)
        XCTAssertTrue(recovered.hasProfile)
        XCTAssertEqual(recovered.connection, TunnelConnection.disconnected)
    }

    // MARK: - Primary action

    func testThePrimaryActionConnectsAndDisconnectsThroughTheSystem() async throws {
        try await startWithAnInstalledProfile()

        await model.primaryAction()
        let connecting = await model.settle { $0.connection == TunnelConnection.connecting }
        XCTAssertEqual(connecting.connection, TunnelConnection.connecting)
        await publish(.connected)
        let connected = await model.settle { $0.connection == .connected }
        XCTAssertEqual(connected.dashboard.actionTitle, "Disconnect")

        await model.primaryAction()
        XCTAssertEqual(calls.stopCalls, 1)
        await publish(.disconnected)
        let disconnected = await model.settle { $0.connection == .disconnected }
        XCTAssertEqual(disconnected.dashboard.actionTitle, "Connect")
    }

    // MARK: - Import preview

    func testAPickedFileBecomesAPreviewAndNothingIsSavedYet() async {
        picker.file = SyntheticProfile.file
        model.start()

        await model.primaryAction()
        let preview = model.state.importPreview

        XCTAssertEqual(preview?.displayName, "office")
        XCTAssertEqual(preview?.details.endpoint, "203.0.113.7:51820")
        XCTAssertEqual(preview?.details.routes, ["0.0.0.0/0", "::/0"])
        XCTAssertEqual(preview?.details.dns, "203.0.113.53")
        XCTAssertNil(calls.record, "nothing may be saved before the user confirms")
        XCTAssertTrue(keychain.items.isEmpty, "no secret may be stored before the user confirms")
    }

    func testAnInvalidFileBecomesAnActionableMessageWithoutASecret() async {
        picker.file = ProfileFile(suggestedName: "two", data: Data((SyntheticProfile.text + "\n[Peer]\n").utf8))
        model.start()

        await model.primaryAction()
        let notice = model.state.notice

        XCTAssertEqual(notice, ProfileImport.Failure.multiplePeerSections.message)
        let previewAfterRejection = model.state.importPreview
        XCTAssertNil(previewAfterRejection)
        XCTAssertFalse(notice?.contains(SyntheticProfile.privateKey) ?? true)
        XCTAssertNil(calls.record)
    }

    func testACancelledPickerChangesNothing() async {
        picker.file = nil
        model.start()

        await model.primaryAction()

        let unchanged = model.state == AppState.initial
        XCTAssertTrue(unchanged)
    }

    func testCancelDiscardsThePreview() async {
        picker.file = SyntheticProfile.file
        model.start()
        await model.primaryAction()

        model.cancelImport()

        let previewAfterCancel = model.state.importPreview
        XCTAssertNil(previewAfterCancel)
        XCTAssertNil(calls.record)
        XCTAssertTrue(keychain.items.isEmpty)
    }

    // MARK: - Confirming

    func testConfirmSavesUnderTheEditedNameAndOffersToConnect() async throws {
        picker.file = SyntheticProfile.file
        model.start()
        await model.primaryAction()
        model.renameImport("  Home  ")

        await model.confirmImport()
        let state = await model.settle { $0.hasProfile }

        let restored = try await store.restore()
        XCTAssertEqual(restored?.displayName, "Home")
        XCTAssertEqual(restored?.configurationText, SyntheticProfile.text)
        XCTAssertNil(state.importPreview)
        XCTAssertEqual(state.dashboard.actionTitle, "Connect")
    }

    func testADeniedPermissionKeepsThePreviewSoTheUserCanRetry() async throws {
        picker.file = SyntheticProfile.file
        model.start()
        await model.primaryAction()
        calls.saveError = ProfileStoreError.permissionDenied

        await model.confirmImport()
        let denied = model.state

        XCTAssertEqual(denied.notice, AppNotice.permissionDenied)
        XCTAssertNotNil(denied.importPreview, "a retry must not need the file again")
        XCTAssertTrue(keychain.items.isEmpty, "a refused save must leave no secret behind")
        XCTAssertNil(calls.record)

        calls.saveError = nil
        await model.confirmImport()
        let restored = try await store.restore()
        XCTAssertEqual(restored?.displayName, "office")
        let retryNotice = model.state.notice
        XCTAssertNil(retryNotice)
    }

    func testAFailedReplacementKeepsThePreviousProfileUsable() async throws {
        try await startWithAnInstalledProfile()
        picker.file = ProfileFile(suggestedName: "home", data: Data(SyntheticProfile.text.utf8))
        await model.importProfile()
        calls.saveError = CocoaError(.fileWriteUnknown)

        await model.confirmImport()

        let failureNotice = model.state.notice
        XCTAssertEqual(failureNotice, AppNotice.saveFailed)
        let restored = try await store.restore()
        XCTAssertEqual(restored?.displayName, "Office")
    }

    func testAReplacementIsRefusedWhileTheTunnelIsConnected() async throws {
        try await startWithAnInstalledProfile(connected: true)
        picker.file = SyntheticProfile.file
        await model.importProfile()

        await model.confirmImport()

        let refusal = model.state.notice
        XCTAssertEqual(refusal, AppNotice.replaceWhileConnected)
        let restored = try await store.restore()
        XCTAssertEqual(restored?.displayName, "Office")
    }

    // MARK: - Removal

    func testRemovalNeedsAConfirmationAndOnlyWorksWhileDisconnected() async throws {
        try await startWithAnInstalledProfile(connected: true)
        model.requestRemoval()
        let pendingWhileConnected = model.state.isRemovalPending
        XCTAssertFalse(pendingWhileConnected, "a connected tunnel must not be removed")

        await publish(.disconnected)
        _ = await model.settle { $0.connection == .disconnected }
        model.requestRemoval()
        let pendingWhileDisconnected = model.state.isRemovalPending
        XCTAssertTrue(pendingWhileDisconnected)

        await model.confirmRemoval()
        let state = await model.settle { !$0.hasProfile }

        let restored = try await store.restore()
        XCTAssertNil(restored)
        XCTAssertTrue(keychain.items.isEmpty, "removal must delete the secret too")
        XCTAssertFalse(state.isRemovalPending)
        XCTAssertEqual(state.dashboard.actionTitle, "Add a tunnel")
    }

    // MARK: - Handshake clock

    func testTheHandshakeIsRefreshedOnlyWhileConnected() async throws {
        try await startWithAnInstalledProfile()
        await advanceClock()

        XCTAssertEqual(calls.sentMessages, [], "a disconnected tunnel has no handshake to refresh")
        let idleLine = model.state.dashboard.handshakeLine
        XCTAssertNil(idleLine)

        calls.reply = TunnelProviderMessage.handshakeReply(Date())
        await model.primaryAction()
        await publish(.connected)
        let connected = await model.settle { $0.dashboard.handshakeLine != nil }
        let before = calls.sentMessages.count
        await advanceClock()

        XCTAssertEqual(calls.sentMessages.count, before + 1, "each round asks the provider again while connected")
        XCTAssertEqual(connected.dashboard.handshakeLine, "Last handshake 0 min ago")
    }
}

private extension AppModel {
    /// Waits until the state satisfies `condition`, then returns it.
    func settle(_ condition: @MainActor (AppState) -> Bool) async -> AppState {
        for _ in 0 ..< 100 where !condition(state) {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return state
    }
}

extension AppModelTests {
    func testRemovalFailureKeepsTheProfileAndShowsANotice() async throws {
        try await startWithAnInstalledProfile()
        calls.removeOwnedError = CocoaError(.fileWriteUnknown)
        model.requestRemoval()
        await model.confirmRemoval()

        let notice = model.state.notice
        let restored = try await store.restore()
        XCTAssertEqual(notice, AppNotice.removalFailed)
        XCTAssertNotNil(restored)
    }

    func testConnectingDuringRemovalConfirmationPreventsRemoval() async throws {
        try await startWithAnInstalledProfile()
        model.requestRemoval()
        await publish(.connected)
        _ = await model.settle { $0.connection == .connected }
        await model.confirmRemoval()

        let restored = try await store.restore()
        XCTAssertNotNil(restored)
    }
}
