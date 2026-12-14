import Foundation
import NetworkExtension

/// A scriptable stand-in for the NetworkExtension calls: tests set the
/// state and outcomes, and it records what the adapters asked for.
final class ScriptedCalls: TunnelSystemCalling, @unchecked Sendable {
    private let changes: AsyncStream<Void>
    private let changesContinuation: AsyncStream<Void>.Continuation

    /// What loading the saved configuration returns.
    var record: SystemTunnelRecord?
    var loadError: (any Error)?
    var saveError: (any Error)?
    var removeError: (any Error)?
    var startError: (any Error)?
    var reply: Data?
    var currentStatus: NEVPNStatus = .invalid

    private(set) var saved: SystemTunnelRecord?
    private(set) var sentMessages: [Data] = []
    private(set) var removeCalls = 0
    private(set) var stopCalls = 0
    private(set) var startCalls = 0
    private(set) var statusReads = 0

    init() {
        let (stream, continuation) = AsyncStream.makeStream(of: Void.self)
        changes = stream
        changesContinuation = continuation
    }

    var statusChanges: AsyncStream<Void> {
        changes
    }

    func loadRecord() async throws -> SystemTunnelRecord? {
        if let loadError {
            throw loadError
        }
        return record
    }

    func save(_ record: SystemTunnelRecord) async throws {
        if let saveError {
            throw saveError
        }
        saved = record
        self.record = record
    }

    func remove() async throws {
        removeCalls += 1
        if let removeError {
            throw removeError
        }
        record = nil
    }

    func status() async -> NEVPNStatus {
        statusReads += 1
        return currentStatus
    }

    func start() async throws {
        startCalls += 1
        if let startError {
            throw startError
        }
    }

    func stop() async {
        stopCalls += 1
    }

    func send(_ message: Data) async -> Data? {
        sentMessages.append(message)
        return reply
    }

    /// Posts a status change notification, as the system would.
    func signalStatusChange() {
        changesContinuation.yield()
    }

    /// Lets a stream consumer process signals until it read the status
    /// `count` times, then reports whether it got that far.
    func waitForStatusReads(_ count: Int) async -> Bool {
        for _ in 0 ..< 100 where statusReads < count {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return statusReads >= count
    }
}
