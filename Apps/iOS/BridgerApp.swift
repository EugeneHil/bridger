import SwiftUI

@main
struct BridgerApp: App {
    @State private var model = BridgerApp.makeModel()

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
        WindowGroup("Bridger") {
            #if DEBUG
                pinnedAppearance
            #else
                BridgerRootView(model: model)
            #endif
        }
    }

    #if DEBUG
        /// A UI test may pin the preferred color scheme: an iOS UI test
        /// runner cannot switch the simulator appearance, and
        /// `preferredColorScheme` drives the system adaptive colors the way
        /// the real appearance does.
        @ViewBuilder
        private var pinnedAppearance: some View {
            if let scheme = BridgerApp.schemeIfRequested() {
                BridgerRootView(model: model)
                    .preferredColorScheme(scheme)
            } else {
                BridgerRootView(model: model)
            }
        }

        private static func schemeIfRequested() -> ColorScheme? {
            guard let name = UITestFixtures.appearanceIfRequested() else { return nil }
            precondition(name == "dark" || name == "light", "unknown UITestAppearance \(name)")
            return name == "dark" ? .dark : .light
        }
    #endif
}
