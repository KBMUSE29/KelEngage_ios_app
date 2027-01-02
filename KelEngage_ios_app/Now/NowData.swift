import EventKit
import Foundation
import Observation

/// What `KEPhone.now` returns: one thing to do and why, then the rest of the day (derive-now.js).
struct NowData: Decodable, Equatable {
    struct Pick: Decodable, Equatable { let id: String, why: String }
    let pick: Pick?
    /// Everything to do today, soonest first, the pick included.
    let order: [String]
    let minutes: Int, then_minutes: Int, untimed: Int
    /// "About 3 hr to do, and 1 hr free before 9 PM."; nil when the day has room.
    let too_full: String?
}
struct MindToday: Decodable, Equatable { let done: Int, total: Int, left: [String] }
struct MonthFocus: Decodable, Equatable { let id: String?, text: String }

/// What Kel said about today on this iPhone only: Not Now, tomorrow's first thing, and Close the Day. Not lists or entries, so it
/// isn't in the shared store.
@Observable
final class DayMemory {
    static let shared = DayMemory()
    private struct Saved: Codable {
        var skippedOn = "", skipped: [String] = []
        /// The task picked the evening before, and the day it's for.
        var firstOn = "", first: String?
        var closed = ""
        /// Moved to a later day, and the day that was done. Optional: older saves don't have them.
        var movedOn: String?, moved: [String]?
    }
    private var saved: Saved
    @ObservationIgnored private let defaults: UserDefaults
    private static let key = "dayMemory"

    init(_ defaults: UserDefaults = .standard) {
        self.defaults = defaults
        saved = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) } ?? Saved()
    }

    func skipped(_ day: String) -> [String] { saved.skippedOn == day ? saved.skipped : [] }
    func skip(_ id: String, on day: String) { saved.skipped = skipped(day) + [id]; saved.skippedOn = day; if first(day) == id { saved.first = nil }; keep() }
    func moved(_ day: String) -> [String] { saved.movedOn == day ? saved.moved ?? [] : [] }
    func move(_ ids: [String], on day: String) { saved.moved = moved(day) + ids; saved.movedOn = day; keep() }
    func first(_ day: String) -> String? { saved.firstOn == day ? saved.first : nil }
    func setFirst(_ id: String?, for day: String) { saved.first = id; saved.firstOn = day; keep() }
    func isClosed(_ day: String) -> Bool { saved.closed == day }
    func close(_ day: String) { saved.closed = day; keep() }
    func open() { saved.closed = ""; keep() }
    private func keep() { defaults.set(try? JSONEncoder().encode(saved), forKey: Self.key) }
}

/// When Today turns into Tonight: an hour of the evening, or never (Settings).
enum Evening {
    static let key = "eveningStarts", standard = 20
    static var hour: Int { UserDefaults.standard.object(forKey: key) as? Int ?? standard }
    static func isNow(_ date: Date = .now, starts: Int = hour, calendar: Calendar = .current) -> Bool { starts > 0 && calendar.component(.hour, from: date) >= starts }
}

extension StoreCopy {
    /// The Now card's answer for this minute, with today's events when there's a calendar to read.
    func now(busy: [[Int]]?, memory: DayMemory = .shared, date: Date = .now) -> NowData? {
        let day = ISO8601.localDay(date), c = Calendar.current.dateComponents([.hour, .minute], from: date)
        let arg = JSONValue.object([
            "minute": .number(Double((c.hour ?? 0) * 60 + (c.minute ?? 0))),
            "busy": busy.map { .array($0.map { .array($0.map { .number(Double($0)) }) }) } ?? .null,
            "skipped": .array(memory.skipped(day).map(JSONValue.string)), "moved": .array(memory.moved(day).map(JSONValue.string)), "first": memory.first(day).map(JSONValue.string) ?? .null,
        ])
        return ask("now", json: arg, as: NowData.self)
    }
}

#if os(iOS)
extension AppleCalendarStore {
    /// Today's events as minutes after midnight, all-day ones left out; nil without a calendar to read. Only from the
    /// calendars Kel picked, and never stored or sent.
    func busyToday(_ now: Date = .now) -> [[Int]]? {
        guard Self.hasCalendarAccess, !sharedCalendars.isEmpty else { return nil }
        let start = Calendar.current.startOfDay(for: now), end = start.addingTimeInterval(86400)
        return store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: sharedCalendars)).compactMap { e in
            guard !e.isAllDay, e.status != .canceled, let from = e.startDate, let to = e.endDate else { return nil }
            return [max(0, Int(from.timeIntervalSince(start) / 60)), min(1440, Int(to.timeIntervalSince(start) / 60))]
        }
    }
}
#endif

extension StoreCopy.Save {
    /// To-dos moved to one day; `was` is each one's due day before, for Undo.
    static func due(_ ids: [String], _ day: String) -> Self { .change(.init(kind: "due_set", data: .object(["ids": .array(ids.map(JSONValue.string)), "day": .string(day)]))) }
    static func took(_ id: String, minutes: Int) -> Self { .change(.init(kind: "took", id: id, data: .object(["minutes": .number(Double(minutes))]))) }
    static func monthFocus(_ id: String, _ on: Bool) -> Self { .change(.init(kind: "soul_month", id: id, data: .object(["on": .bool(on)]))) }
}
