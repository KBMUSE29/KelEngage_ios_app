#if canImport(ActivityKit)
import ActivityKit
import Foundation

/// The run guide on the Lock Screen and in the Dynamic Island (IPHONE_PLAN §3.6). Distances in meters.
nonisolated struct RunActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var done: Double
        var left: Double
        /// Running: the moment the clock would read 0 (so the system can count up). Paused: nil.
        var clockStart: Date?
        /// Paused: the time so far.
        var elapsed: TimeInterval
        var offRoute: Bool
        var hint: String?
        /// "Turn left · 30 m".
        var nextTurn: String?
        var finished: Bool
    }

    let routeName: String
    let total: Double
}

enum RunActivityFormat {
    static func miles(_ meters: Double) -> String {
        (meters / 1609.344).formatted(.number.precision(.fractionLength(meters < 16093 ? 2 : 1))) + " mi"
    }

    static func clock(_ seconds: TimeInterval) -> String {
        Duration.seconds(seconds).formatted(.time(pattern: seconds >= 3600 ? .hourMinuteSecond : .minuteSecond))
    }
}
#endif
