import XCTest

final class TunnelBootstrapTests: XCTestCase {
    private let reference = Data("test-reference".utf8)

    func testProviderConfigurationYieldsTheSavedReference() {
        let extracted = TunnelBootstrap.profileReference(
            inProviderConfiguration: [TunnelBootstrap.profileReferenceKey: reference]
        )

        XCTAssertEqual(extracted, reference)
    }

    func testMissingOrMalformedProviderConfigurationYieldsNoReference() {
        XCTAssertNil(TunnelBootstrap.profileReference(inProviderConfiguration: nil))
        XCTAssertNil(TunnelBootstrap.profileReference(inProviderConfiguration: [:]))
        XCTAssertNil(TunnelBootstrap.profileReference(inProviderConfiguration: ["other": Data("x".utf8)]))
        let empty = [TunnelBootstrap.profileReferenceKey: Data()]
        XCTAssertNil(TunnelBootstrap.profileReference(inProviderConfiguration: empty))
        let wrongType = [TunnelBootstrap.profileReferenceKey: "not-data"]
        XCTAssertNil(TunnelBootstrap.profileReference(inProviderConfiguration: wrongType))
    }

    func testStartWithoutAReferenceAsksForAProfile() {
        XCTAssertEqual(
            TunnelBootstrap.startDecision(providerConfiguration: nil, storedSecret: nil),
            .needsProfileImport
        )
    }

    func testStartWithAnUnresolvableReferenceReportsABrokenReference() {
        XCTAssertEqual(
            TunnelBootstrap.startDecision(
                providerConfiguration: [TunnelBootstrap.profileReferenceKey: reference],
                storedSecret: nil
            ),
            .brokenProfileReference
        )
    }

    func testStartWithAResolvableReferenceIsReady() {
        XCTAssertEqual(
            TunnelBootstrap.startDecision(
                providerConfiguration: [TunnelBootstrap.profileReferenceKey: reference],
                storedSecret: Data("private-configuration".utf8)
            ),
            .readyToConnect
        )
    }
}
