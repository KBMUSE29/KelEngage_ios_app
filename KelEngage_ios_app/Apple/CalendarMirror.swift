import Foundation

/// The copy of Kel's chosen calendars that Kel Engage's week reads (`PUT /api/calendar`, contract 4.2).
struct CalendarMirror: Encodable, Equatable {
    struct Source: Codable, Equatable {
        let id: String
        let title: String
    }

    struct Event: Encodable, Equatable {
        let id: String
        let calendar: String
        let title: String
        /// All-day: YYYY-MM-DD with the end not included. Otherwise ISO 8601 with the local offset.
        let start: String
        let end: String
        let allDay: Bool
        let location: String?

        init(id: String, calendar: String, title: String, start: Date, end: Date, allDay: Bool, location: String?, in local: Calendar = .current) {
            let first = Days.string(start, calendar: local)
            if allDay {
                // EventKit ends an all-day event at 23:59:59 on its last day; an exact midnight is already the day after.
                let endDay = Days.string(end, calendar: local)
                let endsAtMidnight = end > start && local.startOfDay(for: end) == end
                self.start = first
                self.end = max(endsAtMidnight ? endDay : Days.adding(1, to: endDay, calendar: local), Days.adding(1, to: first, calendar: local))
            } else {
                let style = Date.ISO8601FormatStyle(timeZone: local.timeZone).year().month().day().timeZone(separator: .colon).time(includingFractionalSeconds: false)
                self.start = start.formatted(style)
                self.end = max(end, start).formatted(style)
            }
            // A repeating event has one identifier for all its days, so the start makes it unique.
            self.id = String(id.prefix(240)) + "@" + self.start
            self.calendar = calendar
            self.title = String(title.prefix(300))
            self.allDay = allDay
            self.location = location.flatMap { $0.isEmpty ? nil : String($0.prefix(300)) }
        }
    }

    let from: String
    let to: String
    let calendars: [Source]
    let events: [Event]

    static let daysBack = 7, daysAhead = 75
    static let maxEvents = 2000, maxBytes = 250_000

    /// Empties the copy when sharing is turned off: it covers no current days, so Kel Engage uses Google Calendar again.
    static let empty = CalendarMirror(from: "2000-01-01", to: "2000-01-01", calendars: [], events: [])

    /// The mirror and its JSON within the Companion's limits. When there are too many events, the last days are left out
    /// and `to` says so, rather than showing busy days as free.
    static func fitted(from: String, to: String, calendars: [Source], events: [Event], maxEvents: Int = maxEvents, maxBytes: Int = maxBytes) throws -> (mirror: CalendarMirror, json: Data) {
        var kept = events.sorted { ($0.start, $0.id) < ($1.start, $1.id) }, last = to
        while true {
            let mirror = CalendarMirror(from: from, to: last, calendars: Array(calendars.prefix(50)), events: kept)
            let json = try encoder.encode(mirror)
            if kept.count <= maxEvents && json.count <= maxBytes { return (mirror, json) }
            let cut = min(maxEvents, kept.count * 9 / 10)
            let firstDropped = String(kept[cut].start.prefix(10))
            kept = kept.filter { $0.start.prefix(10) < firstDropped }
            last = Days.adding(-1, to: firstDropped)
        }
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }()
}

/// Something Kel Engage asked this phone to add (`GET /api/device-queue`, contract 4.3).
struct DeviceRequest: Decodable, Equatable, Identifiable {
    let id: String
    let kind: String
    let title: String
    let start: String?
    let end: String?
    let allDay: Bool?
    let location: String?
    let notes: String?
    let due: String?

    struct List: Decodable { let items: [DeviceRequest] }

    /// `2026-12-23T07:00:00` with no zone: the phone's own time.
    static func localDate(_ text: String?, calendar: Calendar = .current) -> Date? {
        guard let text, text.count == 19, text.dropFirst(10).first == "T" else { return nil }
        let time = text.suffix(8).split(separator: ":").compactMap { Int($0) }
        guard time.count == 3, time[0] < 24, time[1] < 60 else { return nil }
        return Days.date(String(text.prefix(10)), minutes: time[0] * 60 + time[1], calendar: calendar)
    }

    /// Start and end for EventKit. An all-day event arrives ending at the midnight after its last day; EventKit wants
    /// an end within the last day.
    func eventDates(calendar: Calendar = .current) -> (start: Date, end: Date)? {
        guard let from = Self.localDate(start, calendar: calendar), let to = Self.localDate(end, calendar: calendar), to > from else { return nil }
        return (from, allDay == true ? to.addingTimeInterval(-1) : to)
    }
}

extension CompanionAPI {
    func putCalendar(_ json: Data) async throws {
        guard let object = try JSONSerialization.jsonObject(with: json) as? [String: Any] else { return }
        _ = try await send("api/calendar", method: "PUT", json: object)
    }

    func deviceQueue() async throws -> [DeviceRequest] {
        try JSONDecoder().decode(DeviceRequest.List.self, from: try await send("api/device-queue", method: "GET")).items
    }

    func acknowledge(_ requestID: String) async throws {
        _ = try await send("api/device-queue/\(requestID)/ack", method: "POST", json: [:])
    }
}
