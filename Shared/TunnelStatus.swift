enum TunnelStatus {
    case unconfigured
    case disconnected
    case connecting
    case connected

    var isActive: Bool {
        self == .connected
    }
}
