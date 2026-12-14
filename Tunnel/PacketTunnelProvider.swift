import NetworkExtension
import os
import WireGuardKit

/// Thin shell around the provider session: the Network Extension subclass
/// keeps only the platform pieces — the keychain resolver, the engine with
/// its private logging, the packet pump and the macOS exit after a stop.
/// Every decision lives in `ProviderSession` and runs in unit tests.
final class PacketTunnelProvider: NEPacketTunnelProvider {
    private static let log = Logger(subsystem: "com.eugenehil.bridger", category: "tunnel")
    private static let tunnelName = "Bridger"

    /// The device-only store under the access group shared with the host.
    private static let defaultSecretStore = KeychainSecretStore(
        client: SecurityKeychainClient(),
        accessGroup: KeychainSecretStore.sharedAccessGroup(
            applicationIdentifierPrefix: Bundle.main.object(forInfoDictionaryKey: "AppIdentifierPrefix") as? String
        )
    )

    private lazy var session = ProviderSession(
        tunnelName: Self.tunnelName,
        secretResolver: { given in
            PacketTunnelProvider.defaultSecretStore.syncSecret(for: given)
        },
        makeEngine: { [weak self] in
            guard let self else { return nil }
            return WireGuardAdapter(with: self) { level, message in
                // Engine messages are interpolated privately, so the unified
                // log redacts them from every reader.
                if level == .error {
                    Self.log.error("\(message, privacy: .private)")
                } else {
                    Self.log.debug("\(message, privacy: .private)")
                }
            }
        },
        attachFlow: { [weak self] in self?.attachPacketFlow() ?? false },
        log: { isError, message in
            if isError {
                Self.log.error("\(message, privacy: .public)")
            } else {
                Self.log.info("\(message, privacy: .public)")
            }
        }
    )

    override func startTunnel(options: [String: NSObject]?, completionHandler: @escaping (Error?) -> Void) {
        let activationAttemptId = options?["activationAttemptId"] as? String
        let source = activationAttemptId == nil ? "OS directly" : "app"
        Self.log.info("Starting tunnel from \(source, privacy: .public)")
        session.start(
            providerConfiguration: (protocolConfiguration as? NETunnelProviderProtocol)?.providerConfiguration,
            completionHandler: completionHandler
        )
    }

    override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        Self.log.info("Stopped with system reason \(reason.rawValue)")
        session.stop {
            completionHandler()
            #if os(macOS)
                // Upstream WireGuard exits here as well: macOS keeps a
                // stopped extension process resident, and a resident one
                // blocks the next activation.
                exit(0)
            #endif
        }
    }

    override func handleAppMessage(_ messageData: Data, completionHandler: ((Data?) -> Void)?) {
        session.handle(message: messageData) { reply in
            completionHandler?(reply)
        }
    }

    /// Connects the system's packet flow to the engine's socket. Returns
    /// false when the tunnel socket cannot be found.
    private func attachPacketFlow() -> Bool {
        guard let descriptor = TunnelSocket.locate() else {
            return false
        }
        let pump = PacketPump(flow: packetFlow, tunnel: FileHandle(fileDescriptor: descriptor, closeOnDealloc: false))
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
