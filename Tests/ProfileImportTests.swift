import XCTest

final class ProfileImportTests: XCTestCase {
    private let key = Data(repeating: 7, count: 32).base64EncodedString()
    private let otherKey = Data(repeating: 9, count: 32).base64EncodedString()

    private func interfaceLines(_ overrides: [String: String] = [:]) -> String {
        var lines = [
            "[Interface]",
            "PrivateKey = \(key)",
            "Address = 10.7.0.2/32",
        ]
        for (field, value) in overrides.sorted(by: { $0.key < $1.key }) {
            lines.append("\(field) = \(value)")
        }
        return lines.joined(separator: "\n")
    }

    private func peerLines(endpoint: String = "203.0.113.7:51820", overrides: [String: String] = [:]) -> String {
        var lines = [
            "[Peer]",
            "PublicKey = \(otherKey)",
            "AllowedIPs = 0.0.0.0/0, ::/0",
            "Endpoint = \(endpoint)",
        ]
        for (field, value) in overrides.sorted(by: { $0.key < $1.key }) {
            lines.append("\(field) = \(value)")
        }
        return lines.joined(separator: "\n")
    }

    private func preview(_ text: String, name: String? = "Office") throws -> ProfileImport.Preview {
        try ProfileImport.preview(name: name, text: text)
    }

    /// Returns the parser failure for a profile assembled from interface and
    /// peer lines, failing the test when parsing unexpectedly succeeds.
    private func rejection(_ interface: String, _ peer: String) -> ProfileImport.Failure {
        let text = [interface, peer].joined(separator: "\n\n")
        do {
            _ = try preview(text)
        } catch let failure as ProfileImport.Failure {
            return failure
        } catch {
            XCTFail("unexpected error \(error)")
        }
        return .empty
    }

    func testBracketsRequireAnIPv6Literal() {
        for endpoint in ["[example.org]:51820", "[192.0.2.1]:51820"] {
            XCTAssertEqual(rejection(interfaceLines(), peerLines(endpoint: endpoint)), .invalidEndpoint)
        }
    }

    func testValidMinimalProfileShowsRoutesWithoutDNS() throws {
        let text = [interfaceLines(), peerLines()].joined(separator: "\n\n")

        let result = try preview(text)

        XCTAssertEqual(result.name, "Office")
        XCTAssertEqual(result.addresses, ["10.7.0.2/32"])
        XCTAssertTrue(result.dnsServers.isEmpty, "absent DNS must read as unspecified")
        XCTAssertEqual(result.peer.endpoint, "203.0.113.7:51820")
        XCTAssertEqual(result.peer.allowedIPs, ["0.0.0.0/0", "::/0"])
        XCTAssertNil(result.peer.persistentKeepalive)
    }

    func testValidIPv6ProfileWithDNSServersAndKeepalive() throws {
        let text = [
            interfaceLines([
                "Address": "10.7.0.2/32, fd86:ea04:1115::2/128",
                "DNS": "203.0.113.53, 2001:db8::53",
                "MTU": "1420",
            ]),
            peerLines(overrides: ["PersistentKeepalive": "25"]),
        ].joined(separator: "\n\n")

        let result = try preview(text)

        XCTAssertEqual(result.addresses, ["10.7.0.2/32", "fd86:ea04:1115::2/128"])
        XCTAssertEqual(result.dnsServers, ["203.0.113.53", "2001:db8::53"])
        XCTAssertEqual(result.mtu, 1420)
        XCTAssertEqual(result.peer.persistentKeepalive, 25)
    }

    func testCommentsAndBlankLinesAreIgnored() throws {
        let text = [
            "# a comment line",
            "",
            interfaceLines(),
            "",
            "   ",
            peerLines(),
        ].joined(separator: "\n")

        let result = try preview(text)

        XCTAssertEqual(result.peer.endpoint, "203.0.113.7:51820")
    }

    func testEmptyProfileIsRejected() {
        XCTAssertThrowsError(try preview("")) { error in
            XCTAssertEqual(error as? ProfileImport.Failure, .empty)
        }
    }

