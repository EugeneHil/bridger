import Foundation

/// Messages the host sends to the packet tunnel provider through
/// `NETunnelProviderSession.sendProviderMessage`. Replies carry status
/// only: configuration and key material never travel back to the host.
enum TunnelProviderMessage: UInt8 {
    /// Asks for the last peer handshake.
    case lastHandshake = 1

    /// The request bytes.
    var requestData: Data {
        Data([rawValue])
    }

    /// The request a provider received, or nil for an unknown one.
    init?(requestData: Data) {
        guard requestData.count == 1,
              let message = Self(rawValue: requestData[requestData.startIndex]) else { return nil }
        self = message
    }

    /// The reply to `lastHandshake`: eight bytes of seconds since 1970 in
    /// little-endian order, or empty when no handshake was recorded.
    static func handshakeReply(_ handshake: Date?) -> Data {
        guard let handshake, handshake.timeIntervalSince1970 >= 1 else { return Data() }
        let seconds = UInt64(handshake.timeIntervalSince1970)
        return Data((0 ..< 8).map { UInt8(truncatingIfNeeded: seconds >> (8 * UInt64($0))) })
    }

    /// The handshake a host read from a reply.
    static func handshake(fromReply reply: Data?) -> HandshakeInfo {
        guard let reply, reply.count == 8 else { return .none }
        let seconds = reply.reversed().reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        return seconds == 0 ? .none : .recorded(Date(timeIntervalSince1970: TimeInterval(seconds)))
    }
}
