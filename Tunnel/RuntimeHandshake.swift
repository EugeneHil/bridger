import Foundation

/// Reads the last peer handshake out of the engine's runtime configuration
/// dump. The dump also carries key material, so it never leaves the
/// provider: only the timestamp does.
enum RuntimeHandshake {
    private static let secondsKey = "last_handshake_time_sec="

    /// The most recent peer handshake, or nil when none was recorded.
    static func lastHandshake(in dump: String?) -> Date? {
        for line in (dump ?? "").split(separator: "\n").reversed() {
            guard line.hasPrefix(secondsKey) else { continue }
            guard let seconds = UInt64(line.dropFirst(secondsKey.count)), seconds > 0 else { return nil }
            return Date(timeIntervalSince1970: TimeInterval(seconds))
        }
        return nil
    }
}
