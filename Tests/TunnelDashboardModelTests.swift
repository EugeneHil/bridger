import XCTest

final class TunnelDashboardModelTests: XCTestCase {
    private let configurationText = [
        "[Interface]",
        "PrivateKey = \(Data(repeating: 1, count: 32).base64EncodedString())",
        "Address = 10.7.0.2/32",
        "",
        "[Peer]",
        "PublicKey = \(Data(repeating: 2, count: 32).base64EncodedString())",
        "AllowedIPs = 0.0.0.0/0, ::/0",
        "Endpoint = 203.0.113.7:51820",
    ].joined(separator: "\n")

    private lazy var profile = StoredProfile(displayName: "Office", configurationText: configurationText)
    private let base = TunnelSnapshot(connection: .disconnected, profile: nil, handshake: .unavailable, failure: nil)

    // MARK: - States

    func testEmptyStateOffersTheImportAction() {
        let model = TunnelDashboardModel(for: base, profile: nil)

        XCTAssertFalse(model.badgeIsOn)
        XCTAssertEqual(model.statusText, "No tunnel configured")
        XCTAssertEqual(model.actionTitle, "Add a tunnel")
        XCTAssertTrue(model.actionEnabled)
        XCTAssertNil(model.details)
        XCTAssertNil(model.handshakeLine)
        XCTAssertNil(model.failureMessage)
    }

    func testDisconnectedStateShowsTheProfileAndConnectAction() {
        let model = TunnelDashboardModel(for: base, profile: profile)

        XCTAssertFalse(model.badgeIsOn)
        XCTAssertEqual(model.statusText, "Office")
        XCTAssertEqual(model.actionTitle, "Connect")
        XCTAssertTrue(model.actionEnabled)
        XCTAssertEqual(model.details?.endpoint, "203.0.113.7:51820")
        XCTAssertEqual(model.details?.routes, ["0.0.0.0/0", "::/0"])
        XCTAssertEqual(model.details?.dns, "unspecified")
    }

    func testConnectingLabelsThePendingActionAndDisablesIt() {
        let snapshot = TunnelSnapshot(
            connection: .connecting, profile: profile, handshake: .unavailable, failure: nil
        )

        let model = TunnelDashboardModel(for: snapshot, profile: profile)

        XCTAssertFalse(model.badgeIsOn)
        XCTAssertEqual(model.actionTitle, "Connecting…")
        XCTAssertFalse(model.actionEnabled, "pending actions suppress duplicate requests")
    }

    func testActiveStateTurnsTheBadgeOnAndDisconnects() {
        let snapshot = TunnelSnapshot(
            connection: .connected,
            profile: profile,
            handshake: .recorded(Date(timeIntervalSince1970: 900)),
            failure: nil
        )

        let model = TunnelDashboardModel(for: snapshot, profile: profile, now: Date(timeIntervalSince1970: 960))

        XCTAssertTrue(model.badgeIsOn)
        XCTAssertEqual(model.actionTitle, "Disconnect")
        XCTAssertTrue(model.actionEnabled)
        XCTAssertEqual(model.handshakeLine, "Last handshake 1 min ago")
    }

    func testDisconnectingLabelsThePendingAction() {
        let snapshot = TunnelSnapshot(
            connection: .disconnecting, profile: profile, handshake: .unavailable, failure: nil
        )

        let model = TunnelDashboardModel(for: snapshot, profile: profile)

        XCTAssertEqual(model.actionTitle, "Disconnecting…")
        XCTAssertFalse(model.actionEnabled)
    }

    func testPermissionDeniedExplainsAndOffersARetry() {
        let snapshot = TunnelSnapshot(
            connection: .disconnected, profile: profile, handshake: .unavailable, failure: .permissionDenied
        )

        let model = TunnelDashboardModel(for: snapshot, profile: profile)

        XCTAssertEqual(model.failureMessage, "The system denied the VPN permission. Try again.")
        XCTAssertEqual(model.actionTitle, "Connect")
        XCTAssertTrue(model.actionEnabled)
    }

    func testFailedStartOffersARetry() {
        let snapshot = TunnelSnapshot(
            connection: .disconnected, profile: profile, handshake: .unavailable, failure: .startFailed
        )

        let model = TunnelDashboardModel(for: snapshot, profile: profile)

        XCTAssertEqual(model.failureMessage, "Starting the tunnel failed. Try again.")
        XCTAssertEqual(model.actionTitle, "Connect")
        XCTAssertTrue(model.actionEnabled)
    }

    // MARK: - Handshake wording

    func testActiveInterfaceWithNoHandshakeNeverClaimsServerReachability() {
        let snapshot = TunnelSnapshot(
            connection: .connected, profile: profile, handshake: .none, failure: nil
        )

        let model = TunnelDashboardModel(for: snapshot, profile: profile)

        XCTAssertEqual(model.handshakeLine, "No peer handshake yet")
        let visible = [model.handshakeLine ?? "", model.details?.rowsText ?? ""].joined(separator: " ")
        XCTAssertFalse(visible.lowercased().contains("reach"), "the interface must not claim server reachability")
    }

    func testStaleHandshakeSaysSo() {
        let snapshot = TunnelSnapshot(
            connection: .connected,
            profile: profile,
            handshake: .recorded(Date(timeIntervalSince1970: 0)),
            failure: nil
        )

        let model = TunnelDashboardModel(for: snapshot, profile: profile, now: Date(timeIntervalSince1970: 600))

        XCTAssertTrue(model.handshakeLine?.contains("stale") ?? false, "older than three minutes must read as stale")
    }

    func testUnavailableHandshakeShowsNothing() {
        let model = TunnelDashboardModel(for: base, profile: profile)

        XCTAssertNil(model.handshakeLine)
    }
}
