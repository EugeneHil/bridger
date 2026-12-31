import XCTest

final class TunnelProviderMessageTests: XCTestCase {
    // MARK: - Messages

    func testHandshakeRequestIsOneByteAndRoundTrips() {
        let request = TunnelProviderMessage.lastHandshake.requestData

        XCTAssertEqual(request, Data([1]))
        XCTAssertEqual(TunnelProviderMessage(requestData: request), .lastHandshake)
    }

    func testUnknownRequestsAreRejected() {
        XCTAssertNil(TunnelProviderMessage(requestData: Data([0])))
        XCTAssertNil(TunnelProviderMessage(requestData: Data()))
        XCTAssertNil(TunnelProviderMessage(requestData: Data([1, 1])))
    }

    func testHandshakeReplyCarriesOnlyTheTimestamp() {
        let recorded = Date(timeIntervalSince1970: 1_700_000_000)
        let reply = TunnelProviderMessage.handshakeReply(recorded)

        XCTAssertEqual(reply.count, 8, "the reply must not carry configuration")
        XCTAssertEqual(TunnelProviderMessage.handshake(fromReply: reply), .recorded(recorded))
    }

    func testNoHandshakeRepliesEmptyAndDecodesAsNone() {
        XCTAssertEqual(TunnelProviderMessage.handshakeReply(nil), Data())
        XCTAssertEqual(TunnelProviderMessage.handshake(fromReply: Data()), HandshakeInfo.none)
        XCTAssertEqual(TunnelProviderMessage.handshake(fromReply: nil), HandshakeInfo.none)
        XCTAssertEqual(TunnelProviderMessage.handshake(fromReply: Data([1, 2, 3])), HandshakeInfo.none)
    }

    // MARK: - Runtime dump

    func testLastHandshakeIsReadFromTheEngineRuntimeDump() {
        let dump = [
            "private_key=0000000000000000000000000000000000000000000000000000000000000000",
            "public_key=1111111111111111111111111111111111111111111111111111111111111111",
            "allowed_ip=0.0.0.0/0",
            "last_handshake_time_sec=1700000000",
            "last_handshake_time_nsec=500000000",
        ].joined(separator: "\n")

        XCTAssertEqual(RuntimeHandshake.lastHandshake(in: dump), Date(timeIntervalSince1970: 1_700_000_000))
    }

    func testNoRecordedHandshakeReadsAsAbsent() {
        XCTAssertNil(RuntimeHandshake.lastHandshake(in: "last_handshake_time_sec=0\n"))
        XCTAssertNil(RuntimeHandshake.lastHandshake(in: nil))
        XCTAssertNil(RuntimeHandshake.lastHandshake(in: "public_key=1111\n"))
        XCTAssertNil(RuntimeHandshake.lastHandshake(in: "last_handshake_time_sec=soon"))
    }
}
