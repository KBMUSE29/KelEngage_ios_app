#if os(iOS)
import BackgroundTasks
import EventKit
import Foundation
import UIKit
import WidgetKit

/// Brings everything up to date in the right order: the lists, what Kel Engage asked this phone to add, the calendar
/// copy, the reminders and the notifications. Runs when the app opens, when Calendar or Reminders change, after a
/// change in Settings, and now and then in the background.
final class AppSync {
    static let taskID = "com.lucidape.kelengage.refresh"

    private let upload: UploadStore, today: TodayStore, calendar: AppleCalendarStore, notifications: NotificationScheduler
    private var isRunning = false, runAgain = false
    private var changeTask: Task<Void, Never>?
    private var observer: Task<Void, Never>?
    private var watchTask: Task<Void, Never>?

    init(upload: UploadStore, today: TodayStore, calendar: AppleCalendarStore, notifications: NotificationScheduler) {
        self.upload = upload
        self.today = today
        self.calendar = calendar
        self.notifications = notifications
    }

    /// Follows changes made in the Calendar and Reminders apps. Safe to call more than once.
    func start() {
        guard observer == nil else { return }
        AppServices.storeCopy.onChange = { [weak self] in self?.listsChanged() }
        WatchLink.shared.onReady = { [weak self] in self?.sendToWatch() }
        WatchLink.shared.onFinish = { [weak self] in self?.logIntervals() }
        WatchLink.shared.onVoice = { [weak self] in self?.hearSets() }
        IntervalBook.shared.onChange = { [weak self] in self?.listsChanged() }
        observer = Task { [weak self] in
            for await _ in NotificationCenter.default.notifications(named: .EKEventStoreChanged).map({ $0.name }) { self?.changed() }
        }
    }

    /// Something was saved or arrived: the watch gets it a second later, not only when the app next opens.
    private func listsChanged() {
        watchTask?.cancel()
        watchTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.sendToWatch()
            self?.writeTodayWidget()
        }
    }

    /// What the Today widget shows: the Now card's pick, then the next one.
    func writeTodayWidget() {
        let copy = AppServices.storeCopy
        guard upload.usesDeviceToken, !copy.notAllowed else { if TodayWidgetState.clear() { WidgetCenter.shared.reloadTimelines(ofKind: TodayWidgetState.widgetKind) }; return }
        guard copy.isComplete, let now = copy.now(busy: calendar.busyToday()), let lists = copy.ask("actions", as: ActionsLists.self) else { return }
        let byID = Dictionary((lists.next_five + lists.all_todos).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }), day = ISO8601.localDay()
        let ids = [now.pick?.id].compactMap { $0 } + now.order.filter { $0 != now.pick?.id }
        let items = ids.prefix(2).compactMap { byID[$0] }.map { item in
            TodayWidgetState.Item(id: item.id, title: item.title, detail: [item.due.map { $0 < day ? "Past due" : $0 == day ? "Due today" : "Due \(DayText.short($0) ?? $0)" } ?? item.project, item.minutes.map(DayText.minutes)].compactMap { $0 }.joined(separator: " · "))
        }
        let left = today.calories(live: copy.ask("today", as: StoreToday.self)?.calories).left
        if TodayWidgetState(day: day, items: items, caloriesLeft: left.map { Int($0.rounded()) }).save() { WidgetCenter.shared.reloadTimelines(ofKind: TodayWidgetState.widgetKind) }
    }

    private func logIntervals() {
        awake {
            await AppServices.storeCopy.refresh()
            await self.saveIntervals()
        }
    }

    private func hearSets() { awake { await VoiceBook.shared.hear() } }

    /// In the background too: iOS gives half a minute.
    private func awake(_ work: @escaping () async -> Void) {
        var task = UIBackgroundTaskIdentifier.invalid
        func end() { UIApplication.shared.endBackgroundTask(task); task = .invalid }
        task = UIApplication.shared.beginBackgroundTask { end() }
        Task {
            await work()
            end()
        }
    }

    private func saveIntervals() async {
        await IntervalBook.shared.log { try await AppServices.storeCopy.save($0) }
    }

    private func sendToWatch() {
        WatchLink.shared.send(snapshot: lists, inbox: today.inbox, host: upload.companion?.baseURL.host())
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
            await saveIntervals()
            hearSets()
            await AppServices.dailyCalories.sync(health: AppServices.healthStore, copy: AppServices.storeCopy)
            sendToWatch()
            if !FocusTimer.shared.unsaved.isEmpty { await FocusTimer.shared.flush { try await AppServices.storeCopy.save($0) } }
        }
        writeTodayWidget()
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
            calendar.syncReminders(snapshot: lists, isCheckedOff: today.isCheckedOff) { [weak self] id, title in self?.checkOff(id, title) }
        } while runAgain
    }

    func syncNotifications() async {
        let dates = notifications.settings.importantDates ? calendar.importantDates(calendarID: notifications.settings.importantCalendarID) : []
        await notifications.reschedule(snapshot: lists, isCheckedOff: today.isCheckedOff, calendarDates: dates)
    }

    /// The lists: built from the shared store when this phone may read it (current without Engage web open), else the
    /// copy Engage web sends while it's open.
    private var lists: Snapshot? {
        let copy = AppServices.storeCopy
        if upload.usesDeviceToken, copy.isComplete, !copy.notAllowed,
           // Dated when this copy was read, not now: the watch reads the store too, and must not get older lists as newer ones.
           let snap = try? Rules.shared.derive("snapshot", state: copy.state(), revision: copy.revision, today: ISO8601.localDay(),
                                               arg: copy.updatedAt.map(StoreCopy.isoTime), as: Snapshot.self) {
            return snap
        }
        return today.snapshot
    }

    /// A to-do completed in Reminders: saved to the store after the switch, else (or offline) through the inbox.
    private func checkOff(_ id: String, _ title: String) {
        let copy = AppServices.storeCopy
        guard copy.isSwitched, copy.commit != nil else { today.enqueue(.checkOff(taskID: id, title: title)); return }
        Task {
            do { try await copy.save(.checkOff(id)) } catch StoreCopy.SaveError.refused {
                // Kept in Waiting to Send, with the reason.
            } catch { today.enqueue(.checkOff(taskID: id, title: title)) }
        }
    }

    /// Asks iOS for a background run in an hour or more; iOS picks the moment.
    func scheduleBackgroundRun() {
        let request = BGAppRefreshTaskRequest(identifier: Self.taskID)
        request.earliestBeginDate = .now.addingTimeInterval(3600)
        Task { try? await BGTaskScheduler.shared.submitTaskRequest(request) }
    }
}
#endif
