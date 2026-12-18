import SwiftUI

/// The app's two stores, shared by the UI and by background launches (which may have no UI at all).
enum AppServices {
    static let healthStore = HealthStore()
    static let uploadStore = UploadStore()
    static let routeStore = RouteStore()

    /// Watches for new runs (and their routes) and uploads them. Safe to call more than once.
    static func startAutoSync() {
        healthStore.observeWorkouts {
            await uploadStore.autoSync(healthStore: healthStore)
        }
    }
}

#if os(iOS)
import UIKit

final class AppDelegate: NSObject, UIApplicationDelegate {
    /// HealthKit delivers background updates to observer queries that exist right after launch,
    /// so the observer is registered here rather than when a view appears.
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        AppServices.startAutoSync()
        return true
    }
}
#endif

@main struct MyApp: App {
    #if os(iOS)
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    #endif

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(AppServices.healthStore)
                .environment(AppServices.uploadStore)
                .environment(AppServices.routeStore)
        }
    }
}
