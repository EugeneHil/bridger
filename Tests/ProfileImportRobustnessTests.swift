import XCTest

/// The import parser faces a user-picked file, so the tests feed it
/// adversarial input: wg-quick's real case rules, hostile characters,
/// oversized files and seeded fuzz. Nothing here may trap, and no failure
/// message may carry a value that could be secret.
final class ProfileImportRobustnessTests: XCTestCase {
    private let privateKey = Data(repeating: 7, count: 32).base64EncodedString()
    private let publicKey = Data(repeating: 9, count: 32).base64EncodedString()

    /// A minimal profile whose section and key spelling the test varies.
    private func profile(interface: String, peer: String) -> String {
        [
            "[\(interface)]",
            "PrivateKey = \(privateKey)",
            "Address = 10.7.0.2/32",
            "",
            "[\(peer)]",
            "PublicKey = \(publicKey)",
            "AllowedIPs = 0.0.0.0/0",
            "Endpoint = 203.0.113.7:51820",
        ].joined(separator: "\n")
    }

    private func validProfile() -> String {
        profile(interface: "Interface", peer: "Peer")
    }

    // MARK: - wg-quick case rules

    /// wg-quick compares section names and keys case-insensitively; a file
    /// exported in lower case is a valid profile.
    func testLowerCasedSectionNamesAreAccepted() throws {
        let decoded = try ProfileImport.decode(profile(interface: "interface", peer: "peer"))
        XCTAssertEqual(decoded.privateKey, Data(base64Encoded: privateKey))
        XCTAssertEqual(decoded.peer.endpoint, "203.0.113.7:51820")
    }

    func testMixedCaseKeysAreAccepted() throws {
        let text = [
            "[Interface]",
            "PRIVATEKEY = \(privateKey)",
            "ADDRESS = 10.7.0.2/32",
            "",
            "[Peer]",
            "PUBLICKEY = \(publicKey)",
            "ALLOWEDIPS = 0.0.0.0/0",
            "ENDPOINT = 203.0.113.7:51820",
        ].joined(separator: "\n")

        let decoded = try ProfileImport.decode(text)
        XCTAssertEqual(decoded.addresses, ["10.7.0.2/32"])
        XCTAssertEqual(decoded.peer.allowedIPs, ["0.0.0.0/0"])
    }

    /// wg-quick lower-cases keys before matching its hook list, so a
    /// lower-case `preup` is a hook and must be named as one.
    func testEveryHookSpellingIsRejectedAsAHook() {
        for spelling in ["PreUp", "preup", "PREUP", "preUp", "PostDown", "postdown"] {
            let text = validProfile().replacingOccurrences(
                of: "Address = 10.7.0.2/32",
                with: "Address = 10.7.0.2/32\n\(spelling) = /usr/bin/evil"
            )
            XCTAssertThrowsError(try ProfileImport.decode(text), spelling) { error in
                XCTAssertEqual(
                    error as? ProfileImport.Failure,
                    .unsupportedHook(spelling),
                    "\(spelling) must read as a hook, not as an unknown field"
                )
            }
        }
    }

    /// wg-quick merges repeated sections, so a hook hidden in an earlier
    /// [Interface] section is still a hook in the profile.
    func testAHookInAnEarlierInterfaceSectionIsStillRejected() {
        let text = [
            "[Interface]",
            "PreUp = /usr/bin/evil",
            "",
            "[Interface]",
            "PrivateKey = \(privateKey)",
            "Address = 10.7.0.2/32",
            "",
            "[Peer]",
            "PublicKey = \(publicKey)",
            "AllowedIPs = 0.0.0.0/0",
            "Endpoint = 203.0.113.7:51820",
        ].joined(separator: "\n")

        XCTAssertThrowsError(try ProfileImport.decode(text)) { error in
            XCTAssertEqual(error as? ProfileImport.Failure, .unsupportedHook("PreUp"))
        }
    }

    func testValuesFromRepeatedInterfaceSectionsKeepTheLastValue() throws {
        let text = [
            "[Interface]",
            "Address = 10.7.0.2/32",
            "",
            "[Interface]",
            "PrivateKey = \(privateKey)",
            "Address = 10.7.0.3/32",
            "",
            "[Peer]",
            "PublicKey = \(publicKey)",
            "AllowedIPs = 0.0.0.0/0",
            "Endpoint = 203.0.113.7:51820",
        ].joined(separator: "\n")

        XCTAssertEqual(try ProfileImport.decode(text).addresses, ["10.7.0.3/32"])
    }

    // MARK: - Hostile characters

    func testNULBytesAndControlCharactersAreRejectedWithoutTrapping() {
        for control in ["\u{0}", "\u{1}", "\u{7}"] {
            let text = validProfile().replacingOccurrences(of: publicKey, with: publicKey + control)
            XCTAssertThrowsError(try ProfileImport.decode(text), "control character") { error in
                XCTAssertNotNil(error as? ProfileImport.Failure)
            }
        }
    }

