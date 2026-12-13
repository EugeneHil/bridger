import NetworkExtension
import os
import WireGuardKit

/// Runs the WireGuard engine for the system. The saved Keychain reference
/// resolves through the shared bootstrap contract, and a profile that does
/// not resolve or configure fails the start with a precise reason instead
/// of raising a half-configured interface.
final class PacketTunnelProvider: NEPacketTunnelProvider {
    private static let log = Logger(subsystem: "com.eugenehil.bridger", category: "tunnel")
    private static let tunnelName = "Bridger"

    /// Resolves a saved reference to the stored WireGuard configuration.
    var secretResolver: (Data) -> Data? = { reference in
        PacketTunnelProvider.defaultSecretStore.syncSecret(for: reference)
    }

    /// The device-only store under the access group shared with the host.
    private static let defaultSecretStore = KeychainSecretStore(
        client: SecurityKeychainClient(),
        accessGroup: KeychainSecretStore.sharedAccessGroup(
            applicationIdentifierPrefix: Bundle.main.object(forInfoDictionaryKey: "AppIdentifierPrefix") as? String
        )
    )

    private var engine: WireGuardAdapter?
    private var pump: PacketPump?

    override func startTunnel(options: [String: NSObject]?, completionHandler: @escaping (Error?) -> Void) {
        let activationAttemptId = options?["activationAttemptId"] as? String
        let source = activationAttemptId == nil ? "OS directly" : "app"
        Self.log.info("Starting tunnel from \(source, privacy: .public)")

        let configuration = (protocolConfiguration as? NETunnelProviderProtocol)?.providerConfiguration
        let secret = TunnelBootstrap.profileReference(inProviderConfiguration: configuration).flatMap(secretResolver)
        switch TunnelBootstrap.startDecision(providerConfiguration: configuration, storedSecret: secret) {
        case .needsProfileImport:
            Self.log.info("Start refused: no profile has been imported")
            completionHandler(TunnelStartError.needsProfileImport)
        case .brokenProfileReference:
            Self.log.error("Start refused: the saved profile reference does not resolve")
            completionHandler(TunnelStartError.brokenProfileReference)
        case .readyToConnect:
            startEngine(with: secret, completionHandler: completionHandler)
        }
    }

    override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        Self.log.info("Stopped with system reason \(reason.rawValue)")
        pump = nil
        guard let engine else {
            completionHandler()
            return
        }
        self.engine = nil
        engine.stop { _ in
            completionHandler()
        }
        #if os(macOS)
            // Upstream WireGuard exits here as well: macOS keeps a stopped
            // extension process resident, and a resident one blocks the next
            // activation.
            exit(0)
        #endif
    }

    /// The host asks for status only. The engine's runtime dump carries key
    /// material, so it is parsed here and only the timestamp is answered.
    override func handleAppMessage(_ messageData: Data, completionHandler: ((Data?) -> Void)?) {
        guard let completionHandler else { return }
        guard TunnelProviderMessage(requestData: messageData) == .lastHandshake, let engine else {
            completionHandler(TunnelProviderMessage.handshakeReply(nil))
            return
        }
        engine.getRuntimeConfiguration { dump in
            completionHandler(TunnelProviderMessage.handshakeReply(RuntimeHandshake.lastHandshake(in: dump)))
        }
    }

    private func startEngine(with secret: Data?, completionHandler: @escaping (Error?) -> Void) {
        guard let text = secret.flatMap({ String(data: $0, encoding: .utf8) }),
              let configuration = try? EngineConfiguration.make(name: Self.tunnelName, text: text)
        else {
            Self.log.error("Start refused: the saved profile cannot configure the engine")
            completionHandler(TunnelStartError.brokenProfileReference)
            return
        }
        let engine = WireGuardAdapter(with: self) { level, message in
            // Engine messages are interpolated privately, so the unified log
            // redacts them from every reader.
            switch level {
            case .verbose:
                Self.log.debug("\(message, privacy: .private)")
            case .error:
                Self.log.error("\(message, privacy: .private)")
            }
        }
        self.engine = engine
        engine.start(tunnelConfiguration: configuration) { [weak self] adapterError in
            guard let self else { return }
            if let adapterError {
                Self.log.error("Starting the engine failed: \(String(describing: adapterError), privacy: .private)")
                self.engine = nil
                completionHandler(TunnelStartError.engineStartFailed)
                return
            }
            completionHandler(attachPacketFlow() ? nil : TunnelStartError.engineStartFailed)
        }
    }

    /// Connects the system's packet flow to the engine's socket. Returns
    /// false when the tunnel socket cannot be found.
    private func attachPacketFlow() -> Bool {
        guard let descriptor = TunnelSocket.locate() else {
            Self.log.error("Start refused: the tunnel socket was not found")
            return false
        }
        let pump = PacketPump(flow: packetFlow, tunnel: FileHandle(fileDescriptor: descriptor, closeOnDealloc: false))
        self.pump = pump
        pump.start()
        return true
    }
}

/// Moves IP packets from the system to the engine's socket, each prefixed
/// with its protocol version. The system callback is `@Sendable` and cannot
/// be cancelled, so the pump holds only immutable state and ends with the
/// tunnel process.
private final class PacketPump: @unchecked Sendable {
    private let flow: NEPacketTunnelFlow
    private let tunnel: FileHandle

    init(flow: NEPacketTunnelFlow, tunnel: FileHandle) {
        self.flow = flow
        self.tunnel = tunnel
    }

    func start() {
        read()
    }

    private func read() {
        flow.readPackets { [self] packets, protocols in
            var frame = Data()
            for (packet, proto) in zip(packets, protocols) {
                var version = UInt16(proto.intValue).bigEndian
                frame.append(withUnsafeBytes(of: &version) { Data($0) })
                frame.append(packet)
            }
            try? tunnel.write(contentsOf: frame)
            read()
        }
    }
}

/// Start failures the host can surface without leaking configuration details.
enum TunnelStartError: Error {
    case needsProfileImport
    case brokenProfileReference
    case engineStartFailed
}
