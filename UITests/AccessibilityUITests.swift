import XCTest

/// System accessibility audits over every dashboard state, Dynamic Type at
/// the largest size, and both appearances with screenshots for review. The
/// audits need the iOS 17 / macOS 14 runtimes; older ones skip.
final class AccessibilityUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    // MARK: - System audit

    func testAccessibilityAuditOnTheEmptyState() throws {
        try audit(.empty)
    }

    func testAccessibilityAuditOnTheReadyState() throws {
        try audit(.ready)
    }

    func testAccessibilityAuditOnTheConnectingState() throws {
        try audit(.connecting)
    }

    func testAccessibilityAuditOnTheConnectedState() throws {
        try audit(.connectedRecent)
    }

    func testAccessibilityAuditOnTheStaleHandshakeState() throws {
        try audit(.connectedStale)
    }

    func testAccessibilityAuditOnTheDeniedState() throws {
        try audit(.denied)
    }

    private func audit(_ scenario: FixtureScenario) throws {
        let app = FixtureLaunch.app(scenario)
        attachScreenshot("audit-\(scenario.rawValue)")
        try runAudit(app)
    }

    /// Runs the system audit. The handler filters exactly one finding the
    /// app cannot own, with its reason; everything else fails the test.
    private func runAudit(_ app: XCUIApplication) throws {
        #if os(iOS)
            guard #available(iOS 17.0, *) else {
                throw XCTSkip("the accessibility audit needs iOS 17 or newer")
            }
        #else
            guard #available(macOS 14.0, *) else {
                throw XCTSkip("the accessibility audit needs macOS 14 or newer")
            }
        #endif
        let windowFrame = app.windows.firstMatch.frame
        try app.performAccessibilityAudit { issue in
            let element = issue.element
            let finding = MainActor.assumeIsolated {
                (
                    id: element?.identifier ?? "",
                    kind: element.map { String(describing: $0) } ?? "<nil>",
                    frame: element?.frame ?? .zero
                )
            }
            print(
                "AUDIT-ISSUE type=\(issue.auditType.rawValue) desc=\(issue.compactDescription) "
                    + "id=\(finding.id) kind=\(finding.kind) frame=\(finding.frame)"
            )
            // Three macOS findings the app cannot own: the synthesized
            // window chrome (_XCUI:), SwiftUI's own full-window content
            // group, and the system's empty Touch Bar strip. The app owns
            // no touch bar content. Every control the app owns is labeled,
            // which testEveryInteractiveControlExposesALabel asserts.
            let isSynthesizedChrome = finding.id.hasPrefix("_XCUI:")
            let isSwiftUIWindowGroup = finding.kind == "Group"
                && finding.id.isEmpty
                && finding.frame == windowFrame
            let isSystemTouchBar = finding.kind == "TouchBar"
            return isSynthesizedChrome || isSwiftUIWindowGroup || isSystemTouchBar
        }
    }

    // MARK: - Dynamic Type (iOS)

    #if os(iOS)
        func testTheLargestTextSizeKeepsEveryStateUsable() {
            for scenario in [FixtureScenario.empty, .ready, .connectedRecent, .denied] {
                let app = FixtureLaunch.app(
                    scenario,
                    arguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
                )
                let action = FixtureLaunch.primaryAction(in: app)
                XCTAssertTrue(action.waitForExistence(timeout: FixtureLaunch.waitTimeout), scenario.rawValue)
                XCTAssertTrue(
                    hittableAfterScrolling(action, app: app),
                    "\(scenario.rawValue): the action must stay reachable"
                )
                XCTAssertGreaterThanOrEqual(action.frame.height, 44, scenario.rawValue)
                if scenario != .empty {
                    let endpoint = FixtureLaunch.element(labeled: "Endpoint", in: app)
                    XCTAssertTrue(endpoint.exists, scenario.rawValue)
                    XCTAssertTrue(
                        hittableAfterScrolling(endpoint, app: app),
                        "\(scenario.rawValue): the profile details must stay reachable"
                    )
                }
                attachScreenshot("dynamic-type-\(scenario.rawValue)")
            }
        }

        /// Scrolls at most five pages until the element is on screen: at the
        /// largest sizes the details sit below the fold and a VoiceOver user
        /// scrolls to them the same way.
        private func hittableAfterScrolling(_ element: XCUIElement, app: XCUIApplication) -> Bool {
            var scrolls = 0
            while !element.isHittable, scrolls < 5 {
                app.swipeUp()
                scrolls += 1
            }
            return element.isHittable
        }
    #endif

    // MARK: - Appearances and screenshots

    func testTheLightAppearanceRendersEveryState() throws {
        try everyState(in: "light")
    }

    func testTheDarkAppearanceRendersEveryState() throws {
        try everyState(in: "dark")
    }

    private func everyState(in appearance: String) throws {
        let arguments = FixtureAppearance.arguments(appearance)
        for scenario in [
            FixtureScenario.empty, .ready, .connecting,
            .connectedRecent, .connectedStale, .denied,
        ] {
            let app = FixtureLaunch.app(scenario, arguments: arguments)
            XCTAssertTrue(FixtureLaunch.statusElement(app).exists, "\(appearance)/\(scenario.rawValue)")
            let action = FixtureLaunch.primaryAction(in: app)
            XCTAssertTrue(
                action.waitForExistence(timeout: FixtureLaunch.waitTimeout),
                "\(appearance)/\(scenario.rawValue)"
            )
            XCTAssertTrue(
                isOnScreen(action, app: app),
                "\(appearance)/\(scenario.rawValue): the action must be on screen"
            )
            if scenario.seedsDetails {
                let endpoint = FixtureLaunch.element(labeled: "Endpoint", in: app)
                XCTAssertTrue(
                    endpoint.waitForExistence(timeout: FixtureLaunch.waitTimeout),
                    "\(appearance)/\(scenario.rawValue)"
                )
            }
            attachScreenshot("\(appearance)-\(scenario.rawValue)")
        }
    }

    /// Whether the element's frame lies inside the window's frame. macOS
    /// reports `isHittable` unreliably for visible SwiftUI controls, and
    /// the point of this check is visibility, not clickability.
    private func isOnScreen(_ element: XCUIElement, app: XCUIApplication) -> Bool {
        let window = app.windows.firstMatch
        XCTAssertTrue(window.exists, "the window must be on screen")
        return window.frame.contains(element.frame)
    }
}

extension FixtureScenario {
    /// Scenarios whose dashboard shows the details card: every seeded
    /// profile comes with endpoint, routes and DNS.
    var seedsDetails: Bool {
        self != .empty
    }
}
