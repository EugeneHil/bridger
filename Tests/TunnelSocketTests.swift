import XCTest

final class TunnelSocketTests: XCTestCase {
    func testLocateFindsNoTunnelSocketWithoutATunnel() {
        XCTAssertNil(TunnelSocket.locate(), "a process without a utun socket must not match a descriptor")
    }
}
