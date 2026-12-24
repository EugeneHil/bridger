import XCTest

/// Drives the dashboard through the app's Debug fixture mode: each launch
/// argument selects a deterministic scenario over in-memory fakes, so no
/// signed tunnel is needed. A simulator run closes no device checkbox.
///
/// XCTest discovers synchronous tests. Keep UI access on the main actor
/// and evaluate element properties before passing them to assertions.
final class BridgerUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    // MARK: - Launch scenarios

    @MainActor
    func testEmptyOffersTheImportActionWithoutProfileEdits() {
        let app = launch(.empty)

        let addButtonLabel = app.buttons["Add a tunnel"].firstMatch.label
        XCTAssertEqual(addButtonLabel, "Add a tunnel")
        let status = statusText(app)
        XCTAssertEqual(status, "No tunnel configured")
        let replaceExists = app.buttons["Replace…"].exists
        XCTAssertFalse(replaceExists, "nothing to replace yet")
        let removeExists = app.buttons["Remove…"].exists
        XCTAssertFalse(removeExists, "nothing to remove yet")
    }

    @MainActor
    func testReadyShowsConnectWithTheProfileEdits() {
        let app = launch(.ready)

        let connectLabel = app.buttons["Connect"].firstMatch.label
        XCTAssertEqual(connectLabel, "Connect")
        let status = statusText(app)
        XCTAssertEqual(status, "Office")
        let replaceExists = app.buttons["Replace…"].exists
        XCTAssertTrue(replaceExists)
        let removeExists = app.buttons["Remove…"].exists
        XCTAssertTrue(removeExists)
    }

    @MainActor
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
        let connectingAppeared = connecting.waitForExistence(timeout: waitTimeout)
        XCTAssertTrue(connectingAppeared)
        let connectingEnabled = connecting.isEnabled
        XCTAssertFalse(connectingEnabled, "a pending action suppresses duplicate requests")
        let replaceExists = app.buttons["Replace…"].exists
        XCTAssertFalse(replaceExists, "a connecting tunnel cannot be edited")
    }

    @MainActor
    func testConnectedShowsTheBadgeTheHandshakeAndTheDisconnectAction() {
        let app = launch(.connectedRecent)

        let disconnectAppeared = app.buttons["Disconnect"].waitForExistence(timeout: waitTimeout)
        XCTAssertTrue(disconnectAppeared)
        let badge = statusValue(app)
        XCTAssertEqual(badge, "On", "the badge must read ON while connected")
        let handshake = handshakeLine(app)
        XCTAssertEqual(handshake, "Last handshake 0 min ago")
        let replaceExists = app.buttons["Replace…"].exists
        XCTAssertFalse(replaceExists, "a connected tunnel cannot be edited")
    }

    @MainActor
    func testAStaleHandshakeSaysSo() {
        let app = launch(.connectedStale)

        let disconnectAppeared = app.buttons["Disconnect"].waitForExistence(timeout: waitTimeout)
        XCTAssertTrue(disconnectAppeared)
        let handshake = handshakeLine(app)
        XCTAssertTrue(handshake.contains("stale"), "an old handshake must read as stale")
    }

    @MainActor
    func testADeniedPermissionExplainsAndOffersARetry() throws {
        #if os(macOS)
            try skipUnlessEventsCanBePosted()
        #endif
        let app = launch(.denied)

        app.buttons["Connect"].firstMatch.tap()
        let failure = app.staticTexts["Tunnel failure"].firstMatch
        let failureAppeared = failure.waitForExistence(timeout: waitTimeout)
        XCTAssertTrue(failureAppeared)
        let failureValue = failure.value as? String
        XCTAssertEqual(failureValue, "The system denied the VPN permission. Try again.")
        let connectExists = app.buttons["Connect"].firstMatch.exists
        XCTAssertTrue(connectExists, "a denied attempt restores a usable action")
    }

    // MARK: - Flows

    @MainActor
    func testTheImportPreviewCancelsWithoutSaving() throws {
        #if os(macOS)
            try skipUnlessEventsCanBePosted()
        #endif
        let app = launch(.empty)

        app.buttons["Add a tunnel"].firstMatch.tap()
        let nameField = app.textFields["Tunnel name"]
        let nameAppeared = nameField.waitForExistence(timeout: waitTimeout)
        XCTAssertTrue(nameAppeared)
        let nameValue = nameField.value as? String
        XCTAssertEqual(nameValue, "office")
        let previewExists = app.staticTexts["Add this tunnel?"].exists
        XCTAssertTrue(previewExists)

        app.buttons["Cancel"].firstMatch.tap()
        let nameDiscarded = nameField.exists
        XCTAssertFalse(nameDiscarded, "cancel discards the preview")
        let status = statusText(app)
        XCTAssertEqual(status, "No tunnel configured", "nothing was saved")
    }

    @MainActor
    func testRemovalConfirmsInPlaceAndEmptiesTheDashboard() throws {
        #if os(macOS)
            try skipUnlessEventsCanBePosted()
        #endif
        let app = launch(.ready)

        let remove = app.buttons["Remove…"].firstMatch
        let removeAppeared = remove.waitForExistence(timeout: waitTimeout)
        XCTAssertTrue(removeAppeared)
        // A coordinate tap: the accessibility tap path can deliver twice.
        remove.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()

        // The confirmation replaces the profile buttons in place.
        let confirm = app.buttons["Confirm removal"].firstMatch
        let confirmAppeared = confirm.waitForExistence(timeout: waitTimeout)
        XCTAssertTrue(confirmAppeared, "removal must ask for confirmation")

        app.buttons["Keep"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let status = statusText(app)
        XCTAssertEqual(status, "Office", "keeping keeps the profile")

        let removeReturned = app.buttons["Remove…"].firstMatch.waitForExistence(timeout: waitTimeout)
        XCTAssertTrue(removeReturned)
        app.buttons["Remove…"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let confirmButton = app.buttons["Confirm removal"].firstMatch
        let confirmReturned = confirmButton.waitForExistence(timeout: waitTimeout)
        XCTAssertTrue(confirmReturned)
        confirmButton.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let addAppeared = app.buttons["Add a tunnel"].waitForExistence(timeout: waitTimeout)
        XCTAssertTrue(addAppeared)
        let emptyStatus = statusText(app)
        XCTAssertEqual(emptyStatus, "No tunnel configured")
    }

    // MARK: - Accessibility

    @MainActor
    func testLabelsAndValuesExposeTheState() {
        let app = launch(.connectedRecent)

        let badge = statusValue(app)
        XCTAssertEqual(badge, "On")
        let endpoint = firstElement(withLabelContaining: "203.0.113.7:51820", in: app)
        let endpointExists = endpoint.exists
        XCTAssertTrue(endpointExists, "the detail rows must expose their values")
        // An empty-string value counts as absent: macOS exposes the row's
        // value as "" and carries the content in the label.
        let valueText = endpoint.value as? String ?? ""
        let reading = valueText.isEmpty ? endpoint.label : valueText
        XCTAssertTrue(reading.contains("203.0.113.7:51820"), "the endpoint value must be readable")
        // iOS carries the title in the label, macOS in the combined value.
        let hasTitle = endpoint.label.contains("Endpoint") || reading.contains("Endpoint")
        XCTAssertTrue(
            hasTitle,
            "the row must expose its title"
        )
        let badgeElement = app.staticTexts["VPN status"]
        XCTAssertNotNil(badgeElement, "the badge must expose the VPN status label")
    }

    @MainActor
    func testEveryControlMeetsTheMinimumHitArea() throws {
        #if os(macOS)
            try skipUnlessEventsCanBePosted()
        #endif
        let app = launch(.ready)

        for title in ["Connect", "Replace…", "Remove…"] {
            let button = app.buttons[title].firstMatch
            let appeared = button.waitForExistence(timeout: waitTimeout)
            XCTAssertTrue(appeared, title)
            let height = button.frame.height
            XCTAssertGreaterThanOrEqual(
                height, 44,
                "\(title) must offer at least a 44 pt hit area"
            )
        }

        // The removal confirmation swaps in two more controls in place.
        app.buttons["Remove…"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        for title in ["Confirm removal", "Keep"] {
            let button = app.buttons[title].firstMatch
            let appeared = button.waitForExistence(timeout: waitTimeout)
            XCTAssertTrue(appeared, title)
            let height = button.frame.height
            XCTAssertGreaterThanOrEqual(
                height, 44,
                "\(title) must offer at least a 44 pt hit area"
            )
        }
    }

    @MainActor
    func testTheDisconnectActionMeetsTheMinimumHitArea() {
        let app = launch(.connectedRecent)

        let disconnect = app.buttons["Disconnect"].firstMatch
        let disconnectAppeared = disconnect.waitForExistence(timeout: waitTimeout)
        XCTAssertTrue(disconnectAppeared)
        let height = disconnect.frame.height
        XCTAssertGreaterThanOrEqual(
            height, 44,
            "Disconnect must offer at least a 44 pt hit area"
        )
    }

    @MainActor
    func testEveryInteractiveControlExposesALabel() {
        for scenario in [FixtureScenario.empty, .ready, .connectedRecent, .denied] {
            let app = FixtureLaunch.app(scenario)
            for button in app.buttons.allElementsBoundByIndex {
                // The synthesized window chrome has no label by design and
                // is not an app control.
                if button.identifier.hasPrefix("_XCUI:") {
                    continue
                }
                let hasEmptyLabel = button.label.isEmpty
                XCTAssertFalse(
                    hasEmptyLabel,
                    "\(scenario.rawValue): the control \(button.description) must expose a label"
                )
            }
        }
    }

    // Dynamic Type is an iPhone check: the Mac utility window does not
    // scale through the content-size category.
    #if os(iOS)
        @MainActor
        func testAccessibilityContentSizeGrowsTheTextAndKeepsTheActionHittable() {
            let regular = launch(.ready)
            let regularHeight = statusTextElement(regular).frame.height
            terminate(regular)

            let accessible = launch(.ready, contentSize: "UICTContentSizeCategoryAccessibilityXXXL")
            let scaled = statusTextElement(accessible)
            let scaledAppeared = scaled.waitForExistence(timeout: waitTimeout)
            XCTAssertTrue(scaledAppeared)
            let scaledHeight = scaled.frame.height
            XCTAssertGreaterThan(scaledHeight, regularHeight, "the text must grow at accessibility sizes")
            let connectHittable = accessible.buttons["Connect"].firstMatch.isHittable
            XCTAssertTrue(
                connectHittable,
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

    @MainActor
    private func launch(_ scenario: Scenario, contentSize: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-UITestScenario", scenario.rawValue]
        if let contentSize {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", contentSize]
        }
        app.launch()
        // The dashboard has rendered once its status text exists.
        let statusAppeared = statusTextElement(app).waitForExistence(timeout: waitTimeout)
        XCTAssertTrue(statusAppeared, scenario.rawValue)
        return app
    }

    @MainActor
    private func terminate(_ app: XCUIApplication) {
        app.terminate()
    }

    @MainActor
    private func statusTextElement(_ app: XCUIApplication) -> XCUIElement {
        FixtureLaunch.statusElement(app)
    }

    @MainActor
    private func statusText(_ app: XCUIApplication) -> String {
        let element = statusTextElement(app)
        let exists = element.exists
        XCTAssertTrue(exists, "the status text must be on screen")
        return FixtureLaunch.readableText(element)
    }

    @MainActor
    private func statusValue(_ app: XCUIApplication) -> String? {
        app.staticTexts["VPN status"].firstMatch.value as? String
    }

    /// The first element of any kind whose label or value contains the text.
    @MainActor
    private func firstElement(
        withLabelContaining text: String,
        in app: XCUIApplication
    ) -> XCUIElement {
        let contains = NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", text, text)
        return app.descendants(matching: .any).matching(contains).firstMatch
    }

    @MainActor
    private func handshakeLine(_ app: XCUIApplication) -> String {
        let line = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS 'Last handshake' OR value CONTAINS 'Last handshake'")
        ).firstMatch
        let appeared = line.waitForExistence(timeout: waitTimeout)
        XCTAssertTrue(appeared, "the handshake line must be on screen")
        return FixtureLaunch.readableText(line)
    }
}
