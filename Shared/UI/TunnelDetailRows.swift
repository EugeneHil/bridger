import SwiftUI

/// Endpoint, routes and DNS in monospace, shared by the dashboard card
/// and the import preview.
struct TunnelDetailRows: View {
    let details: TunnelDashboardModel.Details

    // Text follows the user's content size, starting at the Guardian
    // reference sizes.
    @ScaledMetric(relativeTo: .caption) private var captionSize = Guardian.Metrics.captionSize
    @ScaledMetric(relativeTo: .body) private var monoSize = Guardian.Metrics.monoSize

    var body: some View {
        VStack(alignment: .leading, spacing: Guardian.Metrics.buttonRadius) {
            row("Endpoint", details.endpoint)
            row("Routes", details.routes.joined(separator: ", "))
            row("DNS", details.dns)
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: captionSize))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: monoSize, weight: .medium, design: .monospaced))
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }
}
