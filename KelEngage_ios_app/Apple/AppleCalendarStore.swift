#if os(iOS)
import EventKit
import Foundation
import Observation

/// Apple Calendar and Reminders (F-008). Each part is off until Kel turns it on in Settings, which is when iOS asks.
/// - Calendar: sends a copy of the chosen calendars for Kel Engage's week, and adds the events it asks for.
/// - Reminders: keeps the Kel Engage list per `ReminderPlan`, and passes completed to-dos back.
@Observable
final class AppleCalendarStore {
    var sharesCalendar: Bool { didSet { defaults.set(sharesCalendar, forKey: "appleCalendarShared") } }
    var usesReminders: Bool { didSet { defaults.set(usesReminders, forKey: "appleRemindersOn") } }
    /// The calendars Kel picked. Empty = the phone's default calendar only, so no other calendar is ever sent unasked.
    var calendarIDs: Set<String> { didSet { defaults.set(calendarIDs.sorted(), forKey: "appleCalendarIDs") } }
    /// The Reminders list; nil = one named "Kel Engage", made when first needed.
    var reminderListID: String? { didSet { defaults.set(reminderListID, forKey: "appleReminderListID") } }

    private(set) var lastShared: Date? { didSet { defaults.set(lastShared, forKey: "appleCalendarSharedAt") } }
    /// What went wrong last time, shown in Settings.
    private(set) var calendarProblem: String?
    private(set) var reminderProblem: String?

    /// One store for everything: EventKit objects can't be mixed between stores.
    @ObservationIgnored let store = EKEventStore()
    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private var links: [ReminderPlan.Link] { didSet { Files.write(links, to: Self.linksFile) } }
    /// Requests already carried out, so one whose ack got lost isn't added twice.
    @ObservationIgnored private var handled: [String] { didSet { defaults.set(Array(handled.suffix(300)), forKey: "appleHandledRequests") } }
    @ObservationIgnored private var lastSent: Data?

    static let listName = "Kel Engage"
    private static let linksFile = "reminder-links.json"
    private static let reminderMinutes = 9 * 60

    init() {
        sharesCalendar = defaults.bool(forKey: "appleCalendarShared")
        usesReminders = defaults.bool(forKey: "appleRemindersOn")
        calendarIDs = Set(defaults.stringArray(forKey: "appleCalendarIDs") ?? [])
        reminderListID = defaults.string(forKey: "appleReminderListID")
        lastShared = defaults.object(forKey: "appleCalendarSharedAt") as? Date
        handled = defaults.stringArray(forKey: "appleHandledRequests") ?? []
        links = Files.read(Self.linksFile) ?? []
    }

