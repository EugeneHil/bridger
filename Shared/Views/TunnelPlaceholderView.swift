import SwiftUI

struct TunnelPlaceholderView: View {
    private let status = TunnelStatus.unconfigured

    var body: some View {
        VStack {
            Text("No tunnel configured")
            Text(status.isActive ? "ON" : "OFF")
                .accessibilityLabel("VPN status")
                .accessibilityValue(status.isActive ? "On" : "Off")
        }
        .padding()
    }
}
