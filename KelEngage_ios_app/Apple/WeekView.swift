#if os(iOS)
import EventKit
import SwiftUI

/// The week ahead (the web app's calendar heads-up): seven days of events from the calendars Kel picked for the copy
/// (the default calendar unless he picked others, so no other calendar shows unasked), read straight from the iPhone,
/// with the to-dos due each day. Nothing here is stored or sent.
struct WeekView: View {
    @Environment(AppleCalendarStore.self) private var calendar
    let todos: [Snapshot.TodoItem]
    @State private var days: [Day] = []
    @State private var hasAccess = AppleCalendarStore.hasCalendarAccess

    struct Item: Identifiable { let id: String, title: String, time: String, detail: String?; var end: Date? = nil }
    struct Day: Identifiable { let id: String, events: [Item], due: [Snapshot.TodoItem] }

    var body: some View {
        List {
            if !hasAccess {
                Section {
                    Text("Turn on Calendar in this app's Settings tab to see your week here.").foregroundStyle(.secondary)
                }
            }
            ForEach(days) { day in
                Section(Self.title(day.id)) {
                    if day.events.isEmpty && day.due.isEmpty {
                        Text("Nothing planned").foregroundStyle(.secondary)
                    }
                    ForEach(day.events) { e in
                        LabeledContent {
                            Text(e.time).monospacedDigit()
                        } label: {
                            Text(e.title)
                            if let detail = e.detail { Text(detail) }
                        }
                    }
                    ForEach(day.due) { t in
                        Label(t.title, systemImage: "checklist").foregroundStyle(.secondary)
                            .accessibilityLabel("To-do due: \(t.title)")
                    }
                }
            }
        }
        .navigationTitle("This Week")
        .navigationBarTitleDisplayMode(.inline)
        .appPage()
        .refreshable { load() }
        .onAppear(perform: load)
    }

    private func load() {
        hasAccess = AppleCalendarStore.hasCalendarAccess
        let today = ISO8601.localDay()
        let ids = (0..<7).map { Days.adding($0, to: today) }
        let events = Self.events(on: ids, calendar: calendar)
        days = ids.map { id in Day(id: id, events: events[id] ?? [], due: todos.filter { $0.due == id || (id == today && ($0.due ?? "9") < today) }) }
    }

    /// Events on each day (YYYY-MM-DD) from the calendars picked for the copy; an event over several days shows on each.
    static func events(on ids: [String], calendar: AppleCalendarStore) -> [String: [Item]] {
        var events: [String: [Item]] = [:]
        guard AppleCalendarStore.hasCalendarAccess, let first = ids.first, let last = ids.last, let start = Days.date(first),
              let end = Days.date(Days.adding(1, to: last)), !calendar.sharedCalendars.isEmpty else { return events }
        let store = calendar.store
        let found = store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: calendar.sharedCalendars))
            .filter { $0.status != .canceled }
            .sorted { ($0.isAllDay ? 0 : 1, $0.startDate ?? .distantPast) < ($1.isAllDay ? 0 : 1, $1.startDate ?? .distantPast) }
        for e in found {
            guard let s = e.startDate, let f = e.endDate else { continue }
            for id in ids where Days.date(id).map({ d in s < Calendar.current.date(byAdding: .day, value: 1, to: d)! && f > d }) == true {
                let time = e.isAllDay ? "All day" : s.formatted(date: .omitted, time: .shortened)
                events[id, default: []].append(Item(id: "\(e.calendarItemIdentifier)-\(id)", title: e.title ?? "Event", time: time, detail: e.location, end: f))
            }
        }
        return events
    }

    private static func title(_ day: String) -> String {
        let today = ISO8601.localDay()
        let short = DayText.short(day) ?? day
        return day == today ? "Today · \(short)" : day == Days.adding(1, to: today) ? "Tomorrow · \(short)" : short
    }
}
#endif
