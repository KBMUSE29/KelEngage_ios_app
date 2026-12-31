import SwiftUI

/// The app's stores, shared by the UI and by background launches (which may have no UI at all).
enum AppServices {
    static let healthStore = HealthStore()
    static let uploadStore = UploadStore()
    static let routeStore = RouteStore()
    static let todayStore = TodayStore { uploadStore.companion }
    /// The shared store (IPHONE_PLAN §9.7): read, and saved to after the switch (S-4). Only a paired device token can open it.
    static let storeCopy: StoreCopy = {
        let copy = StoreCopy(isOn: { uploadStore.usesDeviceToken && uploadStore.companion != nil }) { since in
            guard let api = uploadStore.companion else { throw CompanionAPI.StoreError.notAllowed }
            return try await api.storeChanges(since: since)
        }
        // Used only once the web app marks the switch (S-4); StoreCopy.save checks.
        copy.commit = { cid, schema, ops in
            guard let api = uploadStore.companion, uploadStore.usesDeviceToken else { throw CompanionAPI.StoreError.notAllowed }
            return try await api.storeCommit(cid: cid, schema: schema, ops: ops)
        }
        return copy
    }()
    #if os(iOS)
    static let calendarStore = AppleCalendarStore()
    static let dailyCalories = DailyCalories()
    static let notifications = NotificationScheduler()
    static let sync = AppSync(upload: uploadStore, today: todayStore, calendar: calendarStore, notifications: notifications)
    #endif

    /// Watches for new runs (and their routes) and uploads them. Safe to call more than once.
    static func startAutoSync() {
        healthStore.observeWorkouts {
            await uploadStore.autoSync(healthStore: healthStore)
        }
        #if os(iOS)
        healthStore.observeActiveCalories { await dailyCalories.sync(health: healthStore, copy: storeCopy, soon: true) }
        #endif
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

    /// Kel Engage's own notifications also show while the app is open; the run guide's don't (it sends the Watch its cues itself).
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        notification.request.identifier.hasPrefix(NoticePlan.idPrefix) ? [.banner, .list, .sound] : []
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard response.notification.request.identifier.hasPrefix(NoticePlan.idPrefix) else { return }
        if let place = NoticePlan.place(response.notification.request.identifier) { AppRouter.shared.place = place }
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
