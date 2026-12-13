import Foundation

/// A valid wg-quick profile built from synthetic keys.
enum SyntheticProfile {
    static let privateKey = Data(repeating: 7, count: 32).base64EncodedString()
    static let peerKey = Data(repeating: 9, count: 32).base64EncodedString()

    static var text: String {
        [
            "[Interface]",
            "PrivateKey = \(privateKey)",
            "Address = 10.7.0.2/32",
            "DNS = 203.0.113.53",
            "",
            "[Peer]",
            "PublicKey = \(peerKey)",
            "AllowedIPs = 0.0.0.0/0, ::/0",
            "Endpoint = 203.0.113.7:51820",
        ].joined(separator: "\n")
    }

    static var file: ProfileFile {
        ProfileFile(suggestedName: "office", data: Data(text.utf8))
    }
}

/// Stands in for the file picker: returns what the test staged.
final class FilePicker: @unchecked Sendable {
    var file: ProfileFile?

    func pick() async -> ProfileFile? {
        file
    }
}

/// A clock the test advances by hand: each round waits until `advance()`.
actor FakeClock {
    private var waiters: [CheckedContinuation<Void, any Error>] = []

    func next() async throws {
        try await withCheckedThrowingContinuation { continuation in
            waiters.append(continuation)
        }
    }

    /// Whether a round is parked waiting for the test.
    func isWaiting() -> Bool {
        !waiters.isEmpty
    }

    /// Releases one waiting round.
    func advance() {
        guard !waiters.isEmpty else { return }
        waiters.removeFirst().resume()
    }

    /// Ends every parked round, as cancellation would.
    func finish() {
        let pending = waiters
        waiters = []
        pending.forEach { $0.resume(throwing: CancellationError()) }
    }
}
