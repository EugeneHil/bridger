import XCTest
#if os(macOS)
    import ApplicationServices
#endif

/// The scenario names shared with the app's Debug fixture mode. The raw
/// values are the launch-argument contract; keep them in sync with
/// `UITestFixtures.Scenario` in the hosts.
enum FixtureScenario: String {
    case empty
    case ready
    case connecting
    case connectedRecent = "connected-recent"
    case connectedStale = "connected-stale"
    case denied
}

/// Launches the host app into a deterministic fixture scenario over
/// in-memory fakes, so no signed tunnel is needed.
enum FixtureLaunch {
    static let waitTimeout: TimeInterval = 10

    @discardableResult
    static func app(
        _ scenario: FixtureScenario,
        arguments: [String] = []
    ) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-UITestScenario", scenario.rawValue] + arguments
        app.launch()
        // The dashboard has rendered once its status text exists.
        XCTAssertTrue(statusElement(app).waitForExistence(timeout: waitTimeout), scenario.rawValue)
        return app
    }

    /// The status text that proves the dashboard rendered. macOS SwiftUI
    /// exposes plain text through `value`, so the match reads both.
    static func statusElement(_ app: XCUIApplication) -> XCUIElement {
        let query = NSPredicate(
            format: "label == 'No tunnel configured' OR value == 'No tunnel configured'"
        )
        let empty = app.staticTexts.matching(query).firstMatch
        if empty.exists {
            return empty
        }
        let seeded = NSPredicate(format: "label == 'Office' OR value == 'Office'")
        return app.staticTexts.matching(seeded).firstMatch
    }

    /// The text a viewer reads from the element: the label when present,
    /// otherwise the value, which is where macOS SwiftUI puts plain text.
    static func readableText(_ element: XCUIElement) -> String {
        let label = element.label
        if !label.isEmpty {
            return label
        }
        return element.value as? String ?? ""
    }

    /// The first element of any kind whose label or value contains the text.
    static func element(labeled text: String, in app: XCUIApplication) -> XCUIElement {
        let contains = NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", text, text)
        return app.descendants(matching: .any).matching(contains).firstMatch
    }

    /// The primary action button for the scenario, whatever its title. The
    /// pending titles belong to the same button while a request is in
    /// flight.
    static func primaryAction(in app: XCUIApplication) -> XCUIElement {
        let title =
            NSPredicate(format: "label IN {'Add a tunnel', 'Connect', 'Disconnect', 'Connecting…', 'Disconnecting…'}")
        return app.buttons.matching(title).firstMatch
    }
}

/// Switches the appearance the host renders in. iOS cannot switch a
/// simulator appearance from inside a UI test runner (`Process` is
/// unavailable there), so the iOS host honors a Debug-only launch
/// argument that pins the environment color scheme; the macOS host takes
/// the real system appearance argument.
enum FixtureAppearance {
    /// The launch arguments that render the host in one appearance.
    static func arguments(_ appearance: String) -> [String] {
        #if os(iOS)
            ["-UITestAppearance", appearance]
        #else
            ["-AppleInterfaceStyle", appearance]
        #endif
    }
}

/// Attaches a named screenshot for review in the result bundle.
extension XCTestCase {
    func attachScreenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    #if os(macOS)
        /// Whether this runner holds the system Accessibility permission:
        /// without it the runner can read the hierarchy but cannot post
        /// clicks or keystrokes, and no unattended run can grant it. The
        /// interaction tests skip instead of failing misleadingly; a run
        /// with the permission exercises them.
        func skipUnlessEventsCanBePosted() throws {
            guard AXIsProcessTrusted() else {
                throw XCTSkip(
                    "the runner lacks the Accessibility permission and cannot post events; "
                        + "grant it to exercise the interaction tests"
                )
            }
        }
    #endif
}
