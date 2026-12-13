import SwiftUI

@main
struct BridgerApp: App {
    var body: some Scene {
        WindowGroup("Bridger") {
            TunnelDashboardView(model: TunnelDashboardModel(for: .init(
                connection: .disconnected, profile: nil, handshake: .unavailable, failure: nil
            ), profile: nil)) {
                // The controller wiring arrives with the system adapters.
            }
        }
    }
}
