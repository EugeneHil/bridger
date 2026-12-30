import XCTest

final class TunnelControllerTests: XCTestCase {
    private var system: MockSystemTunnel!
    private var provider: MockTunnelProvider!
    private var controller: TunnelController!

    override func setUp() {
        super.setUp()
        system = MockSystemTunnel()
        provider = MockTunnelProvider()
        controller = TunnelController(system: system, provider: provider, clock: {
            Date(timeIntervalSince1970: 1_000_000)
        })
    }

    override func tearDown() {
        controller = nil
        system = nil
        provider = nil
        super.tearDown()
    }

    // MARK: - Restore

    func testRefreshWithoutAProfileReportsAnUnconfiguredTunnel() async throws {
        try await controller.refresh()

        let snapshot = await controller.snapshot
        XCTAssertEqual(snapshot.connection, .disconnected)
        XCTAssertNil(snapshot.profile)
        XCTAssertEqual(snapshot.handshake, .unavailable)
        XCTAssertNil(snapshot.failure)
    }

    func testRefreshWithAProfileAndSystemOffReportsDisconnected() async throws {
        system.configured = true
        system.status = .inactive

        try await controller.refresh()

        let snapshot = await controller.snapshot
        XCTAssertEqual(snapshot.connection, .disconnected)
        XCTAssertEqual(snapshot.profile, MockSystemTunnel.profile)
        XCTAssertEqual(snapshot.handshake, .unavailable)
    }

    func testRefreshWithSystemOnReportsConnectedAndRequestsHandshake() async throws {
        system.configured = true
        system.status = .active

        try await controller.refresh()

        let snapshot = await controller.snapshot
        XCTAssertEqual(snapshot.connection, .connected)
        XCTAssertEqual(provider.handshakeRequests, 1)
        XCTAssertEqual(provider.handshakeReplies, [HandshakeInfo.none])
        XCTAssertEqual(snapshot.handshake, HandshakeInfo.none)
    }

    // MARK: - Connect

    func testConnectMovesToActivatingAndThenOn() async throws {
        system.configured = true
        try await controller.refresh()

        await controller.connect()

        var snapshot = await controller.snapshot
        XCTAssertEqual(snapshot.connection, .connecting)
        XCTAssertEqual(provider.startCalls, 1)

        await system.emit(.active)
        snapshot = await controller.waitForConnection(.connected)
        XCTAssertEqual(snapshot.connection, .connected)
    }

    func testRepeatedRapidTapsStartTheTunnelOnlyOnce() async throws {
        system.configured = true
        try await controller.refresh()

        guard let tunnel = controller else {
            XCTFail("controller fixture missing")
            return
        }
        async let first: Void = tunnel.connect()
        async let second: Void = tunnel.connect()
        async let third: Void = tunnel.connect()
        _ = await (first, second, third)

        XCTAssertEqual(provider.startCalls, 1, "rapid repeated taps must not re-enter the system start")
        let snapshot = await controller.snapshot
        XCTAssertEqual(snapshot.connection, .connecting)
    }

    func testDeniedPermissionRestoresAUsableAction() async throws {
        system.configured = true
        provider.startError = TunnelControllerError.permissionDenied
        try await controller.refresh()

        await controller.connect()

        let snapshot = await controller.snapshot
        XCTAssertEqual(snapshot.connection, .disconnected, "a failed operation must restore a usable action")
        XCTAssertEqual(snapshot.failure, .permissionDenied)
    }

    func testConnectWithoutAProfileDoesNothing() async {
        await controller.connect()

        let snapshot = await controller.snapshot
        XCTAssertEqual(snapshot.connection, .disconnected)
        XCTAssertEqual(provider.startCalls, 0)
    }

    // MARK: - Disconnect

    func testDisconnectMovesToDeactivatingAndThenOff() async throws {
        system.configured = true
        system.status = .active
        try await controller.refresh()

        await controller.disconnect()

        let snapshot = await controller.snapshot
        XCTAssertEqual(snapshot.connection, .disconnecting)
        XCTAssertEqual(provider.stopCalls, 1)

        await system.emit(.inactive)
        let settled = await controller.waitForConnection(.disconnected)
        XCTAssertEqual(settled.connection, .disconnected)
    }

