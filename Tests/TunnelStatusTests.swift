import XCTest

final class TunnelStatusTests: XCTestCase {
    func testUnconfiguredTunnelIsOff() {
        XCTAssertFalse(TunnelStatus.unconfigured.isActive)
    }

    func testDisconnectedAndConnectingTunnelsAreOff() {
        XCTAssertFalse(TunnelStatus.disconnected.isActive)
        XCTAssertFalse(TunnelStatus.connecting.isActive)
    }

    func testConnectedTunnelIsOn() {
        XCTAssertTrue(TunnelStatus.connected.isActive)
    }
}
