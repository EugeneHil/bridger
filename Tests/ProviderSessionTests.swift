@testable import WireGuardKit
import XCTest

final class ProviderSessionTests: XCTestCase {
    private let reference = Data("stored-reference".utf8)
    private let profileText = [
        "[Interface]",
        "PrivateKey = \(Data(repeating: 7, count: 32).base64EncodedString())",
        "Address = 10.7.0.2/32",
        "",
        "[Peer]",
        "PublicKey = \(Data(repeating: 9, count: 32).base64EncodedString())",
        "AllowedIPs = 0.0.0.0/0",
        "Endpoint = 203.0.113.7:51820",
    ].joined(separator: "\n")

    private var engine: StubEngine!
    private var attachCalls = 0
    private var attachResult = true
    private var logs: [(isError: Bool, message: String)] = []
    private var completions: [Error?] = []
    private var makeEngineCalls = 0

    override func setUp() {
        super.setUp()
        engine = StubEngine()
        attachCalls = 0
        attachResult = true
        logs = []
        completions = []
        makeEngineCalls = 0
    }

    /// A session around the stub engine; the resolver defaults to handing
    /// back the synthetic profile for any reference.
    private func makeSession(resolver: ((Data) -> Data?)? = nil) -> ProviderSession {
        ProviderSession(
            tunnelName: "Bridger",
            secretResolver: resolver ?? { [reference, profileText] given in
                given == reference ? Data(profileText.utf8) : nil
            },
            makeEngine: { [engine] in
                self.makeEngineCalls += 1
                return engine
            },
            attachFlow: { [self] in
                attachCalls += 1
                return attachResult
            },
            log: { [self] isError, message in
                logs.append((isError, message))
            }
        )
    }

    /// Fails unless exactly one completion arrived carrying `expected`.
    private func assertSingleCompletion(
        _ expected: TunnelStartError?,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(completions.count, 1, file: file, line: line)
        let actual = completions.first.flatMap(\.self) as? TunnelStartError
        XCTAssertEqual(actual, expected, file: file, line: line)
    }

    private func start(_ session: ProviderSession, configuration: [String: Any]?) {
        session.start(providerConfiguration: configuration) { [self] error in
            completions.append(error)
        }
    }

    private func savedConfiguration() -> [String: Any] {
        [TunnelBootstrap.profileReferenceKey: reference]
    }

    // MARK: - Refusals

    func testStartWithoutAProfileIsRefusedPrecisely() {
        start(makeSession(), configuration: nil)

        assertSingleCompletion(.needsProfileImport)
        XCTAssertEqual(makeEngineCalls, 0, "nothing may be started without a profile")
    }

    func testAnUnresolvableReferenceIsRefusedPrecisely() {
        start(makeSession(resolver: { _ in nil }), configuration: savedConfiguration())

        assertSingleCompletion(.brokenProfileReference)
        XCTAssertEqual(makeEngineCalls, 0)
    }

    func testTextThatCannotConfigureIsRefusedPrecisely() {
        let session = makeSession(resolver: { [reference] given in
            given == reference ? Data("not a profile".utf8) : nil
        })
        start(session, configuration: savedConfiguration())

        assertSingleCompletion(.brokenProfileReference)
        XCTAssertEqual(makeEngineCalls, 0)
    }

    // MARK: - Starting

    func testAnEngineStartFailureIsSurfaced() {
        engine.startError = .invalidState
        start(makeSession(), configuration: savedConfiguration())

        assertSingleCompletion(.engineStartFailed)
        XCTAssertEqual(engine.startCalls, 1)
    }

    func testAStartedTunnelAttachesTheFlowAndCompletesOnceWithNoError() {
        start(makeSession(), configuration: savedConfiguration())

        XCTAssertEqual(completions.count, 1)
        XCTAssertNil(completions.first ?? TunnelStartError.engineStartFailed)
        XCTAssertEqual(attachCalls, 1)
        XCTAssertEqual(engine.startCalls, 1)
    }

    func testALostPacketFlowRetiresTheEngine() {
        attachResult = false
        start(makeSession(), configuration: savedConfiguration())

        assertSingleCompletion(.engineStartFailed)
        XCTAssertEqual(engine.stopCalls, 1, "an engine without a packet flow is useless and must be retired")
        XCTAssertTrue(logs.contains { $0.isError })
    }

    // MARK: - Stopping

    func testStoppingWithoutAnEngineCompletesImmediately() {
        makeSession().stop { [self] in
            completions.append(nil)
        }

        XCTAssertEqual(completions.count, 1)
        XCTAssertEqual(engine.startCalls, 0)
        XCTAssertEqual(engine.stopCalls, 0)
    }

    func testStoppingWithAnEngineRetiresIt() {
        let session = makeSession()
        start(session, configuration: savedConfiguration())

        session.stop { [self] in
            completions.append(nil)
        }

        XCTAssertEqual(completions.count, 2)
        XCTAssertEqual(engine.stopCalls, 1)
    }

    /// A second start delivery while the tunnel already runs must not build
    /// a second engine or attach a second packet pump; the session answers
    /// success because the tunnel is up.
    func testASecondStartWhileRunningDoesNotBuildAnotherEngine() {
        let session = makeSession()
        start(session, configuration: savedConfiguration())
        start(session, configuration: savedConfiguration())

        XCTAssertEqual(completions.count, 2)
        XCTAssertNil(completions.last ?? TunnelStartError.engineStartFailed as Error?)
        XCTAssertEqual(makeEngineCalls, 1, "the running engine must not be replaced")
        XCTAssertEqual(attachCalls, 1, "a second packet pump would duplicate every packet")
        XCTAssertEqual(engine.startCalls, 1)
    }

    // MARK: - Handshake replies

    func testTheHandshakeReplyParsesTheEngineDump() {
        let session = makeSession()
        start(session, configuration: savedConfiguration())
        engine.dump = [
            "private_key=7707070707070707070707070707070707070707070707070707070707070707",
            "last_handshake_time_sec=1700000000",
        ].joined(separator: "\n")

        var reply: Data?
        session.handle(message: TunnelProviderMessage.lastHandshake.requestData) { reply = $0 }

        XCTAssertEqual(reply, TunnelProviderMessage.handshakeReply(Date(timeIntervalSince1970: 1_700_000_000)))
    }

    func testWithoutAnEngineOrWithAnUnknownMessageTheReplyIsEmpty() {
        let session = makeSession()

        var noEngineReply: Data?
        session.handle(message: TunnelProviderMessage.lastHandshake.requestData) { noEngineReply = $0 }
        var unknownReply: Data?
        session.handle(message: Data([9])) { unknownReply = $0 }

        XCTAssertEqual(noEngineReply, Data())
        XCTAssertEqual(unknownReply, Data())
    }
}

/// A scripted engine: the test sets the outcome, the session drives it.
private final class StubEngine: TunnelEngine {
    var startError: WireGuardAdapterError?
    var startCalls = 0
    var stopCalls = 0
    var dump: String?

    func start(
        tunnelConfiguration _: TunnelConfiguration,
        completionHandler: @escaping (WireGuardAdapterError?) -> Void
    ) {
        startCalls += 1
        completionHandler(startError)
    }

    func stop(completionHandler: @escaping (WireGuardAdapterError?) -> Void) {
        stopCalls += 1
        completionHandler(nil)
    }

    func getRuntimeConfiguration(completionHandler: @escaping (String?) -> Void) {
        completionHandler(dump)
    }
}
