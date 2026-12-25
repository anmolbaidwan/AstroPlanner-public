import SwiftUI

@main
struct AstroPlannerTVApp: App {
    @State private var locationStore = TVLocationStore()
    @State private var viewModel = MissionControlViewModel()

    var body: some Scene {
        WindowGroup {
            ContentView(locationStore: locationStore, viewModel: viewModel)
        }
    }
}
