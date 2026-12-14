import WireGuardKit

/// What the session needs from the WireGuard engine: the vendored adapter's
/// completion-handler surface. Tests substitute a scripted engine.
protocol TunnelEngine: AnyObject {
    func start(tunnelConfiguration: TunnelConfiguration, completionHandler: @escaping (WireGuardAdapterError?) -> Void)
    func stop(completionHandler: @escaping (WireGuardAdapterError?) -> Void)
    func getRuntimeConfiguration(completionHandler: @escaping (String?) -> Void)
}

extension WireGuardAdapter: TunnelEngine {}
