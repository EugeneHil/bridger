import XCTest

// Fixtures for `TunnelControllerTests`: a scripted system observer, a
// scripted provider, a manually advanced clock and a sleeper whose rounds
// park until the test releases them.

enum MockFixtures {
    static let profileText = "synthetic wg-quick text"
}

final class MockSystemTunnel: TunnelSystemObserving, @unchecked Sendable {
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

final class MockTunnelProvider: TunnelProviderControlling, @unchecked Sendable {
    var startCalls = 0
    var stopCalls = 0
    var pendingHandshake: AsyncStream<CheckedContinuation<HandshakeInfo, Never>>.Continuation?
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
        if let pendingHandshake {
            return await withCheckedContinuation { pendingHandshake.yield($0) }
        }
        handshakeReplies.append(handshakeReply)
        return handshakeReply
    }
}

extension TunnelController {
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

/// A clock the test advances manually, so grace windows have a
/// deterministic boundary without real sleeps.
final class MockClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current = Date(timeIntervalSince1970: 1_000_000)

    var date: Date {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    func advance(by seconds: TimeInterval) {
        lock.lock()
        current = current.addingTimeInterval(seconds)
        lock.unlock()
    }
}

/// A sleeper whose rounds park until the test releases them, so the
/// controller's grace timer runs only when the test decides.
final class ParkedSleeps: @unchecked Sendable {
    private var continuations: [CheckedContinuation<Void, any Error>] = []
    private let lock = NSLock()

    func sleep(_: TimeInterval) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            lock.lock()
            continuations.append(continuation)
            lock.unlock()
        }
    }

    /// Waits until at least one sleeper is parked, so a release cannot race
    /// the timer's start.
    func waitForParked() async -> Bool {
        for _ in 0 ..< 200 {
            if parkedCount > 0 {
                return true
            }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        return false
    }

    /// Synchronous helper: NSLock is unavailable inside async contexts.
    private var parkedCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return continuations.count
    }

    func releaseAll() {
        lock.lock()
        let targets = continuations
        continuations = []
        lock.unlock()
        for continuation in targets {
            continuation.resume()
        }
    }
}
