import XCTest

final class TunnelControllerTests: XCTestCase {
    private var system: MockSystemTunnel!
    private var provider: MockTunnelProvider!
    private var controller: TunnelController!

    override func setUp() {
        super.setUp()
        system = MockSystemTunnel()
        provider = MockTunnelProvider()
        controller = TunnelController(system: system, provider: provider) {
            Date(timeIntervalSince1970: 1_000_000)
        }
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

    func testASettledInactiveWhileConnectingBecomesAStartFailure() async throws {
        system.configured = true
        try await controller.refresh()

        await controller.connect()
        await system.emit(.inactive)

        let snapshot = await controller.waitForConnection(.disconnected)
        XCTAssertEqual(snapshot.failure, .startFailed, "a start that never came up must be visible")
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

// MARK: - Fixtures

private enum MockFixtures {
    static let profileText = "synthetic wg-quick text"
}

private final class MockSystemTunnel: TunnelSystemObserving, @unchecked Sendable {
    static let profile = StoredProfile(displayName: "Office", configurationText: MockFixtures.profileText)

    var configured = false
    var status: TunnelSystemStatus = .inactive
    private var continuations: [UUID: AsyncStream<TunnelSystemStatus>.Continuation] = [:]
    private let lock = NSLock()

    func currentStatus() async -> TunnelSystemStatus {
        status
    }

    func statusStream() -> AsyncStream<TunnelSystemStatus> {
        AsyncStream(bufferingPolicy: .unbounded) { continuation in
            let id = UUID()
            self.lock.lock()
            self.continuations[id] = continuation
            self.lock.unlock()
            continuation.onTermination = { _ in
                self.lock.lock()
                self.continuations.removeValue(forKey: id)
                self.lock.unlock()
            }
        }
    }

    func savedProfile() async throws -> StoredProfile? {
        configured ? Self.profile : nil
    }

    func emit(_ newStatus: TunnelSystemStatus) async {
        status = newStatus
        broadcast(newStatus)
        // Let the controller's pump task consume the event.
        try? await Task.sleep(nanoseconds: 20_000_000)
    }

    /// Synchronous helper: NSLock is unavailable inside async contexts.
    private func broadcast(_ newStatus: TunnelSystemStatus) {
        lock.lock()
        let targets = Array(continuations.values)
        lock.unlock()
        for continuation in targets {
            continuation.yield(newStatus)
        }
    }
}

private final class MockTunnelProvider: TunnelProviderControlling, @unchecked Sendable {
    var startCalls = 0
    var stopCalls = 0
    var handshakeRequests = 0
    var handshakeReplies: [HandshakeInfo] = []
    var handshakeReply: HandshakeInfo = .none
    var startError: Error?
    /// When set, `start` suspends until `releaseParkedStart` resumes it, so
    /// a test can interleave actor work with an in-flight system call.
    var parkStart = false

    private var parkedStarts: [CheckedContinuation<Void, any Error>] = []
    private let lock = NSLock()

    func start() async throws {
        startCalls += 1
        if parkStart {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                lock.lock()
                parkedStarts.append(continuation)
                lock.unlock()
            }
        }
        if let startError {
            throw startError
        }
    }

    func releaseParkedStart() {
        lock.lock()
        let targets = parkedStarts
        parkedStarts = []
        lock.unlock()
        for continuation in targets {
            continuation.resume()
        }
    }

    func stop() async {
        stopCalls += 1
    }

    func requestHandshake() async -> HandshakeInfo {
        handshakeRequests += 1
        handshakeReplies.append(handshakeReply)
        return handshakeReply
    }
}

private extension TunnelController {
    /// Polls until the controller settles on the expected connection state.
    func waitForConnection(
        _ target: TunnelConnection,
        attempts: Int = 100
    ) async -> TunnelSnapshot {
        var current = snapshot
        for _ in 0 ..< attempts where current.connection != target {
            try? await Task.sleep(nanoseconds: 20_000_000)
            current = snapshot
        }
        return current
    }
}
