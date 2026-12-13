import SwiftUI

/// The Guardian-family tunnel dashboard: a status header with the ON/OFF
/// badge, one primary action, and a details card with the endpoint, routes
/// and DNS in monospace. The iPhone stacks the cards; the Mac places them
/// side by side when the window is wide enough (560 pt threshold).
struct TunnelDashboardView: View {
    let model: TunnelDashboardModel
    let action: () -> Void

    var body: some View {
        #if os(macOS)
            GeometryReader { proxy in
                if proxy.size.width >= Guardian.Metrics.sideBySideWidth {
                    HStack(alignment: .top, spacing: Guardian.Metrics.cardPadding) {
                        columns
                    }
                } else {
                    ScrollView { columns }
                }
            }
            .padding()
        #else
            ScrollView {
                columns
            }
            .padding()
        #endif
    }

    @ViewBuilder
    private var columns: some View {
        #if os(macOS)
            statusCard
                .frame(maxWidth: .infinity, alignment: .topLeading)
            if let details = model.details {
                detailsCard(details)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        #else
            VStack(alignment: .leading, spacing: Guardian.Metrics.cardPadding) {
                statusCard
                if let details = model.details {
                    detailsCard(details)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        #endif
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: Guardian.Metrics.cardPadding) {
            HStack(spacing: Guardian.Metrics.cardPadding / 2) {
                Text(model.badgeIsOn ? "ON" : "OFF")
                    .font(.system(size: Guardian.Metrics.captionSize, weight: .semibold))
                    .padding(.horizontal, Guardian.Metrics.buttonRadius)
                    .padding(.vertical, 2)
                    .background(
                        Capsule().fill(model.badgeIsOn ? Guardian.Palette.on : Guardian.Palette.off)
                    )
                    .foregroundStyle(.black)
                    .accessibilityLabel("VPN status")
                    .accessibilityValue(model.badgeIsOn ? "On" : "Off")
                Text(model.statusText)
                    .font(.system(size: Guardian.Metrics.titleSize, weight: .semibold))
            }
            if let failure = model.failureMessage {
                Text(failure)
                    .font(.system(size: Guardian.Metrics.captionSize))
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Tunnel failure")
                    .accessibilityValue(failure)
            }
            if let handshake = model.handshakeLine {
                Text(handshake)
                    .font(.system(size: Guardian.Metrics.captionSize))
                    .foregroundStyle(.secondary)
            }
            Button(action: action) {
                Text(model.actionTitle)
                    .font(.system(size: Guardian.Metrics.bodySize, weight: .medium))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Guardian.Metrics.buttonRadius)
            }
            .buttonStyle(.borderedProminent)
            .tint(Guardian.Palette.accent)
            .disabled(!model.actionEnabled)
            .cornerRadius(Guardian.Metrics.buttonRadius)
            .accessibilityHint(model.actionEnabled ? "Activates the primary tunnel action" : "")
        }
        .padding(Guardian.Metrics.cardPadding)
        .background(
            RoundedRectangle(cornerRadius: Guardian.Metrics.cardRadius)
                .fill(Color.secondary.opacity(0.08))
        )
    }

    private func detailsCard(_ details: TunnelDashboardModel.Details) -> some View {
        VStack(alignment: .leading, spacing: Guardian.Metrics.buttonRadius) {
            detailRow("Endpoint", details.endpoint)
            detailRow("Routes", details.routes.joined(separator: ", "))
            detailRow("DNS", details.dns)
        }
        .padding(Guardian.Metrics.cardPadding)
        .background(
            RoundedRectangle(cornerRadius: Guardian.Metrics.cardRadius)
                .fill(Color.secondary.opacity(0.08))
        )
    }

    private func detailRow(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: Guardian.Metrics.captionSize))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: Guardian.Metrics.monoSize, weight: .medium, design: .monospaced))
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }
}
