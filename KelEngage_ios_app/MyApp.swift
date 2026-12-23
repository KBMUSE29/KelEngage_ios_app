import SwiftUI

/// The app's stores, shared by the UI and by background launches (which may have no UI at all).
enum AppServices {
    static let healthStore = HealthStore()
    static let uploadStore = UploadStore()
    static let routeStore = RouteStore()
    static let todayStore = TodayStore { uploadStore.companion }
    /// The shared store, read only until S-4 (IPHONE_PLAN §9.7). Only a paired device token can open it.
    static let storeCopy = StoreCopy(isOn: { uploadStore.usesDeviceToken && uploadStore.companion != nil }) { since in
        guard let api = uploadStore.companion else { throw CompanionAPI.StoreError.notAllowed }
        return try await api.storeChanges(since: since)
    }
    #if os(iOS)
    static let calendarStore = AppleCalendarStore()
    static let notifications = NotificationScheduler()
    static let sync = AppSync(upload: uploadStore, today: todayStore, calendar: calendarStore, notifications: notifications)
    #endif

    /// Watches for new runs (and their routes) and uploads them. Safe to call more than once.
    static func startAutoSync() {
        healthStore.observeWorkouts {
            await uploadStore.autoSync(healthStore: healthStore)
        }
    }
}

#if os(iOS)
import UIKit
import UserNotifications

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    /// HealthKit delivers background updates to observer queries that exist right after launch,
    /// so the observer is registered here rather than when a view appears.
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        AppServices.startAutoSync()
        AppServices.sync.start()
        WatchLink.shared.start()
        AppServices.routeStore.onChange = { Task { await AppServices.sync.syncRoutes() } }
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    /// Kel Engage's own notifications also show while the app is open; the run guide's don't (it taps the wrist instead).
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        notification.request.identifier.hasPrefix(NoticePlan.idPrefix) ? [.banner, .list, .sound] : []
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard response.notification.request.identifier.hasPrefix(NoticePlan.idPrefix) else { return }
        await UIApplication.shared.open(AppSync.webApp)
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
                .environment(AppServices.todayStore)
                .environment(AppServices.storeCopy)
                #if os(iOS)
                .environment(AppServices.calendarStore)
                .environment(AppServices.notifications)
                #endif
        }
        #if os(iOS)
        .backgroundTask(.appRefresh(AppSync.taskID)) {
            await AppServices.sync.scheduleBackgroundRun()
            await AppServices.sync.run()
        }
        #endif
    }
}