    func testRepeatedDisconnectTapsStopOnlyOnce() async throws {
        system.configured = true
        system.status = .active
        try await controller.refresh()

        guard let tunnel = controller else {
            XCTFail("controller fixture missing")
            return
        }
        async let first: Void = tunnel.disconnect()
        async let second: Void = tunnel.disconnect()
        _ = await (first, second)

        XCTAssertEqual(provider.stopCalls, 1)
    }

    // MARK: - External disconnect

    func testExternalDisconnectClearsPendingStateWithoutAFailure() async throws {
        system.configured = true
        system.status = .active
        try await controller.refresh()

        await system.emit(.inactive)

        let snapshot = await controller.waitForConnection(.disconnected)
        XCTAssertEqual(snapshot.connection, .disconnected)
        XCTAssertNil(snapshot.failure, "an external disconnect is not an error")
    }

    // MARK: - Start grace

    /// A controller over a manually advanced clock and a parked sleeper, so
    /// the grace window and its timer are fully test-driven.
    private func makeGraceController(_ clock: MockClock, _ sleeps: ParkedSleeps) -> TunnelController {
        TunnelController(
            system: system,
            provider: provider,
            clock: { clock.date },
            sleep: { _ in try await sleeps.sleep(0) }
        )
    }

    /// An `.inactive` delivered right after start() returned can be a stale
    /// hand-off delivery; inside the grace window it must not declare the
    /// attempt failed.
    func testAnInactiveDeliveryInsideTheStartGraceIsNotAFailure() async throws {
        let clock = MockClock()
        let sleeps = ParkedSleeps()
        controller = makeGraceController(clock, sleeps)
        system.configured = true
        try await controller.refresh()

        await controller.connect()
        await system.emit(.inactive)

        let snapshot = await controller.snapshot
        XCTAssertEqual(snapshot.connection, .connecting, "a delivery inside the grace window is not a settled answer")
        XCTAssertNil(snapshot.failure)

        sleeps.releaseAll()
    }

    /// A start that never came up must still become visible: an `.inactive`
    /// delivered after the grace window settles the attempt as a failure.
    func testAnInactiveDeliveryAfterTheGraceFailsTheStart() async throws {
        let clock = MockClock()
        let sleeps = ParkedSleeps()
        controller = makeGraceController(clock, sleeps)
        system.configured = true
        try await controller.refresh()

        await controller.connect()
        clock.advance(by: TunnelController.startGracePeriod)
        await system.emit(.inactive)

        let snapshot = await controller.waitForConnection(.disconnected)
        XCTAssertEqual(snapshot.failure, .startFailed, "a start that never came up must be visible")

        sleeps.releaseAll()
    }

    /// The grace timer itself settles an attempt whose up callback never
    /// arrives at all, so the pending direction cannot get stuck.
    func testTheStartGraceTimerFailsAStartThatNeverCameUp() async throws {
        let clock = MockClock()
        let sleeps = ParkedSleeps()
        controller = makeGraceController(clock, sleeps)
        system.configured = true
        try await controller.refresh()

        await controller.connect()
        let parkedForFailure = await sleeps.waitForParked()
        XCTAssertTrue(parkedForFailure, "the grace timer must be parked before the release")
        clock.advance(by: TunnelController.startGracePeriod)
        sleeps.releaseAll()

        let snapshot = await controller.waitForConnection(.disconnected)
        XCTAssertEqual(snapshot.connection, .disconnected)
        XCTAssertEqual(snapshot.failure, .startFailed)
    }

    /// An up callback inside the grace window connects the tunnel, and the
    /// parked timer afterwards must not disturb the settled state.
    func testAnActiveInsideTheGraceConnectsAndSilencesTheTimer() async throws {
        let clock = MockClock()
        let sleeps = ParkedSleeps()
        controller = makeGraceController(clock, sleeps)
        system.configured = true
        try await controller.refresh()

        await controller.connect()
        await system.emit(.active)
        let parkedForSilence = await sleeps.waitForParked()
        XCTAssertTrue(parkedForSilence, "the grace timer must be parked before the release")
        clock.advance(by: TunnelController.startGracePeriod)
        sleeps.releaseAll()

        let snapshot = await controller.waitForConnection(.connected)
        XCTAssertEqual(snapshot.connection, .connected)
        XCTAssertNil(snapshot.failure)
    }

