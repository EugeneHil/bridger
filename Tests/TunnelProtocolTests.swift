import NetworkExtension
import XCTest

final class TunnelProtocolTests: XCTestCase {
    func testTheProtocolPointsAtTheExtensionAndCarriesOnlyTheReference() {
        let reference = Data("stored-reference".utf8)

        let tunnel = NETunnelProviderCalls.makeProviderProtocol(
            providerIdentifier: "com.eugenehil.bridger.tunnel",
            reference: reference
        )

        XCTAssertEqual(tunnel.providerBundleIdentifier, "com.eugenehil.bridger.tunnel")
        let configuration = tunnel.providerConfiguration ?? [:]
        XCTAssertEqual(configuration.count, 1, "the provider configuration must carry the reference and nothing else")
        XCTAssertEqual(
            configuration[TunnelBootstrap.profileReferenceKey] as? Data,
            reference
        )
        XCTAssertEqual(tunnel.serverAddress, "Unspecified")
    }

    func testWithoutAReferenceTheConfigurationStaysEmpty() {
        let tunnel = NETunnelProviderCalls.makeProviderProtocol(
            providerIdentifier: "com.eugenehil.bridger.mac.tunnel",
            reference: nil
        )

        let configuration = tunnel.providerConfiguration ?? [:]
        XCTAssertEqual(configuration.count, 0)
        XCTAssertEqual(tunnel.providerBundleIdentifier, "com.eugenehil.bridger.mac.tunnel")
        XCTAssertEqual(tunnel.serverAddress, "Unspecified")
    }
}