    static var hasCalendarAccess: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }
    static var hasReminderAccess: Bool { EKEventStore.authorizationStatus(for: .reminder) == .fullAccess }

    /// Asks iOS (it only shows its question once) and returns whether there is access.
    func requestCalendarAccess() async -> Bool {
        _ = try? await store.requestFullAccessToEvents()
        store.reset()
        return Self.hasCalendarAccess
    }

    func requestReminderAccess() async -> Bool {
        _ = try? await store.requestFullAccessToReminders()
        store.reset()
        return Self.hasReminderAccess
    }

    // MARK: - Calendars and lists to choose from

    var eventCalendars: [EKCalendar] {
        guard Self.hasCalendarAccess else { return [] }
        return store.calendars(for: .event).sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    var reminderLists: [EKCalendar] {
        guard Self.hasReminderAccess else { return [] }
        return store.calendars(for: .reminder).filter(\.allowsContentModifications).sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    var sharedCalendars: [EKCalendar] {
        let picked = eventCalendars.filter { calendarIDs.contains($0.calendarIdentifier) }
        // Calendars picked and since deleted leave nothing to share; that must not fall back to another calendar.
        return calendarIDs.isEmpty ? store.defaultCalendarForNewEvents.map { [$0] } ?? [] : picked
    }

    // MARK: - Calendar copy

    /// Sends the copy when it changed, or every 6 hours to show it is current (Kel Engage trusts it for 24).
    func shareCalendar(with api: CompanionAPI) async {
        guard sharesCalendar else { return }
        guard Self.hasCalendarAccess else { calendarProblem = "Calendar access is off for Kel Engage in the iPhone's Settings."; return }
        let calendars = sharedCalendars
        guard !calendars.isEmpty else { calendarProblem = "Pick a calendar to share."; return }
        let today = ISO8601.localDay()
        let from = Days.adding(-CalendarMirror.daysBack, to: today), to = Days.adding(CalendarMirror.daysAhead, to: today)
        guard let start = Days.date(from), let end = Days.date(Days.adding(1, to: to)) else { return }

        let events = store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: calendars))
            .filter { $0.status != .canceled && !Self.isDeclined($0) }
            .compactMap { event -> CalendarMirror.Event? in
                guard let starts = event.startDate, let ends = event.endDate else { return nil }
                return CalendarMirror.Event(
                    id: event.eventIdentifier ?? event.calendarItemIdentifier, calendar: event.calendar?.calendarIdentifier ?? "",
                    title: event.title ?? "", start: starts, end: ends, allDay: event.isAllDay, location: event.location)
            }
        do {
            let sources = calendars.map { CalendarMirror.Source(id: $0.calendarIdentifier, title: $0.title) }
            let json = try CalendarMirror.fitted(from: from, to: to, calendars: sources, events: events).json
            if json == lastSent, let lastShared, lastShared > .now.addingTimeInterval(-6 * 3600) { return }
            try await api.putCalendar(json)
            lastSent = json
            lastShared = .now
            calendarProblem = nil
        } catch {
            calendarProblem = Self.explain(error)
        }
    }

    /// Turns sharing off and empties the Companion's copy. Returns false when the copy couldn't be emptied.
    func stopSharing(with api: CompanionAPI?) async -> Bool {
        sharesCalendar = false
        lastSent = nil
        calendarProblem = nil
        guard lastShared != nil else { return true }
        guard let api, let json = try? JSONEncoder().encode(CalendarMirror.empty) else { return false }
        do {
            try await api.putCalendar(json)
            lastShared = nil
            return true
        } catch {
            calendarProblem = "Sharing is off, but the copy already sent couldn't be removed: \(error.localizedDescription)"
            return false
        }
    }

    private static func isDeclined(_ event: EKEvent) -> Bool {
        event.attendees?.contains { $0.isCurrentUser && $0.participantStatus == .declined } ?? false
    }

    private static func explain(_ error: Error) -> String {
        if case CompanionAPI.APIError.rejected(403, _) = error { return "Pair this iPhone with a code first (Settings › Pair with a code)." }
        if case CompanionAPI.APIError.rejected(404, _) = error { return "The Companion doesn't have the calendar yet." }
        return error.localizedDescription
    }

    // MARK: - Requests from Kel Engage

    /// Adds the events and reminders Kel created in Kel Engage. Returns what couldn't be added, to tell Kel.
    func carryOutRequests(from api: CompanionAPI) async -> [String] {
        guard sharesCalendar || usesReminders else { return [] }
        let requests: [DeviceRequest]
        do { requests = try await api.deviceQueue() } catch {
            if sharesCalendar { calendarProblem = Self.explain(error) } else { reminderProblem = Self.explain(error) }
            return []
        }
        var failures: [String] = []
        for request in requests {
            if !handled.contains(request.id) {
                switch request.kind {
                case "create_event":
                    guard sharesCalendar, Self.hasCalendarAccess else { continue }
                    if !addEvent(request) { failures.append(request.title) }
                case "create_reminder":
                    guard usesReminders, Self.hasReminderAccess else { continue }
                    if !addReminder(request) { failures.append(request.title) }
                default:
                    // From a newer Kel Engage: leave it for an updated app.
                    continue
                }
                handled.append(request.id)
            }
            try? await api.acknowledge(request.id)
        }
        return failures
    }

    private func addEvent(_ request: DeviceRequest) -> Bool {
        guard let dates = request.eventDates(), let calendar = calendarForNewEvents else { return false }
        let event = EKEvent(eventStore: store)
        event.title = request.title
        event.startDate = dates.start
        event.endDate = dates.end
        event.isAllDay = request.allDay == true
        event.location = request.location
        event.notes = request.notes
        event.calendar = calendar
        do { try store.save(event, span: .thisEvent) } catch { return false }
        return true
    }

    /// The default calendar when it is one of the shared ones, so the new event shows in Kel Engage's week.
    private var calendarForNewEvents: EKCalendar? {
        let shared = sharedCalendars.filter(\.allowsContentModifications), usual = store.defaultCalendarForNewEvents
        return shared.first { $0.calendarIdentifier == usual?.calendarIdentifier } ?? shared.first ?? usual
    }

    private func addReminder(_ request: DeviceRequest) -> Bool {
        guard let due = request.due, let list = try? reminderList() else { return false }
        let reminder = EKReminder(eventStore: store)
        reminder.calendar = list
        fill(reminder, title: request.title, due: due, notes: request.notes)
        do { try store.save(reminder, commit: true) } catch { return false }
        return true
    }

    // MARK: - Reminders for due dates and follow-ups

    /// Brings the Kel Engage list in line with the snapshot. `checkOff` passes a completed to-do on to Kel Engage.
    func syncReminders(snapshot: Snapshot?, isCheckedOff: (String) -> Bool, checkOff: (_ taskID: String, _ title: String) -> Void) {
        guard usesReminders, let snapshot else { return }
        guard Self.hasReminderAccess else { reminderProblem = "Reminders access is off for Kel Engage in the iPhone's Settings."; return }
        reminderProblem = nil
        let actions = ReminderPlan.actions(
            snapshot: snapshot, isCheckedOff: isCheckedOff, links: links,
            state: { link in self.reminder(for: link).map { $0.isCompleted ? .completed : .open } ?? .missing },
            today: ISO8601.localDay())
        var updated = links
        do {
            for action in actions {
                switch action {
                case .create(let want):
                    let reminder = EKReminder(eventStore: store)
                    reminder.calendar = try reminderList()
                    fill(reminder, title: want.title, due: want.due, notes: want.notes)
                    try store.save(reminder, commit: true)
                    updated.append(ReminderPlan.Link(
                        key: want.key, title: want.title, due: want.due, reminderID: reminder.calendarItemIdentifier, externalID: reminder.calendarItemExternalIdentifier))
                case .update(let link, let want):
                    guard let reminder = reminder(for: link) else { continue }
                    // Only what changed in Kel Engage: a time or note Kel edited in Reminders stays.
                    if want.title != link.title { reminder.title = want.title }
                    if want.due != link.due { setDue(want.due, on: reminder) }
                    try store.save(reminder, commit: true)
                    if let index = updated.firstIndex(where: { $0.key == link.key }) { updated[index].title = want.title; updated[index].due = want.due }
                case .checkOff(let taskID, let title, let key):
                    checkOff(taskID, title)
                    if let index = updated.firstIndex(where: { $0.key == key }) { updated[index].reported = true }
                case .remove(let link):
                    if let reminder = reminder(for: link) { try store.remove(reminder, commit: true) }
                    updated.removeAll { $0.key == link.key }
                case .forget(let link):
                    updated.removeAll { $0.key == link.key }
                }
            }
        } catch {
            reminderProblem = "Reminders couldn't be updated: \(error.localizedDescription)"
        }
        if updated != links { links = updated }
    }

    private func reminder(for link: ReminderPlan.Link) -> EKReminder? {
        if let found = store.calendarItem(withIdentifier: link.reminderID) as? EKReminder { return found }
        guard let external = link.externalID, !external.isEmpty else { return nil }
        return store.calendarItems(withExternalIdentifier: external).lazy.compactMap { $0 as? EKReminder }.first
    }

    private func reminderList() throws -> EKCalendar {
        let lists = store.calendars(for: .reminder)
        if let id = reminderListID, let list = lists.first(where: { $0.calendarIdentifier == id }) { return list }
        if let list = lists.first(where: { $0.title == Self.listName && $0.allowsContentModifications }) { return list }
        let list = EKCalendar(for: .reminder, eventStore: store)
        list.title = Self.listName
        list.source = store.defaultCalendarForNewReminders()?.source ?? store.sources.first { $0.sourceType == .local }
        try store.saveCalendar(list, commit: true)
        return list
    }

    private func fill(_ reminder: EKReminder, title: String, due: String, notes: String?) {
        reminder.title = title
        reminder.notes = notes
        setDue(due, on: reminder)
    }

    private func setDue(_ day: String, on reminder: EKReminder) {
        guard let date = Days.date(day, minutes: Self.reminderMinutes) else { return }
        reminder.dueDateComponents = Calendar.current.dateComponents([.calendar, .timeZone, .year, .month, .day, .hour, .minute], from: date)
        reminder.alarms = [EKAlarm(absoluteDate: date)]
    }

    // MARK: - Important dates

    /// All-day events of the next six weeks in the Important Dates calendar.
    func importantDates(calendarID: String?) -> [ImportantDate] {
        guard Self.hasCalendarAccess else { return [] }
        let all = eventCalendars
        guard let calendar = calendarID.flatMap({ id in all.first { $0.calendarIdentifier == id } })
                ?? all.first(where: { $0.title.localizedCaseInsensitiveCompare("Important Dates") == .orderedSame }) else { return [] }
        let start = Calendar.current.startOfDay(for: .now)
        let found = store.events(matching: store.predicateForEvents(withStart: start, end: start.addingTimeInterval(42 * 86400), calendars: [calendar]))
        return found.filter { $0.isAllDay }.compactMap { event in
            guard let day = event.startDate, let title = event.title, !title.isEmpty else { return nil }
            return ImportantDate(title: title, day: ISO8601.localDay(day))
        }
    }
}
#endif
