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

    /// A start delivered while a stop is still completing must not build a
    /// second engine next to the stopping one; it waits for the stop to
    /// finish and runs then, exactly once.
    func testAStartDeliveredDuringAStopWaitsForTheStopToFinish() {
        let session = makeSession()
        start(session, configuration: savedConfiguration())
        engine.parkStops = true

        session.stop { [self] in completions.append(nil) }
        start(session, configuration: savedConfiguration())

        XCTAssertEqual(completions.count, 1, "the deferred start must not complete while the stop runs")
        XCTAssertEqual(makeEngineCalls, 1, "no second engine may build while the old one stops")
        XCTAssertEqual(engine.stopCalls, 1)

        engine.releaseParkedStops()

        XCTAssertEqual(
            completions.count,
            3,
            "the original start, the stop and the deferred start must each complete once"
        )
        XCTAssertNil(completions[1], "the stop must complete")
        XCTAssertNil(completions[2], "the deferred start must complete once")
        XCTAssertEqual(makeEngineCalls, 2, "the deferred start builds the engine after the stop finishes")
        XCTAssertEqual(engine.startCalls, 2)
        XCTAssertEqual(attachCalls, 2)
    }

    /// A deferred start carries its own validation: a configuration that
    /// cannot start fails with its own error once the stop has finished.
    func testADeferredStartThatCannotConfigureSurfacesItsOwnFailure() {
        let session = makeSession()
        start(session, configuration: savedConfiguration())
        engine.parkStops = true

        session.stop { [self] in completions.append(nil) }
        start(session, configuration: ["no-reference": Data([9])])

        engine.releaseParkedStops()

        XCTAssertEqual(completions.count, 3)
        XCTAssertNil(completions[0], "the original start must stay successful")
        XCTAssertNil(completions[1], "the stop must complete")
        XCTAssertEqual(completions[2] as? TunnelStartError, .needsProfileImport)
        XCTAssertEqual(makeEngineCalls, 1, "a refused start builds no engine")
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
    var parkStart = false
    private var parkedStart: ((WireGuardAdapterError?) -> Void)?
    var startCalls = 0
    var stopCalls = 0
    var dump: String?
    /// When set, stop completions park until `releaseParkedStops`, so a
    /// test can deliver a start while the stop is still running.
    var parkStops = false
    private var parkedStopCompletions: [(WireGuardAdapterError?) -> Void] = []

    func start(
        tunnelConfiguration _: TunnelConfiguration,
        completionHandler: @escaping (WireGuardAdapterError?) -> Void
    ) {
        startCalls += 1
        if parkStart {
            parkedStart = completionHandler
            return
        }
        completionHandler(startError)
    }

    func releaseParkedStart() {
        parkedStart?(startError)
        parkedStart = nil
    }

    func stop(completionHandler: @escaping (WireGuardAdapterError?) -> Void) {
        stopCalls += 1
        if parkStops {
            parkedStopCompletions.append(completionHandler)
            return
        }
        completionHandler(nil)
    }

    func releaseParkedStops() {
        let targets = parkedStopCompletions
        parkedStopCompletions = []
        for completion in targets {
            completion(nil)
        }
    }

    func getRuntimeConfiguration(completionHandler: @escaping (String?) -> Void) {
        completionHandler(dump)
    }
}

extension ProviderSessionTests {
    func testTwoStartsDuringStopBuildOnlyOneReplacementEngine() {
        let session = makeSession()
        start(session, configuration: savedConfiguration())
        engine.parkStops = true
        session.stop { }
        start(session, configuration: savedConfiguration())
        start(session, configuration: savedConfiguration())
        engine.releaseParkedStops()

        XCTAssertEqual(makeEngineCalls, 2)
        XCTAssertEqual(attachCalls, 2)
        XCTAssertEqual(completions.count, 3)
    }

    func testOldStartCompletionCannotAttachFlowAfterStop() {
        let session = makeSession()
        engine.parkStart = true
        start(session, configuration: savedConfiguration())
        session.stop { }
        engine.parkStart = false
        start(session, configuration: savedConfiguration())
        engine.releaseParkedStart()

        XCTAssertEqual(attachCalls, 1)
        XCTAssertEqual(completions.count, 2)
    }

    func testStartWaitsForFailedFlowToRetire() {
        let session = makeSession()
        engine.parkStops = true
        attachResult = false
        start(session, configuration: savedConfiguration())
        attachResult = true
        start(session, configuration: savedConfiguration())
        XCTAssertEqual(makeEngineCalls, 1)
        engine.releaseParkedStops()
        XCTAssertEqual(makeEngineCalls, 2)
        XCTAssertEqual(completions.count, 2)
    }
}
