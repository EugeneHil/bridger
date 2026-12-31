import Network
@testable import WireGuardKit
import XCTest

final class EngineConfigurationTests: XCTestCase {
    private let privateKey = Data(repeating: 7, count: 32).base64EncodedString()
    private let peerKey = Data(repeating: 9, count: 32).base64EncodedString()

    private func profileText(presharedKey: Bool = false, endpoint: String = "vpn.example.net:51820") -> String {
        [
            "[Interface]",
            "PrivateKey = \(privateKey)",
            "Address = 10.7.0.2, fd00::2/128",
            "DNS = 203.0.113.53, 2001:db8::53",
            "MTU = 1420",
            "ListenPort = 51821",
            "",
            "[Peer]",
            "PublicKey = \(peerKey)",
            presharedKey ? "PresharedKey = \(privateKey)" : nil,
            "AllowedIPs = 10.7.0.0/24, fd00::/16",
            "Endpoint = \(endpoint)",
            "PersistentKeepalive = 25",
        ].compactMap(\.self).joined(separator: "\n")
    }

    func testMapsEveryImportedFieldOntoTheEngineConfiguration() throws {
        let configuration = try EngineConfiguration.make(name: "Office", text: profileText(presharedKey: true))

        XCTAssertEqual(configuration.name, "Office")
        XCTAssertEqual(configuration.interface.privateKey.rawValue, Data(repeating: 7, count: 32))
        XCTAssertEqual(configuration.interface.addresses.map(\.stringRepresentation), ["10.7.0.2/32", "fd00::2/128"])
        XCTAssertEqual(configuration.interface.dns.map(\.stringRepresentation), ["203.0.113.53", "2001:db8::53"])
        XCTAssertEqual(configuration.interface.mtu, 1420)
        XCTAssertEqual(configuration.interface.listenPort, 51821)

        XCTAssertEqual(configuration.peers.count, 1)
        let peer = try XCTUnwrap(configuration.peers.first)
        XCTAssertEqual(peer.publicKey.rawValue, Data(repeating: 9, count: 32))
        XCTAssertEqual(peer.preSharedKey?.rawValue, Data(repeating: 7, count: 32))
        XCTAssertEqual(peer.allowedIPs.map(\.stringRepresentation), ["10.7.0.0/24", "fd00::/16"])
        XCTAssertEqual(peer.endpoint?.stringRepresentation, "vpn.example.net:51820")
        XCTAssertEqual(peer.persistentKeepAlive, 25)
    }

    func testMapsAnIPv6LiteralEndpointAndLeavesAnAbsentPresharedKeyEmpty() throws {
        let text = profileText(endpoint: "[2001:db8::1]:51820")
        let configuration = try EngineConfiguration.make(name: "Office", text: text)

        let peer = try XCTUnwrap(configuration.peers.first)
        XCTAssertEqual(peer.endpoint?.stringRepresentation, "[2001:db8::1]:51820")
        XCTAssertNil(peer.preSharedKey)
    }

    func testRejectsAProfileImportWouldReject() {
        XCTAssertThrowsError(try EngineConfiguration.make(name: "Office", text: "[Interface]\n")) { error in
            XCTAssertEqual(error as? ProfileImport.Failure, .missingPeerSection)
        }
    }
}
