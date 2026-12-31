#if os(macOS)
    import XCTest

    /// Mac-specific checks: the card arrangement around the 560 pt
    /// threshold and keyboard-only operation of the whole removal flow.
    final class MacWindowAndKeyboardUITests: XCTestCase {
        override func setUpWithError() throws {
            continueAfterFailure = false
        }

        private let waitTimeout: TimeInterval = FixtureLaunch.waitTimeout

        // MARK: - Window width

        @MainActor
        func testANarrowWindowStacksTheCards() {
            let app = sized(.ready, width: 500, height: 700)

            let connect = app.buttons["Connect"].firstMatch
            XCTAssertTrue(connect.waitForExistence(timeout: waitTimeout))
            let endpoint = FixtureLaunch.element(labeled: "Endpoint", in: app)
            XCTAssertTrue(endpoint.waitForExistence(timeout: waitTimeout))

            XCTAssertEqual(connect.frame.minX, endpoint.frame.minX, accuracy: 8, "stacked cards share the left edge")
            XCTAssertGreaterThan(endpoint.frame.minY, connect.frame.maxY, "the details card sits below the status card")
        }

        @MainActor
        func testAWideWindowPlacesTheCardsSideBySide() {
            let app = sized(.ready, width: 780, height: 520)

            let connect = app.buttons["Connect"].firstMatch
            XCTAssertTrue(connect.waitForExistence(timeout: waitTimeout))
            let endpoint = FixtureLaunch.element(labeled: "Endpoint", in: app)
            XCTAssertTrue(endpoint.waitForExistence(timeout: waitTimeout))

            XCTAssertGreaterThan(
                endpoint.frame.minX,
                connect.frame.maxX,
                "the details card sits beside the status card"
            )
        }

        /// Launches into the scenario with the pinned initial window size.
        @MainActor
        private func sized(_ scenario: FixtureScenario, width: Int, height: Int) -> XCUIApplication {
            FixtureLaunch.app(scenario, arguments: ["-UITestWindowSize", "\(width)x\(height)"])
        }

        // MARK: - Keyboard

        @MainActor
        func testTheFirstTabStopIsThePrimaryActionAndSpaceActivatesIt() throws {
            try skipUnlessEventsCanBePosted()
            let app = FixtureLaunch.app(.ready)

            app.typeKey(.tab, modifierFlags: [])
            app.typeKey(.space, modifierFlags: [])

            let connecting = app.buttons["Connecting…"].firstMatch
            if connecting.waitForExistence(timeout: waitTimeout) {
                return
            }
            // Space landed somewhere else: distinguish a wrong focus order
            // from the system hiding Tab cycling when Full Keyboard Access
            // is off, which no app can force.
            let preview = app.staticTexts["Add this tunnel?"].firstMatch
            if preview.exists {
                XCTFail("the first tab stop is Replace, not the primary action")
            } else {
                throw XCTSkip(
                    "Tab did not move focus to a control; Full Keyboard Access is likely off, "
                        + "and the system setting cannot be changed by a test"
                )
            }
        }

        @MainActor
        func testTheRemovalFlowConfirmsFromTheKeyboardAlone() throws {
            let app = try openConfirmationFromTheKeyboard(.ready)

            // Confirm is the next enabled control after Remove.
            app.typeKey(.tab, modifierFlags: [])
            app.typeKey(.space, modifierFlags: [])

            XCTAssertTrue(
                app.buttons["Add a tunnel"].firstMatch.waitForExistence(timeout: waitTimeout),
                "confirming removes the profile"
            )
            XCTAssertEqual(FixtureLaunch.statusElement(app).label, "No tunnel configured")
        }

        @MainActor
        func testTheRemovalFlowCancelsFromTheKeyboardAlone() throws {
            let app = try openConfirmationFromTheKeyboard(.ready)

            // Keep is the control after Confirm. Space landing on anything
            // else must fail the test: a preview or a pending start means
            // the focus order is wrong even though the assertions below
            // would still hold.
            app.typeKey(.tab, modifierFlags: [])
            app.typeKey(.tab, modifierFlags: [])
            app.typeKey(.space, modifierFlags: [])

            XCTAssertFalse(
                app.staticTexts["Add this tunnel?"].exists,
                "the space landed on Replace: the focus order is wrong"
            )
            XCTAssertFalse(
                app.buttons["Connecting…"].exists,
                "the space landed on Connect: the focus order is wrong"
            )

            XCTAssertTrue(
                app.buttons["Connect"].firstMatch.waitForExistence(timeout: waitTimeout),
                "cancelling returns to the settled dashboard"
            )
            XCTAssertFalse(app.buttons["Confirm removal"].exists, "the confirmation is gone")
            XCTAssertEqual(FixtureLaunch.statusElement(app).label, "Office", "keeping keeps the profile")
        }

        /// Walks three tab stops to Remove and activates it, asserting the
        /// sensible order along the way: Space on the third stop must open
        /// the in-place confirmation and nothing else.
        @MainActor
        private func openConfirmationFromTheKeyboard(_ scenario: FixtureScenario) throws -> XCUIApplication {
            try skipUnlessEventsCanBePosted()
            let app = FixtureLaunch.app(scenario)
            for _ in 0 ..< 3 {
                app.typeKey(.tab, modifierFlags: [])
            }
            app.typeKey(.space, modifierFlags: [])

            let confirm = app.buttons["Confirm removal"].firstMatch
            if confirm.waitForExistence(timeout: waitTimeout) {
                return app
            }
            let preview = app.staticTexts["Add this tunnel?"].firstMatch
            let connecting = app.buttons["Connecting…"].firstMatch
            if preview.exists {
                XCTFail("the third tab stop is Replace, not Remove")
            } else if connecting.exists {
                XCTFail("the third tab stop is Connect, not Remove")
            } else {
                throw XCTSkip(
                    "Tab did not reach the profile controls; Full Keyboard Access is likely off, "
                        + "and the system setting cannot be changed by a test"
                )
            }
            return app
        }
    }
#endif
