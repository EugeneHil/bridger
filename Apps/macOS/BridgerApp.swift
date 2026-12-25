import SwiftUI

#if DEBUG
    /// Pins the fixture appearance when the application finishes launching:
    /// after process setup, before the user interacts. AppKit-level, so the
    /// whole application renders the way the system appearance would.
    /// (`preferredColorScheme` applied to a `WindowGroup`'s content on
    /// macOS suppresses the window entirely, and touching AppKit before the
    /// launch sequence does the same.)
    private final class FixtureAppDelegate: NSObject, NSApplicationDelegate {
        func applicationDidFinishLaunching(_: Notification) {
            FixtureAppearancePinner.applyIfRequested()
        }
    }
#endif

@main
struct BridgerApp: App {
    @State private var model = BridgerApp.makeModel()

    #if DEBUG
        @NSApplicationDelegateAdaptor private var appDelegate: FixtureAppDelegate
    #endif

    /// The UI test fixtures replace the graph in Debug builds only.
    private static func makeModel() -> AppModel {
        #if DEBUG
            if let fixture = UITestFixtures.modelIfRequested() {
                return fixture
            }
        #endif
        return AppGraph.makeModel()
    }

    var body: some Scene {
        #if DEBUG
            WindowGroup("Bridger") {
                windowContent
            }
        #else
            WindowGroup("Bridger") {
                BridgerRootView(model: model)
            }
        #endif
    }

    #if DEBUG
        /// A UI test may pin the initial window size, so the narrow and wide
        /// card layouts can be exercised deterministically. The fixed frame
        /// wraps the window; no launch argument leaves the layout free.
        @ViewBuilder
        private var windowContent: some View {
            if let size = UITestFixtures.windowSizeIfRequested() {
                BridgerRootView(model: model)
                    .frame(width: size.width, height: size.height)
            } else {
                BridgerRootView(model: model)
            }
        }
    #endif
}
