#if os(iOS)
import BackgroundTasks
import EventKit
import Foundation

/// Brings everything up to date in the right order: the lists, what Kel Engage asked this phone to add, the calendar
/// copy, the reminders and the notifications. Runs when the app opens, when Calendar or Reminders change, after a
/// change in Settings, and now and then in the background.
final class AppSync {
    static let taskID = "com.lucidape.kelengage.refresh"
    /// The Kel Engage web app; what a tapped notification opens.
    static let webApp = URL(string: "https://claude.ai/artifact/DViwNjvjEJbyGd46UHe64y")!

    private let upload: UploadStore, today: TodayStore, calendar: AppleCalendarStore, notifications: NotificationScheduler
    private var isRunning = false, runAgain = false
    private var changeTask: Task<Void, Never>?
    private var observer: Task<Void, Never>?

    init(upload: UploadStore, today: TodayStore, calendar: AppleCalendarStore, notifications: NotificationScheduler) {
        self.upload = upload
        self.today = today
        self.calendar = calendar
        self.notifications = notifications
    }

    /// Follows changes made in the Calendar and Reminders apps. Safe to call more than once.
    func start() {
        guard observer == nil else { return }
        observer = Task { [weak self] in
            for await _ in NotificationCenter.default.notifications(named: .EKEventStoreChanged).map({ $0.name }) { self?.changed() }
        }
    }

    /// Many changes come in bursts (an iCloud sync), so this waits for them to settle.
    func changed() {
        changeTask?.cancel()
        changeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            await self?.run(refreshingLists: false)
        }
    }

    /// The three parts don't hold each other up: the lists always load, and iOS being slow to answer about
    /// notifications doesn't stop the calendar.
    func run(refreshingLists: Bool = true) async {
        if refreshingLists {
            await today.refresh()
            await AppServices.storeCopy.refresh()
            WatchLink.shared.send(snapshot: today.snapshot, inbox: today.inbox, host: upload.companion?.baseURL.host())
        }
        await syncApple()
        await syncNotifications()
        await SoulCardSync.refresh(api: upload.companion, usesDeviceToken: upload.usesDeviceToken)
        await syncRoutes()
    }

    func syncRoutes() async {
        if let api = upload.companion { await AppServices.routeStore.sync(with: api) }
    }

    private func syncApple() async {
        guard !isRunning else { runAgain = true; return }
        isRunning = true
        defer { isRunning = false }
        repeat {
            runAgain = false
            if let api = upload.companion {
                let failures = await calendar.carryOutRequests(from: api)
                if !failures.isEmpty { Task { await notifications.tellAboutFailures(failures) } }
                await calendar.shareCalendar(with: api)
            }
            calendar.syncReminders(snapshot: today.snapshot, isCheckedOff: today.isCheckedOff) { today.enqueue(.checkOff(taskID: $0, title: $1)) }
        } while runAgain
    }

    private func syncNotifications() async {
        let dates = notifications.settings.importantDates ? calendar.importantDates(calendarID: notifications.settings.importantCalendarID) : []
        await notifications.reschedule(snapshot: today.snapshot, isCheckedOff: today.isCheckedOff, calendarDates: dates)
    }

    /// Asks iOS for a background run in an hour or more; iOS picks the moment.
    func scheduleBackgroundRun() {
        let request = BGAppRefreshTaskRequest(identifier: Self.taskID)
        request.earliestBeginDate = .now.addingTimeInterval(3600)
        Task { try? await BGTaskScheduler.shared.submitTaskRequest(request) }
    }
}
#endif
