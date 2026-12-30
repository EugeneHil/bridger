import Foundation

/// The tunnel as the interface should present it.
enum TunnelConnection: Equatable, Sendable {
    /// Nothing is imported or the tunnel is down.
    case disconnected
    /// A connect request is pending with the system.
    case connecting
    /// The system reports the tunnel interface up.
    case connected
    /// A disconnect request is pending with the system.
    case disconnecting
}

/// What the provider knows about the last peer handshake. An active local
/// interface alone never proves the VPS is reachable.
enum HandshakeInfo: Equatable, Sendable {
    /// The tunnel is not up, so the question does not apply.
    case unavailable
    /// The tunnel is up but the provider has no handshake timestamp yet: the
    /// peer may be unreachable.
    case none
    case recorded(Date)

    /// Stale means the last recorded handshake is older than three minutes.
    func staleness(at now: Date) -> HandshakeStaleness {
        switch self {
        case .unavailable:
            .unavailable
        case .none:
            .none
        case let .recorded(date):
            now.timeIntervalSince(date) >= Self.staleAfterSeconds ? .stale : .recent
        }
    }

    static let staleAfterSeconds: TimeInterval = 3 * 60
}

enum HandshakeStaleness: Equatable, Sendable {
    case unavailable
    case none
    case recent
    case stale
}

enum TunnelFailure: Equatable, Sendable {
    case permissionDenied
    case startFailed
}

/// One presentation-ready tunnel state.
struct TunnelSnapshot: Equatable, Sendable {
    var connection: TunnelConnection
    var profile: StoredProfile?
    var handshake: HandshakeInfo
    var failure: TunnelFailure?
}

enum TunnelControllerError: Error, Equatable {
    case permissionDenied
    case startFailed
}

/// Observes the system VPN configuration (NETunnelProviderManager in the host
/// adapter): whether the app owns a configuration and whether its tunnel is
/// up, plus a stream of changes. Reading the saved profile throws when the
/// system configuration cannot be read: a failure must never surface as an
/// unconfigured tunnel.
protocol TunnelSystemObserving: Sendable {
    func currentStatus() async -> TunnelSystemStatus
    func statusStream() -> AsyncStream<TunnelSystemStatus>
    func savedProfile() async throws -> StoredProfile?
}

enum TunnelSystemStatus: Sendable, Equatable {
    case inactive
    case active
}

/// Drives the tunnel through the system and asks the provider for peer
/// status. Throwing `permissionDenied` must come from a system denial.
protocol TunnelProviderControlling: Sendable {
    func start() async throws
    func stop() async
    func requestHandshake() async -> HandshakeInfo
}