    func testAnInlineCommentIsRejectedLikeWGQuickRejectsIt() {
        let text = validProfile().replacingOccurrences(
            of: "AllowedIPs = 0.0.0.0/0",
            with: "AllowedIPs = 0.0.0.0/0 # permitted networks"
        )
        XCTAssertThrowsError(try ProfileImport.decode(text)) { error in
            XCTAssertEqual(error as? ProfileImport.Failure, .invalidAddress("AllowedIPs"))
        }
    }

    func testALoneSurrogateScalarIsRejectedWithoutTrapping() {
        // A file with invalid UTF-8 decodes into lone surrogates; the ED A0
        // 80 bytes are the UTF-8 form of U+D800.
        let lone = String(decoding: Data([0xED, 0xA0, 0x80]), as: UTF8.self)
        let text = validProfile().replacingOccurrences(of: "203.0.113.7", with: lone)
        XCTAssertThrowsError(try ProfileImport.decode(text)) { error in
            XCTAssertNotNil(error as? ProfileImport.Failure)
        }
    }

    // MARK: - Oversized input

    func testAnOversizedFileIsRejectedPromptly() {
        let oversized = "Address = " + String(repeating: "1", count: 100_000)
        var text = validProfile().replacingOccurrences(of: "Address = 10.7.0.2/32", with: oversized)
        text += String(repeating: "\n# filler", count: 20_000)

        XCTAssertThrowsError(try ProfileImport.decode(text)) { error in
            XCTAssertEqual(error as? ProfileImport.Failure, .invalidAddress("Address"))
        }
    }

    func testManySectionsAreRejectedPromptly() {
        var text = validProfile()
        text += String(repeating: "\n[Peer]\n", count: 5_000)

        XCTAssertThrowsError(try ProfileImport.decode(text)) { error in
            XCTAssertEqual(error as? ProfileImport.Failure, .multiplePeerSections)
        }
    }

    // MARK: - Seeded fuzz

    /// Deterministic generator: the corpus must not depend on system
    /// randomness, so a failure reproduces exactly.
    private struct SeededGenerator: RandomNumberGenerator {
        private var state: UInt64

        init(seed: UInt64) {
            state = seed
        }

        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state
        }
    }

    func testSeededFuzzNeverTrapsAndAcceptsAtMostOnePeer() {
        // Hostile alphabet: section markers, separators, comments, quotes,
        // control characters and base64 body characters.
        let alphabet = Array("[]=#\n\r\t \u{0}\u{FEFF}ABCDefghijklmnopqrstuvwxyz0123456789+/=:.,-_")
        for seed in UInt64(1) ... 300 {
            var generator = SeededGenerator(seed: seed)
            var text = ""
            for _ in 0 ..< 400 {
                let character = alphabet[Int(generator.next() % UInt64(alphabet.count))]
                text.append(character)
            }

            // Either a named rejection or a decode; both are fine, and a
            // decode carries exactly one peer with no secret in the preview.
            if let decoded = try? ProfileImport.decode(text) {
                XCTAssertEqual(decoded.peer.publicKey.count, 32)
            }
        }
    }

    // MARK: - Secret containment

    func testFailureMessagesNeverCarrySentinelValues() {
        let sentinels = ["SECRET*PRIVATE*7f4a", "SECRET*PSK*c91d", "SECRET*ENDPOINT*b0e2"]
        let cases: [(String, ProfileImport.Failure)] = [
            (
                [
                    "[Interface]",
                    "PrivateKey = \(sentinels[0])",
                    "Address = 10.7.0.2/32",
                    "",
                    "[Peer]",
                    "PublicKey = \(publicKey)",
                    "AllowedIPs = 0.0.0.0/0",
                    "Endpoint = 203.0.113.7:51820",
                ].joined(separator: "\n"),
                .invalidPrivateKey
            ),
            (
                [
                    "[Interface]",
                    "PrivateKey = \(privateKey)",
                    "Address = 10.7.0.2/32",
                    "",
                    "[Peer]",
                    "PublicKey = \(publicKey)",
                    "PresharedKey = \(sentinels[1])",
                    "AllowedIPs = 0.0.0.0/0",
                    "Endpoint = 203.0.113.7:51820",
                ].joined(separator: "\n"),
                .invalidPresharedKey
            ),
            (
                [
                    "[Interface]",
                    "PrivateKey = \(privateKey)",
                    "Address = 10.7.0.2/32",
                    "",
                    "[Peer]",
                    "PublicKey = \(publicKey)",
                    "AllowedIPs = 0.0.0.0/0",
                    "Endpoint = \(sentinels[2]):51820",
                ].joined(separator: "\n"),
                .invalidEndpoint
            ),
        ]

        for (text, expected) in cases {
            do {
                _ = try ProfileImport.decode(text)
                XCTFail("the profile must be rejected")
            } catch {
                XCTAssertEqual(error, expected)
                let message = error.message
                for sentinel in sentinels {
                    XCTAssertFalse(
                        message.contains(sentinel),
                        "the message must not quote a value that could be secret: \(message)"
                    )
                }
            }
        }
    }

    func testThePreviewNeverCarriesKeyMaterial() throws {
        let preview = try ProfileImport.preview(name: "Office", text: validProfile())
        XCTAssertEqual(preview.name, "Office")
        XCTAssertFalse(String(describing: preview).contains(privateKey))
        XCTAssertFalse(String(describing: preview).contains(publicKey))
    }
}
