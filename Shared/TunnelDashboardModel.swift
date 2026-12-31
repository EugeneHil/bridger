import SwiftUI

/// Pure presentation mapping from the tunnel snapshot to what the dashboard
/// shows. The wording must never claim the VPS is reachable: an active local
/// interface says nothing about the peer.
struct TunnelDashboardModel: Equatable {
    /// The window before anything is saved.
    static let empty = TunnelDashboardModel(
        for: TunnelSnapshot(connection: .disconnected, profile: nil, handshake: .unavailable, failure: nil),
        profile: nil
    )

    struct Details: Equatable {
        static let empty = Details(endpoint: "", routes: [], dns: "", rowsText: "")

        let endpoint: String
        let routes: [String]
        let dns: String
        let rowsText: String
    }

    private(set) var badgeIsOn: Bool
    private(set) var statusText: String
    private(set) var actionTitle: String
    private(set) var actionEnabled: Bool
    private(set) var details: Details?
    private(set) var handshakeLine: String?
    private(set) var failureMessage: String?

    private init() {
        badgeIsOn = false
        statusText = "No tunnel configured"
        actionTitle = "Add a tunnel"
        actionEnabled = true
        details = nil
        handshakeLine = nil
        failureMessage = nil
    }

    /// Builds the model for the given snapshot. `now` is injectable so the
    /// staleness wording stays testable.
    init(for snapshot: TunnelSnapshot, profile: StoredProfile?, now: @autoclosure () -> Date = Date()) {
        let parsed = profile.flatMap { try? ProfileImport.preview(name: $0.displayName, text: $0.configurationText) }
        let name = parsed?.name ?? profile?.displayName ?? "No tunnel configured"
        let details = parsed.map(Self.details(of:))
        let failure = Self.failureMessage(snapshot.failure)

        switch snapshot.connection {
        case .disconnected where profile == nil:
            self = Self.empty(message: failure)
        case .connecting:
            self = Self.pending(
                badgeIsOn: false,
                name: name,
                title: "Connecting…",
                details: details,
                message: failure
            )
        case .disconnecting:
            self = Self.pending(
                badgeIsOn: true,
                name: name,
                title: "Disconnecting…",
                details: details,
                message: failure,
                handshake: Self.handshakeLine(snapshot.handshake, now: now())
            )
        case .connected:
            self = Self.active(
                name: name,
                details: details,
                message: failure,
                handshake: Self.handshakeLine(snapshot.handshake, now: now())
            )
        case .disconnected:
            self = Self.ready(name: name, details: details, message: failure)
        }
    }

    private static func empty(message: String?) -> TunnelDashboardModel {
        var model = TunnelDashboardModel()
        model.failureMessage = message
        return model
    }

    private static func pending(
        badgeIsOn: Bool,
        name: String,
        title: String,
        details: Details?,
        message: String?,
        handshake: String? = nil
    ) -> TunnelDashboardModel {
        var model = TunnelDashboardModel()
        model.badgeIsOn = badgeIsOn
        model.statusText = name
        model.actionTitle = title
        model.actionEnabled = false
        model.details = details
        model.handshakeLine = handshake
        model.failureMessage = message
        return model
    }

    private static func active(
        name: String,
        details: Details?,
        message: String?,
        handshake: String?
    ) -> TunnelDashboardModel {
        var model = TunnelDashboardModel()
        model.badgeIsOn = true
        model.statusText = name
        model.actionTitle = "Disconnect"
        model.details = details
        model.handshakeLine = handshake
        model.failureMessage = message
        return model
    }

    private static func ready(name: String, details: Details?, message: String?) -> TunnelDashboardModel {
        var model = TunnelDashboardModel()
        model.statusText = name
        model.actionTitle = "Connect"
        model.details = details
        model.failureMessage = message
        return model
    }

    private static func failureMessage(_ failure: TunnelFailure?) -> String? {
        switch failure {
        case .permissionDenied:
            "The system denied the VPN permission. Try again."
        case .startFailed:
            "Starting the tunnel failed. Try again."
        case nil:
            nil
        }
    }

    /// Endpoint, routes and DNS as the preview and the dashboard show them.
    static func details(of preview: ProfileImport.Preview) -> Details {
        let endpoint = preview.peer.endpoint
        let routes = preview.peer.allowedIPs
        let dns = preview.dnsServers.isEmpty ? "unspecified" : preview.dnsServers.joined(separator: ", ")
        let rows = [endpoint, routes.joined(separator: ", "), dns].joined(separator: "\n")
        return Details(endpoint: endpoint, routes: routes, dns: dns, rowsText: rows)
    }

    private static func handshakeLine(_ handshake: HandshakeInfo, now: Date) -> String? {
        switch handshake {
        case .unavailable:
            return nil
        case .none:
            // An active interface alone does not mean the server is reachable.
            return "No peer handshake yet"
        case let .recorded(date):
            let minutes = max(0, Int(now.timeIntervalSince(date) / 60))
            if handshake.staleness(at: now) == .stale {
                return "Last handshake \(minutes) min ago (stale)"
            }
            return "Last handshake \(minutes) min ago"
        }
    }
}
