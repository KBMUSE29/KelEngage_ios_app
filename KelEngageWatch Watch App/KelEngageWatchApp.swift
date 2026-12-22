import SwiftUI

@main
struct KelEngageWatchApp: App {
    @State private var store: WatchStore

    init() {
        let store = WatchStore()
        _store = State(initialValue: store)
        PhoneLink.shared.start(store: store)
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(store)
        }
        // Run guide cues from the phone, drawn as a big symbol (RunCueNotification.swift).
        WKNotificationScene(controller: RunCueController.self, category: RunCue.category)
        // The phone's lists can arrive with the app closed (a complication update wakes it).
        .backgroundTask(.watchConnectivity) {
            await PhoneLink.shared.settle()
        }
    }
}
