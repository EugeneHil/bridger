import Foundation
import NetworkExtension

/// A scriptable stand-in for the NetworkExtension calls: tests set the
/// state and outcomes, and it records what the adapters asked for.
final class ScriptedCalls: TunnelSystemCalling, @unchecked Sendable {
    private let changes: AsyncStream<Void>
    private let changesContinuation: AsyncStream<Void>.Continuation

    /// The first owned record. Setting it seeds the owned list, mirroring
    /// production where the single-record and every-record reads share one
    /// source; a removal clears it through the list.
    var record: SystemTunnelRecord? {
        get { ownedRecords.first }
        set { ownedRecords = newValue.map { [$0] } ?? [] }
    }

    var loadError: (any Error)?
    var saveError: (any Error)?
    var startError: (any Error)?
    var reply: Data?
    var currentStatus: NEVPNStatus = .invalid
    /// What loading every owned configuration returns for reconciliation.
    var ownedRecords: [SystemTunnelRecord] = []
    /// Replaces the owned list right after a scripted save, as the system
    /// would if another writer changed the preferences mid-flight.
    var ownedRecordsAfterSave: [SystemTunnelRecord]?
    var reverseOnSecondLoad = false
    private var ownedLoads = 0
    var ownedLoadError: (any Error)?
    var removeOwnedError: (any Error)?

    private(set) var saved: SystemTunnelRecord?
    private(set) var sentMessages: [Data] = []
    private(set) var removedPositions = IndexSet()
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
        // Production updates the first owned configuration in place, or
        // appends one; the list otherwise survives the save.
        if ownedRecords.isEmpty {
            ownedRecords = [record]
        } else {
            ownedRecords[0] = record
        }
        if let ownedRecordsAfterSave {
            ownedRecords = ownedRecordsAfterSave
        }
    }

    func loadOwnedRecords() async throws -> [SystemTunnelRecord] {
        if let ownedLoadError {
            throw ownedLoadError
        }
        ownedLoads += 1
        if reverseOnSecondLoad, ownedLoads == 2 {
            ownedRecords.reverse()
        }
        return ownedRecords
    }

    func removeOwnedRecords(selecting: @Sendable ([SystemTunnelRecord]) -> IndexSet) async throws {
        let records = try await loadOwnedRecords()
        let positions = selecting(records)
        removedPositions.formUnion(positions)
        if let removeOwnedError {
            throw removeOwnedError
        }
        for position in positions.sorted(by: >) where ownedRecords.indices.contains(position) {
            ownedRecords.remove(at: position)
        }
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
