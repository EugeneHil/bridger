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
    /// second engine or packet pump would corrupt the tunnel.
    func start(providerConfiguration: [String: Any]?, completionHandler: @escaping (Error?) -> Void) {
        guard engine == nil else {
            log(false, "Start ignored: the tunnel already runs")
            completionHandler(nil)
            return
        }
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

    /// Stops and retires the engine.
    func stop(completionHandler: @escaping () -> Void) {
        guard let engine else {
            completionHandler()
            return
        }
        self.engine = nil
        engine.stop { _ in
            completionHandler()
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
        self.engine = engine
        engine.start(tunnelConfiguration: configuration) { [weak self] adapterError in
            guard let self else { return }
            if adapterError != nil {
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
                self.engine = nil
                engine.stop { _ in
                    completionHandler(TunnelStartError.engineStartFailed)
                }
            }
        }
    }
}
