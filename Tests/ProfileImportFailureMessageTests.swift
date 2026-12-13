import XCTest

final class ProfileImportFailureMessageTests: XCTestCase {
    private let privateKey = Data(repeating: 7, count: 32).base64EncodedString()

    private func failure(_ text: String) -> ProfileImport.Failure {
        do {
            _ = try ProfileImport.preview(name: nil, text: text)
        } catch {
            return error
        }
        XCTFail("the profile must be rejected")
        return .empty
    }

    func testEveryFailureSaysWhatToDoWithoutQuotingTheValue() {
        let peerKey = Data(repeating: 9, count: 32).base64EncodedString()
        let malformedKey = "not-base64!!"
        let validPeer = "[Peer]\nPublicKey = \(peerKey)\nAllowedIPs = 0.0.0.0/0"
        let cases: [(String, ProfileImport.Failure)] = [
            ("", .empty),
            ("[Peer]\n", .missingInterfaceSection),
            ("[Interface]\nPrivateKey = \(privateKey)\nAddress = 10.7.0.2/32", .missingPeerSection),
            ("[Interface]\nPrivateKey = \(privateKey)\n[Peer]\n[Peer]\n", .multiplePeerSections),
            ("[Interface]\nPostUp = echo SECRET-SCRIPT-VALUE\n\(validPeer)", .unsupportedHook("PostUp")),
            ("[Interface]\nTable = off\n\(validPeer)", .unsupportedField("Table")),
            ("[Interface]\n\(validPeer)", .missingField("PrivateKey")),
            ("[Interface]\nPrivateKey = \(malformedKey)\n\(validPeer)", .invalidPrivateKey),
        ]

        for (text, expected) in cases {
            let message = failure(text).message
            XCTAssertEqual(failure(text), expected, text)
            XCTAssertFalse(message.isEmpty, text)
            XCTAssertFalse(message.contains("SECRET-SCRIPT-VALUE"), "a message must not quote the value")
        }
        let rejectedKey = failure("[Interface]\nPrivateKey = \(malformedKey)\n\(validPeer)").message
        XCTAssertFalse(rejectedKey.contains(malformedKey), "a message must not quote the value")
    }

    func testTheSingleServerLimitIsExplainedAndTheHookNamed() {
        let hook = ProfileImport.Failure.unsupportedHook("PostUp").message
        let peers = ProfileImport.Failure.multiplePeerSections.message

        XCTAssertEqual(hook, "Scripts are not supported. Remove PostUp from the file.")
        XCTAssertTrue(peers.contains("single [Peer] section"), "\(peers) must explain the single-server limit")
    }

    func testMalformedValuesNameTheFieldNeverTheValue() {
        let expected: [ProfileImport.Failure: String] = [
            .invalidPrivateKey: "The private key is not valid. Export the profile again.",
            .invalidPresharedKey: "The preshared key is not valid. Export the profile again.",
            .invalidPublicKey: "The peer public key is not valid. Export the profile again.",
            .invalidAddress("Address"): "Address is not a valid address or range.",
            .invalidAddress("AllowedIPs"): "AllowedIPs is not a valid address or range.",
            .invalidDNS: "DNS is not a valid server address.",
            .invalidEndpoint: "Endpoint is not a valid host and port.",
            .invalidListenPort: "ListenPort is not a valid port.",
            .invalidMTU: "MTU is not a valid number.",
            .invalidKeepalive: "PersistentKeepalive is not a valid number.",
        ]

        for (failure, message) in expected {
            XCTAssertEqual(failure.message, message)
        }
        XCTAssertEqual(expected.count, 10)
    }
}
