import SwiftUI

/// The confirmation before anything is saved: the proposed name and the
/// endpoint, routes and DNS parsed from the file. Cancel discards the
/// import; confirming is the keyboard's default action. Text follows the
/// user's content size, starting at the Guardian reference sizes.
struct ImportPreviewView: View {
    @Binding var displayName: String
    let details: TunnelDashboardModel.Details
    /// A profile is installed already, so confirming replaces it.
    let isReplacing: Bool
    let isSaving: Bool
    let onConfirm: () -> Void
    let onCancel: () -> Void

    @ScaledMetric(relativeTo: .body) private var titleSize = Guardian.Metrics.titleSize
    @ScaledMetric(relativeTo: .body) private var bodySize = Guardian.Metrics.bodySize

    private var isBlank: Bool {
        displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Guardian.Metrics.cardPadding) {
            Text(isReplacing ? "Replace the tunnel?" : "Add this tunnel?")
                .font(.system(size: titleSize, weight: .semibold))
            TextField("Name", text: $displayName)
                .font(.system(size: bodySize))
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("Tunnel name")
            TunnelDetailRows(details: details)
                .padding(Guardian.Metrics.cardPadding)
                .frame(maxWidth: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: Guardian.Metrics.cardRadius)
                        .fill(Color.secondary.opacity(0.08))
                )
            HStack {
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                    .frame(minHeight: Guardian.Metrics.minimumHitSize)
                Spacer()
                Button(isSaving ? "Saving…" : isReplacing ? "Replace" : "Add tunnel", action: onConfirm)
                    .buttonStyle(.borderedProminent)
                    .tint(Guardian.Palette.accent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(isSaving || isBlank)
                    .frame(minHeight: Guardian.Metrics.minimumHitSize)
            }
            .font(.system(size: bodySize, weight: .medium))
        }
        .padding(Guardian.Metrics.cardPadding)
        .frame(width: Guardian.Metrics.previewWidth)
    }
}
