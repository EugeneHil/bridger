import SwiftUI

@main
struct BridgerApp: App {
    @State private var model = AppGraph.makeModel()

    var body: some Scene {
        WindowGroup("Bridger") {
            BridgerRootView(model: model)
        }
    }
}
