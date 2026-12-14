import Foundation
import Network
import WireGuardKit

/// Maps a stored profile onto the engine configuration. Import validated the
/// text with the same parser, so a failure here means the stored profile no
/// longer fits this build: the provider refuses to start instead of guessing.
enum EngineConfiguration {
    enum Failure: Error, Equatable {
        /// The field passed import validation but the engine rejects it.
        case unrepresentable(field: String)
    }

    static func make(name: String, text: String) throws -> TunnelConfiguration {
        let decoded = try ProfileImport.decode(text)

        var interface = try InterfaceConfiguration(
            privateKey: required(PrivateKey(rawValue: decoded.privateKey), "PrivateKey")
        )
        interface.addresses = try decoded.addresses.map { try required(IPAddressRange(from: $0), "Address") }
        interface.listenPort = decoded.listenPort
        interface.mtu = decoded.mtu
        interface.dns = try decoded.dnsServers.map { try required(DNSServer(from: $0), "DNS") }

        var peer = try PeerConfiguration(
            publicKey: required(PublicKey(rawValue: decoded.peer.publicKey), "PublicKey")
        )
        if let preshared = decoded.peer.presharedKey {
            peer.preSharedKey = try required(PreSharedKey(rawValue: preshared), "PresharedKey")
        }
        peer.allowedIPs = try decoded.peer.allowedIPs.map { try required(IPAddressRange(from: $0), "AllowedIPs") }
        peer.endpoint = try required(Endpoint(from: decoded.peer.endpoint), "Endpoint")
        peer.persistentKeepAlive = decoded.peer.persistentKeepalive

        return TunnelConfiguration(name: name, interface: interface, peers: [peer])
    }

    private static func required<T>(_ value: T?, _ field: String) throws -> T {
        guard let value else { throw Failure.unrepresentable(field: field) }
        return value
    }
}
