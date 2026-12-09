import SwiftUI

@main struct MyApp: App {
    @State private var healthStore = HealthStore()
    @State private var uploadStore = UploadStore()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(healthStore)
                .environment(uploadStore)
        }
    }
}