    func testMissingSectionsAreRejected() {
        XCTAssertThrowsError(try preview(peerLines())) { error in
            XCTAssertEqual(error as? ProfileImport.Failure, .missingInterfaceSection)
        }
        XCTAssertThrowsError(try preview(interfaceLines())) { error in
            XCTAssertEqual(error as? ProfileImport.Failure, .missingPeerSection)
        }
    }

    func testAdditionalPeerSectionIsRejectedWithTheSingleServerExplanation() {
        let text = [interfaceLines(), peerLines(), peerLines(endpoint: "203.0.113.8:51820")].joined(separator: "\n\n")

        XCTAssertThrowsError(try preview(text)) { error in
            XCTAssertEqual(error as? ProfileImport.Failure, .multiplePeerSections)
        }
    }

    func testExecutableHooksAreRejected() {
        for hook in ["PreUp", "PostUp", "PreDown", "PostDown"] {
            let failure = rejection(interfaceLines([hook: "echo touched"]), peerLines())
            XCTAssertEqual(failure, .unsupportedHook(hook), hook)
        }
    }

    func testSaveConfigAndUnknownFieldsAreRejected() {
        XCTAssertEqual(rejection(interfaceLines(["SaveConfig": "true"]), peerLines()), .unsupportedField("SaveConfig"))
        XCTAssertEqual(rejection(interfaceLines(["Table": "off"]), peerLines()), .unsupportedField("Table"))
        XCTAssertEqual(rejection(interfaceLines(["FwMark": "0x1234"]), peerLines()), .unsupportedField("FwMark"))
        let unknown = rejection(interfaceLines(["SomethingElse": "1"]), peerLines())
        XCTAssertEqual(unknown, .unsupportedField("SomethingElse"))
    }

    func testMissingRequiredFieldsAreRejected() {
        XCTAssertEqual(rejection(interfaceLines(["PrivateKey": ""]), peerLines()), .missingField("PrivateKey"))
        XCTAssertEqual(rejection(interfaceLines(["Address": ""]), peerLines()), .missingField("Address"))
        let peerWithoutEndpoint = peerLines(overrides: ["Endpoint": ""])
        XCTAssertEqual(rejection(interfaceLines(), peerWithoutEndpoint), .missingField("Endpoint"))
        let peerWithoutRoutes = peerLines(overrides: ["AllowedIPs": ""])
        XCTAssertEqual(rejection(interfaceLines(), peerWithoutRoutes), .missingField("AllowedIPs"))
    }

    func testMalformedKeysAreRejectedWithoutQuotingThem() {
        let short = Data(repeating: 1, count: 16).base64EncodedString()
        XCTAssertEqual(rejection(interfaceLines(["PrivateKey": "not-base64!!"]), peerLines()), .invalidPrivateKey)
        XCTAssertEqual(rejection(interfaceLines(["PrivateKey": short]), peerLines()), .invalidPrivateKey)
    }

    func testMalformedPresharedKeyInThePeerSectionIsRejected() {
        let peer = peerLines(overrides: ["PresharedKey": "not-base64!!"])

        XCTAssertEqual(rejection(interfaceLines(), peer), .invalidPresharedKey)
    }

    func testMalformedPeerKeyEndpointAndRoutesAreRejected() {
        let short = Data(repeating: 1, count: 16).base64EncodedString()
        XCTAssertEqual(rejection(interfaceLines(), peerLines(overrides: ["PublicKey": short])), .invalidPublicKey)
        XCTAssertEqual(rejection(interfaceLines(), peerLines(endpoint: "203.0.113.7")), .invalidEndpoint)
        XCTAssertEqual(rejection(interfaceLines(), peerLines(endpoint: ":51820")), .invalidEndpoint)
        XCTAssertEqual(rejection(interfaceLines(), peerLines(overrides: ["AllowedIPs": "not-an-ip"])),
                       .invalidAddress("AllowedIPs"))
        XCTAssertEqual(rejection(interfaceLines(), peerLines(overrides: ["PersistentKeepalive": "loud"])),
                       .invalidKeepalive)
    }

