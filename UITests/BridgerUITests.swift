import XCTest

/// Drives the dashboard through the app's Debug fixture mode: each launch
/// argument selects a deterministic scenario over in-memory fakes, so no
/// signed tunnel is needed. A simulator run closes no device checkbox.
final class BridgerUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    // MARK: - Launch scenarios

    func testEmptyOffersTheImportActionWithoutProfileEdits() {
        let app = launch(.empty)

        XCTAssertEqual(app.buttons["Add a tunnel"].firstMatch.label, "Add a tunnel")
        XCTAssertEqual(statusText(app), "No tunnel configured")
        XCTAssertFalse(app.buttons["Replace…"].exists, "nothing to replace yet")
        XCTAssertFalse(app.buttons["Remove…"].exists, "nothing to remove yet")
    }

    func testReadyShowsConnectWithTheProfileEdits() {
        let app = launch(.ready)

        XCTAssertEqual(app.buttons["Connect"].firstMatch.label, "Connect")
        XCTAssertEqual(statusText(app), "Office")
        XCTAssertTrue(app.buttons["Replace…"].exists)
        XCTAssertTrue(app.buttons["Remove…"].exists)
    }

    func testConnectingLabelsThePendingAction() throws {
        #if os(macOS)
            try skipUnlessEventsCanBePosted()
        #endif
        let app = launch(.ready)

        // The fixture never publishes a settled status, so the request
        // stays pending: the launch-time scenario has a refresh race, the
        // tap does not.
        app.buttons["Connect"].firstMatch.tap()

        let connecting = app.buttons["Connecting…"].firstMatch
        XCTAssertTrue(connecting.waitForExistence(timeout: waitTimeout))
        XCTAssertFalse(connecting.isEnabled, "a pending action suppresses duplicate requests")
        XCTAssertFalse(app.buttons["Replace…"].exists, "a connecting tunnel cannot be edited")
    }

    func testConnectedShowsTheBadgeTheHandshakeAndTheDisconnectAction() {
        let app = launch(.connectedRecent)

        XCTAssertTrue(app.buttons["Disconnect"].waitForExistence(timeout: waitTimeout))
        XCTAssertEqual(statusValue(app), "On", "the badge must read ON while connected")
        XCTAssertEqual(handshakeLine(app), "Last handshake 0 min ago")
        XCTAssertFalse(app.buttons["Replace…"].exists, "a connected tunnel cannot be edited")
    }

    func testAStaleHandshakeSaysSo() {
        let app = launch(.connectedStale)

        XCTAssertTrue(app.buttons["Disconnect"].waitForExistence(timeout: waitTimeout))
        XCTAssertTrue(handshakeLine(app).contains("stale"), "an old handshake must read as stale")
    }

    func testADeniedPermissionExplainsAndOffersARetry() throws {
        #if os(macOS)
            try skipUnlessEventsCanBePosted()
        #endif
        let app = launch(.denied)

        app.buttons["Connect"].firstMatch.tap()
        let failure = app.staticTexts["Tunnel failure"].firstMatch
        XCTAssertTrue(failure.waitForExistence(timeout: waitTimeout))
        XCTAssertEqual(failure.value as? String, "The system denied the VPN permission. Try again.")
        XCTAssertTrue(app.buttons["Connect"].firstMatch.exists, "a denied attempt restores a usable action")
    }

    // MARK: - Flows

    func testTheImportPreviewCancelsWithoutSaving() throws {
        #if os(macOS)
            try skipUnlessEventsCanBePosted()
        #endif
        let app = launch(.empty)

        app.buttons["Add a tunnel"].firstMatch.tap()
        XCTAssertTrue(app.textFields["Tunnel name"].waitForExistence(timeout: waitTimeout))
        XCTAssertEqual(app.textFields["Tunnel name"].value as? String, "office")
        XCTAssertTrue(app.staticTexts["Add this tunnel?"].exists)

        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertFalse(app.textFields["Tunnel name"].exists, "cancel discards the preview")
        XCTAssertEqual(statusText(app), "No tunnel configured", "nothing was saved")
    }

    func testRemovalConfirmsInPlaceAndEmptiesTheDashboard() throws {
        #if os(macOS)
            try skipUnlessEventsCanBePosted()
        #endif
        let app = launch(.ready)

        let remove = app.buttons["Remove…"].firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout: waitTimeout))
        // A coordinate tap: the accessibility tap path can deliver twice.
        remove.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()

        // The confirmation replaces the profile buttons in place.
        let confirm = app.buttons["Confirm removal"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: waitTimeout), "removal must ask for confirmation")

        app.buttons["Keep"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertEqual(statusText(app), "Office", "keeping keeps the profile")

        XCTAssertTrue(app.buttons["Remove…"].firstMatch.waitForExistence(timeout: waitTimeout))
        app.buttons["Remove…"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let confirmButton = app.buttons["Confirm removal"].firstMatch
        XCTAssertTrue(confirmButton.waitForExistence(timeout: waitTimeout))
        confirmButton.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["Add a tunnel"].waitForExistence(timeout: waitTimeout))
        XCTAssertEqual(statusText(app), "No tunnel configured")
    }

    // MARK: - Accessibility

    func testLabelsAndValuesExposeTheState() {
        let app = launch(.connectedRecent)

        XCTAssertEqual(statusValue(app), "On")
        let endpoint = firstElement(withLabelContaining: "203.0.113.7:51820", in: app)
        XCTAssertTrue(endpoint.exists, "the detail rows must expose their values")
        // An empty-string value counts as absent: macOS exposes the row's
        // value as "" and carries the content in the label.
        let valueText = endpoint.value as? String ?? ""
        let reading = valueText.isEmpty ? endpoint.label : valueText
        XCTAssertTrue(reading.contains("203.0.113.7:51820"), "the endpoint value must be readable")
        // iOS carries the title in the label, macOS in the combined value.
        XCTAssertTrue(
            endpoint.label.contains("Endpoint") || reading.contains("Endpoint"),
            "the row must expose its title"
        )
        XCTAssertNotNil(app.staticTexts["VPN status"], "the badge must expose the VPN status label")
    }

    func testEveryControlMeetsTheMinimumHitArea() throws {
        #if os(macOS)
            try skipUnlessEventsCanBePosted()
        #endif
        let app = launch(.ready)

        for title in ["Connect", "Replace…", "Remove…"] {
            let button = app.buttons[title].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: waitTimeout), title)
            XCTAssertGreaterThanOrEqual(
                button.frame.height, 44,
                "\(title) must offer at least a 44 pt hit area"
            )
        }

        // The removal confirmation swaps in two more controls in place.
        app.buttons["Remove…"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        for title in ["Confirm removal", "Keep"] {
            let button = app.buttons[title].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: waitTimeout), title)
            XCTAssertGreaterThanOrEqual(
                button.frame.height, 44,
                "\(title) must offer at least a 44 pt hit area"
            )
        }
    }

    func testTheDisconnectActionMeetsTheMinimumHitArea() {
        let app = launch(.connectedRecent)

        let disconnect = app.buttons["Disconnect"].firstMatch
        XCTAssertTrue(disconnect.waitForExistence(timeout: waitTimeout))
        XCTAssertGreaterThanOrEqual(
            disconnect.frame.height, 44,
            "Disconnect must offer at least a 44 pt hit area"
        )
    }

    func testEveryInteractiveControlExposesALabel() {
        for scenario in [FixtureScenario.empty, .ready, .connectedRecent, .denied] {
            let app = FixtureLaunch.app(scenario)
            for button in app.buttons.allElementsBoundByIndex {
                // The synthesized window chrome has no label by design and
                // is not an app control.
                if button.identifier.hasPrefix("_XCUI:") {
                    continue
                }
                XCTAssertFalse(
                    button.label.isEmpty,
                    "\(scenario.rawValue): the control \(button.description) must expose a label"
                )
            }
        }
    }

    // Dynamic Type is an iPhone check: the Mac utility window does not
    // scale through the content-size category.
    #if os(iOS)
        func testAccessibilityContentSizeGrowsTheTextAndKeepsTheActionHittable() {
            let regular = launch(.ready)
            let regularHeight = statusTextElement(regular).frame.height
            terminate(regular)

            let accessible = launch(.ready, contentSize: "UICTContentSizeCategoryAccessibilityXXXL")
            let scaled = statusTextElement(accessible)
            XCTAssertTrue(scaled.waitForExistence(timeout: waitTimeout))
            XCTAssertGreaterThan(scaled.frame.height, regularHeight, "the text must grow at accessibility sizes")
            XCTAssertTrue(
                accessible.buttons["Connect"].firstMatch.isHittable,
                "the primary action must stay reachable at accessibility sizes"
            )
        }
    #endif

    // MARK: - Fixtures

    private let waitTimeout: TimeInterval = 10

    private enum Scenario: String {
        case empty
        case ready
        case connecting
        case connectedRecent = "connected-recent"
        case connectedStale = "connected-stale"
        case denied
    }

    private func launch(_ scenario: Scenario, contentSize: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-UITestScenario", scenario.rawValue]
        if let contentSize {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", contentSize]
        }
        app.launch()
        // The dashboard has rendered once its status text exists.
        XCTAssertTrue(statusTextElement(app).waitForExistence(timeout: waitTimeout), scenario.rawValue)
        return app
    }

    private func terminate(_ app: XCUIApplication) {
        app.terminate()
    }

    private func statusTextElement(_ app: XCUIApplication) -> XCUIElement {
        FixtureLaunch.statusElement(app)
    }

    private func statusText(_ app: XCUIApplication) -> String {
        let element = statusTextElement(app)
        XCTAssertTrue(element.exists, "the status text must be on screen")
        return FixtureLaunch.readableText(element)
    }

    private func statusValue(_ app: XCUIApplication) -> String? {
        app.staticTexts["VPN status"].firstMatch.value as? String
    }

    /// The first element of any kind whose label or value contains the text.
    private func firstElement(
        withLabelContaining text: String,
        in app: XCUIApplication
    ) -> XCUIElement {
        let contains = NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", text, text)
        return app.descendants(matching: .any).matching(contains).firstMatch
    }

    private func handshakeLine(_ app: XCUIApplication) -> String {
        let line = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS 'Last handshake' OR value CONTAINS 'Last handshake'")
        ).firstMatch
        XCTAssertTrue(line.waitForExistence(timeout: waitTimeout), "the handshake line must be on screen")
        return FixtureLaunch.readableText(line)
    }
}
