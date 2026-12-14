import Foundation
import NetworkExtension
import WireGuardKitC

/// Locates the utun socket the system opened for the tunnel. The packet
/// tunnel API hands out no descriptor, so, like upstream WireGuard, the
/// provider looks for the open kernel-control socket connected to
/// `com.apple.net.utun_control`.
enum TunnelSocket {
    private static let controlName = "com.apple.net.utun_control"
    private static let lastCheckedDescriptor: Int32 = 1024

    /// The descriptor of the tunnel socket, or nil when there is none.
    static func locate() -> Int32? {
        var info = ctl_info()
        let capacity = MemoryLayout.size(ofValue: info.ctl_name)
        withUnsafeMutablePointer(to: &info.ctl_name) { name in
            name.withMemoryRebound(to: CChar.self, capacity: capacity) { buffer in
                _ = strncpy(buffer, controlName, capacity)
            }
        }

        for descriptor: Int32 in 0 ... lastCheckedDescriptor {
            var address = sockaddr_ctl()
            var length = socklen_t(MemoryLayout.size(ofValue: address))
            let hasPeer = withUnsafeMutablePointer(to: &address) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { socket in
                    getpeername(descriptor, socket, &length) == 0
                }
            }
            guard hasPeer, address.sc_family == AF_SYSTEM else { continue }
            if info.ctl_id == 0, ioctl(descriptor, CTLIOCGINFO, &info) != 0 {
                continue
            }
            if address.sc_id == info.ctl_id {
                return descriptor
            }
        }
        return nil
    }
}
