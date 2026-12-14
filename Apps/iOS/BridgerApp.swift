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
            BridgerRootView(model: model)
        }
    }
}
