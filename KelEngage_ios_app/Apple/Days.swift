import Foundation

/// Calendar days as Kel Engage writes them, YYYY-MM-DD, in the phone's time zone.
enum Days {
    static func date(_ day: String, minutes: Int = 0, calendar: Calendar = .current) -> Date? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard day.count == 10, parts.count == 3 else { return nil }
        let wanted = DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: minutes / 60, minute: minutes % 60)
        guard let date = calendar.date(from: wanted), string(date, calendar: calendar) == day else { return nil }
        return date
    }

    static func string(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func adding(_ days: Int, to day: String, calendar: Calendar = .current) -> String {
        // From noon, so a daylight saving change can't land on the day before.
        guard let noon = date(day, minutes: 12 * 60, calendar: calendar),
              let moved = calendar.date(byAdding: .day, value: days, to: noon) else { return day }
        return string(moved, calendar: calendar)
    }
}