    func testAnInactiveStatusWhileDisconnectedRaisesNothingAndKeepsTheFailure() async throws {
        system.configured = true
        provider.startError = TunnelControllerError.permissionDenied
        try await controller.refresh()

        await controller.connect()
        let denied = await controller.snapshot
        XCTAssertEqual(denied.failure, .permissionDenied)

        await system.emit(.inactive)

        let snapshot = await controller.snapshot
        XCTAssertEqual(snapshot.connection, .disconnected)
        XCTAssertEqual(snapshot.failure, .permissionDenied, "a settled status must not overwrite the failure")
    }

    // MARK: - Presentation

    func testEverySnapshotChangeIsPublishedInOrder() async throws {
        system.configured = true
        let received = Collected<TunnelConnection>()
        let snapshots = controller.snapshots
        let collector = Task {
            for await snapshot in snapshots {
                await received.appendDistinct(snapshot.connection)
            }
        }
        defer { collector.cancel() }

        try await controller.refresh()
        await controller.connect()
        await system.emit(.active)

        let connections = await received.waitForCount(3)
        XCTAssertEqual(connections, [.disconnected, .connecting, .connected])
    }

    func testRefreshHandshakeAsksOnlyWhileConnected() async throws {
        system.configured = true
        try await controller.refresh()
        await controller.refreshHandshake()

        XCTAssertEqual(provider.handshakeRequests, 0, "a disconnected tunnel has no handshake to ask for")
    }

    /// A foreground refresh that lands while a connect is still pending must
    /// not declare the attempt failed; the pending direction survives until
    /// the system settles it.
    func testARefreshDuringAPendingConnectKeepsThePendingState() async throws {
        system.configured = true
        try await controller.refresh()

        provider.parkStart = true
        let target: TunnelController = controller
        let connecting = Task { await target.connect() }
        _ = await controller.waitForConnection(.connecting)

        try await controller.refresh()
        let refreshed = await controller.snapshot
        XCTAssertEqual(refreshed.connection, .connecting, "the pending connect must survive a refresh")
        XCTAssertNil(refreshed.failure, "a still-running start is not a failure")

        provider.releaseParkedStart()
        _ = await connecting.value
        await system.emit(.active)

        let settled = await controller.waitForConnection(.connected)
        XCTAssertEqual(settled.connection, .connected)
        XCTAssertNil(settled.failure)
    }

    // MARK: - Handshake

    func testStaleAndRecentHandshakesAreDistinguishedAtThreeMinutes() {
        let now = Date(timeIntervalSince1970: 1000)

        XCTAssertEqual(HandshakeInfo.recorded(Date(timeIntervalSince1970: 821)).staleness(at: now), .recent)
        XCTAssertEqual(HandshakeInfo.recorded(Date(timeIntervalSince1970: 820)).staleness(at: now), .stale)
        XCTAssertEqual(HandshakeInfo.none.staleness(at: now), .none)
        XCTAssertEqual(HandshakeInfo.unavailable.staleness(at: now), .unavailable)
    }
}

extension TunnelControllerTests {
    func testOldHandshakeCannotOverwriteAReconnectedTunnel() async throws {
        system.configured = true
        system.status = .active
        try await controller.refresh()
        let (requests, pending) = AsyncStream.makeStream(of: CheckedContinuation<HandshakeInfo, Never>.self)
        provider.pendingHandshake = pending
        let target = try XCTUnwrap(controller)
        let poll = Task { await target.refreshHandshake() }
        var iterator = requests.makeAsyncIterator()
        let request = await iterator.next()
        let old = try XCTUnwrap(request)
        provider.pendingHandshake = nil
        system.status = .inactive
        try await controller.refresh()
        system.status = .active
        try await controller.refresh()
        old.resume(returning: .unavailable)
        await poll.value
        let snapshot = await controller.snapshot
        XCTAssertEqual(snapshot.handshake, .none)
    }
}
