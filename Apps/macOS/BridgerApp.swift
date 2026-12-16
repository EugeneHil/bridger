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