/// Keeps the presented tunnel state aligned with the system: pending
/// transitions carry their direction, external disconnects clear pending
/// state without raising an error, rapid repeated taps collapse into one
/// system call, and launch or foreground refresh restores the actual state.
actor TunnelController {
    private let system: any TunnelSystemObserving
    private let provider: any TunnelProviderControlling
    private let clock: @Sendable () -> Date
    /// Parks the start-grace settlement for the window's duration;
    /// replaceable in tests so the timer runs only when a test decides.
    private let sleep: @Sendable (TimeInterval) async throws -> Void

    /// The wall clock, replaceable in tests.
    nonisolated static let systemClock: @Sendable () -> Date = { Date() }

    /// The wall sleeper, replaceable in tests.
    nonisolated static let systemSleep: @Sendable (TimeInterval) async throws -> Void = { seconds in
        try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    /// After start() returns, the system still owes the first up callback;
    /// an `.inactive` inside this window can be a stale hand-off delivery,
    /// so the attempt waits for the window before its failure is declared.
    nonisolated static let startGracePeriod: TimeInterval = 3

    /// Every snapshot change in order, for presentation.
    nonisolated let snapshots: AsyncStream<TunnelSnapshot>
    private let snapshotContinuation: AsyncStream<TunnelSnapshot>.Continuation

    private(set) var snapshot = TunnelSnapshot(
        connection: .disconnected,
        profile: nil,
        handshake: .unavailable,
        failure: nil
    ) {
        didSet { snapshotContinuation.yield(snapshot) }
    }

    private var handshakeRequestID: UUID?
    private var hasProfile = false
    private var observing = false
    /// True from the moment a connect asks the system until its completion
    /// returns: while this holds, an observed `.inactive` is not a settled
    /// answer about the attempt.
    private var isStarting = false
    /// Set when start() returns and cleared by the first up callback or the
    /// settled failure: the boundary the grace window measures from.
    private var startReturnedAt: Date?

    init(
        system: any TunnelSystemObserving,
        provider: any TunnelProviderControlling,
        clock: @escaping @Sendable () -> Date = TunnelController.systemClock,
        sleep: @escaping @Sendable (TimeInterval) async throws -> Void = TunnelController.systemSleep
    ) {
        self.system = system
        self.provider = provider
        self.clock = clock
        self.sleep = sleep
        let (stream, continuation) = AsyncStream.makeStream(of: TunnelSnapshot.self)
        snapshots = stream
        snapshotContinuation = continuation
    }

    /// Restores the state at launch and again on foreground. Throws when the
    /// saved profile cannot be read: the caller decides how the failure
    /// surfaces, and the snapshot keeps its previous values.
    func refresh() async throws {
        let profile = try await system.savedProfile()
        hasProfile = profile != nil
        snapshot.profile = profile
        snapshot.failure = nil
        await observeSystem()
        let status = await system.currentStatus()
        await applySystemStatus(status)
    }

    /// Starts the tunnel once; further taps during a pending activation are
    /// ignored. After start() returns, the attempt waits inside the grace
    /// window for the system's first up callback, and the timer settles it
    /// as a visible failure if the callback never comes.
    func connect() async {
        guard hasProfile, snapshot.connection == .disconnected else { return }
        snapshot.failure = nil
        snapshot.connection = .connecting
        isStarting = true
        do {
            try await provider.start()
            isStarting = false
            startReturnedAt = clock()
            scheduleStartGraceSettlement()
        } catch TunnelControllerError.permissionDenied {
            isStarting = false
            snapshot.connection = .disconnected
            snapshot.failure = .permissionDenied
        } catch {
            isStarting = false
            snapshot.connection = .disconnected
            snapshot.failure = .startFailed
        }
    }

    /// Stops the tunnel once; further taps during a pending deactivation are
    /// ignored.
    func disconnect() async {
        guard snapshot.connection == .connected else { return }
        handshakeRequestID = nil
        snapshot.connection = .disconnecting
        await provider.stop()
    }

    /// Asks the provider for the last peer handshake and publishes it.
    func refreshHandshake() async {
        guard snapshot.connection == .connected else { return }
        await pollHandshake()
    }

    private func observeSystem() async {
        guard !observing else { return }
        observing = true
        let stream = system.statusStream()
        Task {
            for await status in stream {
                await self.applySystemStatus(status)
            }
        }
    }

    private func applySystemStatus(_ status: TunnelSystemStatus) async {
        switch status {
        case .inactive:
            handshakeRequestID = nil
            if isStarting {
                // The start attempt is still in flight; its own completion
                // reports the outcome, and a refresh that lands meanwhile
                // must not declare it failed.
                return
            }
            if snapshot.connection == .connecting {
                // start() returned but the system owes its first up
                // callback; an `.inactive` inside the grace window can be a
                // stale hand-off delivery, and the timer settles the attempt
                // if the callback never comes.
                if isWithinStartGrace {
                    return
                }
                // The start attempt never came up: surface it instead of
                // silently returning to the connect button.
                startReturnedAt = nil
                snapshot.connection = .disconnected
                snapshot.failure = .startFailed
            } else {
                // An external disconnect or a stop settles here; an already
                // disconnected tunnel keeps its failure.
                snapshot.connection = .disconnected
                snapshot.handshake = .unavailable
            }
        case .active:
            startReturnedAt = nil
            snapshot.connection = .connected
            snapshot.handshake = .unavailable
            await pollHandshake()
        }
    }

    /// Whether start() returned recently enough that an observed `.inactive`
    /// may still be a stale hand-off delivery.
    private var isWithinStartGrace: Bool {
        guard let returned = startReturnedAt else { return false }
        return clock().timeIntervalSince(returned) < Self.startGracePeriod
    }

    /// Fails a start whose up callback never arrives: once the grace window
    /// has passed with the attempt still pending, it settles as a visible
    /// failure instead of a stuck connecting state. Stale timers and an
    /// in-flight attempt fall through the guards harmlessly.
    private func scheduleStartGraceSettlement() {
        Task { [self] in
            try? await sleep(Self.startGracePeriod)
            settleExpiredStart()
        }
    }

    private func settleExpiredStart() {
        guard !isStarting, snapshot.connection == .connecting,
              let returned = startReturnedAt,
              clock().timeIntervalSince(returned) >= Self.startGracePeriod
        else { return }
        startReturnedAt = nil
        snapshot.connection = .disconnected
        snapshot.failure = .startFailed
    }

    private func pollHandshake() async {
        let requestID = UUID()
        handshakeRequestID = requestID
        let reply = await provider.requestHandshake()
        if handshakeRequestID == requestID, snapshot.connection == .connected {
            snapshot.handshake = reply
        }
    }
}