    func testInterfaceLevelMalformedValuesAreRejected() {
        XCTAssertEqual(rejection(interfaceLines(["Address": "not-an-ip"]), peerLines()), .invalidAddress("Address"))
        XCTAssertEqual(rejection(interfaceLines(["DNS": "203.0.113.53, broken"]), peerLines()), .invalidDNS)
        XCTAssertEqual(rejection(interfaceLines(["ListenPort": "none"]), peerLines()), .invalidListenPort)
        XCTAssertEqual(rejection(interfaceLines(["MTU": "auto"]), peerLines()), .invalidMTU)
    }

    func testRepeatedKeyKeepsTheLastValue() throws {
        let text = [
            interfaceLines(),
            peerLines(overrides: ["PersistentKeepalive": "10"]),
            "PersistentKeepalive = 25",
        ].joined(separator: "\n")

        let result = try preview(text)

        XCTAssertEqual(result.peer.persistentKeepalive, 25)
    }

    // MARK: - File quirks

    func testCRLFLineEndingsAreAccepted() throws {
        let text = [interfaceLines(), peerLines()].joined(separator: "\n\n").replacingOccurrences(
            of: "\n",
            with: "\r\n"
        )

        XCTAssertEqual(try preview(text), try preview(text.replacingOccurrences(of: "\r\n", with: "\n")))
    }

    func testAByteOrderMarkBeforeTheFirstSectionIsIgnored() throws {
        let text = "\u{FEFF}" + [interfaceLines(), peerLines()].joined(separator: "\n\n")

        XCTAssertEqual(try preview(text).addresses, ["10.7.0.2/32"])
    }

    // MARK: - Engine decoding

    func testDecodeCarriesTheKeyMaterialTheEngineNeeds() throws {
        let decoded = try ProfileImport.decode([
            interfaceLines(["DNS": "203.0.113.53", "MTU": "1420", "ListenPort": "51821"]),
            peerLines(endpoint: "[2001:db8::1]:51820", overrides: ["PresharedKey": key, "PersistentKeepalive": "25"]),
        ].joined(separator: "\n\n"))

        XCTAssertEqual(decoded.privateKey, Data(repeating: 7, count: 32))
        XCTAssertEqual(decoded.addresses, ["10.7.0.2/32"])
        XCTAssertEqual(decoded.dnsServers, ["203.0.113.53"])
        XCTAssertEqual(decoded.mtu, 1420)
        XCTAssertEqual(decoded.listenPort, 51821)
        XCTAssertEqual(decoded.peer.publicKey, Data(repeating: 9, count: 32))
        XCTAssertEqual(decoded.peer.presharedKey, Data(repeating: 7, count: 32))
        XCTAssertEqual(decoded.peer.endpoint, "[2001:db8::1]:51820")
        XCTAssertEqual(decoded.peer.allowedIPs, ["0.0.0.0/0", "::/0"])
        XCTAssertEqual(decoded.peer.persistentKeepalive, 25)
    }

    func testDecodeOmitsAnAbsentPresharedKey() throws {
        let decoded = try ProfileImport.decode([interfaceLines(), peerLines()].joined(separator: "\n\n"))

        XCTAssertNil(decoded.peer.presharedKey)
    }

    func testDecodeRejectsWhatThePreviewRejects() {
        let text = [interfaceLines(), peerLines(), peerLines()].joined(separator: "\n")

        XCTAssertThrowsError(try ProfileImport.decode(text)) { error in
            XCTAssertEqual(error as? ProfileImport.Failure, .multiplePeerSections)
        }
    }

    func testPreviewShowsTheDecodedProfileWithoutCarryingKeys() throws {
        let text = [interfaceLines(["DNS": "203.0.113.53"]), peerLines()].joined(separator: "\n\n")

        let result = try preview(text)
        let decoded = try ProfileImport.decode(text)

        XCTAssertEqual(result.addresses, decoded.addresses)
        XCTAssertEqual(result.dnsServers, decoded.dnsServers)
        XCTAssertEqual(result.peer.allowedIPs, decoded.peer.allowedIPs)
        XCTAssertEqual(result.peer.endpoint, decoded.peer.endpoint)
    }
}
