import XCTest

final class TunnelIdentifiersTests: XCTestCase {
    func testTheTunnelExtensionIsNamedAfterItsHost() {
        XCTAssertEqual(
            TunnelBootstrap.providerBundleIdentifier(hostBundleIdentifier: "com.eugenehil.bridger"),
            "com.eugenehil.bridger.tunnel"
        )
        XCTAssertEqual(
            TunnelBootstrap.providerBundleIdentifier(hostBundleIdentifier: "com.eugenehil.bridger.mac"),
            "com.eugenehil.bridger.mac.tunnel"
        )
    }

    func testTheSharedKeychainGroupIsFixedAndCarriesNoTeamPrefix() {
        XCTAssertEqual(TunnelBootstrap.keychainAccessGroupName, "com.eugenehil.bridger.shared")
    }
}
