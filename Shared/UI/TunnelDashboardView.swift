import SwiftUI

/// The Guardian-family tunnel dashboard: a status header with the ON/OFF
/// badge, one primary action, and a details card with the endpoint, routes
/// and DNS in monospace. While disconnected the profile can be replaced or
/// removed. The iPhone stacks the cards; the Mac places them side by side
/// when the window is wide enough (560 pt threshold).
struct TunnelDashboardView: View {
    let model: TunnelDashboardModel
    let action: () -> Void
    /// Whether Replace and Remove are offered.
    var canEditProfile = false
    var onReplace: () -> Void = {}
    var onRemove: () -> Void = {}

    // Text follows the user's content size, starting at the Guardian
    // reference sizes.
    @ScaledMetric(relativeTo: .caption) private var captionSize = Guardian.Metrics.captionSize
    @ScaledMetric(relativeTo: .body) private var titleSize = Guardian.Metrics.titleSize
    @ScaledMetric(relativeTo: .body) private var bodySize = Guardian.Metrics.bodySize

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
                    .font(.system(size: captionSize, weight: .semibold))
                    .padding(.horizontal, Guardian.Metrics.buttonRadius)
                    .padding(.vertical, 2)
                    .background(
                        Capsule().fill(model.badgeIsOn ? Guardian.Palette.on : Guardian.Palette.off)
                    )
                    .foregroundStyle(.black)
                    .accessibilityLabel("VPN status")
                    .accessibilityValue(model.badgeIsOn ? "On" : "Off")
                Text(model.statusText)
                    .font(.system(size: titleSize, weight: .semibold))
            }
            if let failure = model.failureMessage {
                Text(failure)
                    .font(.system(size: captionSize))
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Tunnel failure")
                    .accessibilityValue(failure)
            }
            if let handshake = model.handshakeLine {
                Text(handshake)
                    .font(.system(size: captionSize))
                    .foregroundStyle(.secondary)
            }
            Button(action: action) {
                Text(model.actionTitle)
                    .font(.system(size: bodySize, weight: .medium))
                    .frame(maxWidth: .infinity, minHeight: Guardian.Metrics.minimumHitSize)
            }
            .buttonStyle(.borderedProminent)
            .tint(Guardian.Palette.accent)
            .disabled(!model.actionEnabled)
            .cornerRadius(Guardian.Metrics.buttonRadius)
            .accessibilityHint(model.actionEnabled ? "Activates the primary tunnel action" : "")
            if canEditProfile {
                HStack(spacing: Guardian.Metrics.buttonRadius) {
                    profileButton("Replace…", action: onReplace)
                    profileButton("Remove…", action: onRemove)
                }
            }
        }
        .padding(Guardian.Metrics.cardPadding)
        .background(
            RoundedRectangle(cornerRadius: Guardian.Metrics.cardRadius)
                .fill(Color.secondary.opacity(0.08))
        )
    }

    private func profileButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.system(size: bodySize))
            .buttonStyle(.bordered)
            .frame(minHeight: Guardian.Metrics.minimumHitSize)
    }

    private func detailsCard(_ details: TunnelDashboardModel.Details) -> some View {
        TunnelDetailRows(details: details)
            .padding(Guardian.Metrics.cardPadding)
            .background(
                RoundedRectangle(cornerRadius: Guardian.Metrics.cardRadius)
                    .fill(Color.secondary.opacity(0.08))
            )
    }
}
