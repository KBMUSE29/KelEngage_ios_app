import Foundation

/// A birthday, an anniversary, or an all-day event in the Important Dates calendar.
struct ImportantDate: Equatable, Hashable {
    /// "Mom's birthday".
    let title: String
    /// Its next occurrence, YYYY-MM-DD.
    let day: String
}

struct NoticeSettings: Codable, Equatable {
    var weekAhead = false
    var dueTomorrow = false
    var importantDates = false
    /// Minutes after midnight.
    var weekAheadTime = 17 * 60
    var dueTomorrowTime = 18 * 60
    var importantDatesTime = 9 * 60
    /// The calendar whose all-day events count as important dates; nil = one named "Important Dates".
    var importantCalendarID: String? = nil

    var anyOn: Bool { weekAhead || dueTomorrow || importantDates }
}

/// Works out the phone's notifications for the next 30 days (D-10). Pure; `NotificationScheduler` hands them to iOS.
enum NoticePlan {
    struct Notice: Equatable {
        let id: String
        let title: String
        let body: String
        let fire: Date
        /// The one task it's about, for its buttons; `canMove` when that has a day to change (project steps don't).
        var task: String? = nil, canMove = false
    }

    static let idPrefix = "kel.", tonightPrefix = "kel.tonight."
    /// The page a tapped notice opens; nil for one that only opens the app.
    static func place(_ id: String) -> AppRouter.Place? {
        if id.hasPrefix(idPrefix + "due.") || id.hasPrefix(tonightPrefix) { return .todos }
        if id.hasPrefix(idPrefix + "week.") || id.hasPrefix(idPrefix + "date.") { return .week }
        if id == VoiceBook.noticeID { return .voice }
        return nil
    }
    /// iOS keeps 64 per app; a few are left for the run guide.
    static let limit = 58
    private static let days = 30

    static func notices(
        snapshot: Snapshot?, isCheckedOff: (String) -> Bool, dates: [ImportantDate], settings: NoticeSettings, now: Date, calendar: Calendar = .current
    ) -> [Notice] {
        let today = Days.string(now, calendar: calendar)
        let due = (snapshot?.due_soon ?? []).filter { !isCheckedOff($0.id) }
        var notices: [Notice] = []

        if settings.weekAhead {
            var items = due.map { (day: $0.due, title: $0.title) }
            items += (snapshot?.waiting ?? []).compactMap { w in w.follow_up.map { (day: $0, title: "Follow up: \(w.title)") } }
            for offset in 0...days {
                let sunday = Days.adding(offset, to: today, calendar: calendar)
                guard let fire = Days.date(sunday, minutes: settings.weekAheadTime, calendar: calendar), calendar.component(.weekday, from: fire) == 1 else { continue }
                let saturday = Days.adding(6, to: sunday, calendar: calendar)
                let week = items.filter { $0.day >= sunday && $0.day <= saturday }.sorted { $0.day < $1.day }
                guard !week.isEmpty else { continue }
                let lines = week.prefix(4).map { "\(weekday($0.day, calendar)): \($0.title)" }
                let more = week.count > 4 ? ["and \(week.count - 4) more"] : []
                notices.append(Notice(id: "\(idPrefix)week.\(sunday)", title: "This week: \(week.count) due", body: (lines + more).joined(separator: "\n"), fire: fire))
            }
        }

        if settings.dueTomorrow {
            for (day, items) in Dictionary(grouping: due, by: \.due) {
                let eve = Days.adding(-1, to: day, calendar: calendar)
                guard let fire = Days.date(eve, minutes: settings.dueTomorrowTime, calendar: calendar) else { continue }
                let one = items.count == 1, only = items.first, minutes = one ? snapshot?.todos.first { $0.id == only?.id }?.minutes : nil
                notices.append(Notice(
                    id: "\(idPrefix)due.\(day)", title: one ? "Due tomorrow" : "Due tomorrow: \(items.count)",
                    body: items.map(\.title).joined(separator: "\n") + (minutes.map { "\n\($0) min" } ?? ""), fire: fire,
                    task: one ? only?.id : nil, canMove: one && only?.project == nil))
            }
        }

        if settings.importantDates {
            for (index, date) in Array(Set(dates)).sorted(by: { ($0.day, $0.title) < ($1.day, $1.title) }).enumerated() {
                let before = Days.adding(-7, to: date.day, calendar: calendar)
                guard let fire = Days.date(before, minutes: settings.importantDatesTime, calendar: calendar), let day = Days.date(date.day, minutes: 720, calendar: calendar) else { continue }
                let when = day.formatted(style(calendar).weekday(.wide)), short = day.formatted(style(calendar).month(.abbreviated).day())
                notices.append(Notice(id: "\(idPrefix)date.\(date.day).\(index)", title: "In a week", body: "\(date.title) is next \(when) (\(short)).", fire: fire))
            }
        }

        let last = Days.adding(days, to: today, calendar: calendar)
        return Array(notices.filter { $0.fire > now && Days.string($0.fire, calendar: calendar) <= last }
            .sorted { ($0.fire, $0.id) < ($1.fire, $1.id) }.prefix(limit))
    }

    /// The next time a yearly date comes round, today included. February 29 falls on the 28th in other years.
    static func nextOccurrence(month: Int, day: Int, from today: String, calendar: Calendar = .current) -> String? {
        guard let year = Int(today.prefix(4)) else { return nil }
        for candidate in [year, year + 1] {
            var text = String(format: "%04d-%02d-%02d", candidate, month, day)
            if month == 2, day == 29, Days.date(text, calendar: calendar) == nil { text = String(format: "%04d-02-28", candidate) }
            guard Days.date(text, calendar: calendar) != nil else { return nil }
            if text >= today { return text }
        }
        return nil
    }

    private static func weekday(_ day: String, _ calendar: Calendar) -> String {
        Days.date(day, minutes: 720, calendar: calendar)?.formatted(style(calendar).weekday(.abbreviated)) ?? day
    }

    private static func style(_ calendar: Calendar) -> Date.FormatStyle {
        Date.FormatStyle(locale: Locale(identifier: "en_US"), calendar: calendar, timeZone: calendar.timeZone)
    }
}
