import WireGuardKit
import WireGuardKitGo
import XCTest

final class WireGuardKitBridgeTests: XCTestCase {
    func testGoBridgeReportsItsVersion() {
        XCTAssertFalse(String(cString: wgVersion()).isEmpty)
    }

    func testPrivateKeyDerivesAPublicKey() {
        let key = PrivateKey()

        XCTAssertEqual(key.rawValue.count, 32)
        XCTAssertEqual(key.publicKey.rawValue.count, 32)
    }
}
