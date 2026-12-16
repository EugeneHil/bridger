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
                .foregroundStyle(.primary.opacity(0.75))
            selectableValue(value)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // macOS drops a container's explicit accessibilityValue, so the
        // value rides in the label there; iOS keeps the title and value
        // separate, which VoiceOver reads as "title, value".
        #if os(macOS)
            .accessibilityElement(children: .ignore)
            // The ignored children leave the element roleless, which both
            // VoiceOver and the audit read as an unknown role; a detail row
            // is static text.
            .accessibilityAddTraits(.isStaticText)
            .accessibilityLabel("\(title), \(value)")
        #else
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
            .accessibilityValue(value)
        #endif
    }

    /// The monospace value, selectable on iOS. The macOS selection marker
    /// breaks the accessibility parent/child chain that the audit checks,
    /// so the Mac reads the value without it.
    @ViewBuilder
    private func selectableValue(_ value: String) -> some View {
        let text = Text(value)
            .font(.system(size: monoSize, weight: .medium, design: .monospaced))
        #if os(macOS)
            text
        #else
            text.textSelection(.enabled)
        #endif
    }
}
