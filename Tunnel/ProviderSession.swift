import Foundation
import WireGuardKit

/// Start failures the host can surface without leaking configuration details.
enum TunnelStartError: Error, Equatable {
    case needsProfileImport
    case brokenProfileReference
    case engineStartFailed
}

/// The decisions behind the packet tunnel provider, injectable so they run
/// in unit tests: the secret resolver reads the Keychain reference, the
/// engine factory builds the WireGuard engine, and the closures attach the
/// packet flow and log. The system serializes the provider's callbacks, so
/// the session needs no locking of its own.
final class ProviderSession: @unchecked Sendable {
    private let tunnelName: String
    private let secretResolver: (Data) -> Data?
    private let makeEngine: () -> (any TunnelEngine)?
    private let attachFlow: () -> Bool
    private let log: (_ isError: Bool, _ message: String) -> Void

    private var engine: (any TunnelEngine)?
    private var engineID: UUID?
    /// True from a stop until its engine reports completion; a start inside
    /// this window must wait instead of building a second engine.
    private var isStopping = false
    /// Starts delivered while a stop is still completing, in delivery
    /// order. They run once the stop finishes.
    private var deferredStarts: [(configuration: [String: Any]?, completionHandler: (Error?) -> Void)] = []

    init(
        tunnelName: String,
        secretResolver: @escaping (Data) -> Data?,
        makeEngine: @escaping () -> (any TunnelEngine)?,
        attachFlow: @escaping () -> Bool,
        log: @escaping (_ isError: Bool, _ message: String) -> Void
    ) {
        self.tunnelName = tunnelName
        self.secretResolver = secretResolver
        self.makeEngine = makeEngine
        self.attachFlow = attachFlow
        self.log = log
    }

    /// Resolves the saved reference through the bootstrap contract and
    /// starts the engine, refusing precisely when the profile is missing,
    /// broken or cannot configure. A start delivered while the tunnel
    /// already runs answers success without building a second engine: a
    /// second engine or packet pump would corrupt the tunnel. A start
    /// delivered while a stop is still completing waits for that stop and
    /// runs afterwards, so the two never race.
    func start(providerConfiguration: [String: Any]?, completionHandler: @escaping (Error?) -> Void) {
        guard engine == nil else {
            log(false, "Start ignored: the tunnel already runs")
            completionHandler(nil)
            return
        }
        if isStopping {
            log(false, "Start deferred: the previous engine is still stopping")
            deferredStarts.append((providerConfiguration, completionHandler))
            return
        }
        startNow(providerConfiguration: providerConfiguration, completionHandler: completionHandler)
    }

    /// The start path once no stop is in flight.
    private func startNow(providerConfiguration: [String: Any]?, completionHandler: @escaping (Error?) -> Void) {
        let reference = TunnelBootstrap.profileReference(inProviderConfiguration: providerConfiguration)
        let secret = reference.flatMap(secretResolver)
        switch TunnelBootstrap.startDecision(providerConfiguration: providerConfiguration, storedSecret: secret) {
        case .needsProfileImport:
            log(false, "Start refused: no profile has been imported")
            completionHandler(TunnelStartError.needsProfileImport)
        case .brokenProfileReference:
            log(true, "Start refused: the saved profile reference does not resolve")
            completionHandler(TunnelStartError.brokenProfileReference)
        case .readyToConnect:
            startEngine(with: secret, completionHandler: completionHandler)
        }
    }

    /// Stops and retires the engine, then runs any starts that arrived
    /// while the stop was completing, in their delivery order.
    func stop(completionHandler: @escaping () -> Void) {
        guard let engine else {
            completionHandler()
            return
        }
        retire(engine, completionHandler: completionHandler)
    }

    private func retire(_ engine: any TunnelEngine, completionHandler: @escaping () -> Void) {
        isStopping = true
        engineID = nil
        self.engine = nil
        engine.stop { [weak self] _ in
            guard let self else {
                completionHandler()
                return
            }
            isStopping = false
            completionHandler()
            let deferred = deferredStarts
            deferredStarts = []
            for start in deferred {
                self.start(providerConfiguration: start.configuration, completionHandler: start.completionHandler)
            }
        }
    }

    /// Answers status requests only. The engine's runtime dump carries key
    /// material, so it is parsed here and only the timestamp is answered.
    func handle(message: Data, completionHandler: @escaping (Data?) -> Void) {
        guard TunnelProviderMessage(requestData: message) == .lastHandshake, let engine else {
            completionHandler(TunnelProviderMessage.handshakeReply(nil))
            return
        }
        engine.getRuntimeConfiguration { dump in
            completionHandler(TunnelProviderMessage.handshakeReply(RuntimeHandshake.lastHandshake(in: dump)))
        }
    }

    private func startEngine(with secret: Data?, completionHandler: @escaping (Error?) -> Void) {
        guard let text = secret.flatMap({ String(data: $0, encoding: .utf8) }),
              let configuration = try? EngineConfiguration.make(name: tunnelName, text: text)
        else {
            log(true, "Start refused: the saved profile cannot configure the engine")
            completionHandler(TunnelStartError.brokenProfileReference)
            return
        }
        guard let engine = makeEngine() else {
            completionHandler(TunnelStartError.engineStartFailed)
            return
        }
        let id = UUID()
        engineID = id
        self.engine = engine
        engine.start(tunnelConfiguration: configuration) { [weak self] adapterError in
            guard let self, engineID == id else {
                completionHandler(TunnelStartError.engineStartFailed)
                return
            }
            if adapterError != nil {
                engineID = nil
                // The adapter has already logged the underlying reason
                // privately through its own handler.
                log(true, "Starting the engine failed")
                self.engine = nil
                completionHandler(TunnelStartError.engineStartFailed)
                return
            }
            if attachFlow() {
                completionHandler(nil)
            } else {
                // Without the packet flow the engine is useless: retire it
                // before reporting the failure.
                log(true, "Start refused: the tunnel socket was not found")
                retire(engine) {
                    completionHandler(TunnelStartError.engineStartFailed)
                }
            }
        }
    }
}
