import Foundation

/// A run guide cue, sent by the phone as a notification the watch draws as a big symbol with no words
/// (`RunCueNotification` on the watch): a glance while running, without leaving the Workout app.
nonisolated enum RunCue: String, Codable, CaseIterable {
    case left, right, sharpLeft, sharpRight, uTurn
    /// Off route: which way the route is.
    case offLeft, offRight, offAhead, offBehind, off
    case backOn, finish
    /// The run guide started: shows that cues arrive.
    case start

    /// The notification category the watch app draws.
    static let category = "runcue"

    /// A turn by its angle (degrees, positive to the right).
    static func turn(_ angle: Double) -> RunCue {
        switch abs(angle) {
        case 135...: .uTurn
        case 100...: angle > 0 ? .sharpRight : .sharpLeft
        default: angle > 0 ? .right : .left
        }
    }

    /// Off route, from where the route is: "left", "right", "ahead", "behind you" or "".
    static func offRoute(side: String) -> RunCue {
        switch side {
        case "left": .offLeft
        case "right": .offRight
        case "ahead": .offAhead
        case "behind you": .offBehind
        default: .off
        }
    }

    /// The SF Symbol the watch shows.
    var symbol: String {
        switch self {
        case .left: "arrow.turn.up.left"
        case .right: "arrow.turn.up.right"
        case .sharpLeft: "arrow.down.left"
        case .sharpRight: "arrow.down.right"
        case .uTurn: "arrow.uturn.down"
        case .offLeft: "arrow.left"
        case .offRight: "arrow.right"
        case .offAhead: "arrow.up"
        case .offBehind: "arrow.down"
        case .off: "exclamationmark.triangle.fill"
        case .backOn: "checkmark"
        case .finish: "flag.checkered"
        case .start: "figure.run"
        }
    }

    /// For the notification's title, which the watch shows first (its short look): a symbol, no words.
    var glyph: String {
        switch self {
        case .left: "↰"
        case .right: "↱"
        case .sharpLeft: "↙"
        case .sharpRight: "↘"
        case .uTurn: "↩"
        case .offLeft: "⚠ ←"
        case .offRight: "⚠ →"
        case .offAhead: "⚠ ↑"
        case .offBehind: "⚠ ↓"
        case .off: "⚠"
        case .backOn: "✓"
        case .finish: "🏁"
        case .start: "🏃"
        }
    }

    var isOffRoute: Bool { [.offLeft, .offRight, .offAhead, .offBehind, .off].contains(self) }
}

/// A cue sent straight to the watch, for when the phone is unlocked with the app open: iOS gives the watch no notification then.
nonisolated struct RunCueNote: Equatable {
    let cue: RunCue
    var meters: Int?
    var at = Date.now

    static let key = "cue"
    /// A cue that comes later than this says nothing about where Kel is now.
    static let lasts: TimeInterval = 15

    init(cue: RunCue, meters: Int? = nil, at: Date = .now) { self.cue = cue; self.meters = meters; self.at = at }

    /// The same keys as the notification's, and the time.
    var message: [String: Any] {
        var m: [String: Any] = [Self.key: cue.rawValue, "at": at.timeIntervalSince1970]
        if let meters { m["meters"] = meters }
        return m
    }

    init?(_ message: [String: Any]) {
        guard let cue = (message[Self.key] as? String).flatMap(RunCue.init(rawValue:)), let at = message["at"] as? TimeInterval else { return nil }
        self.init(cue: cue, meters: message["meters"] as? Int, at: Date(timeIntervalSince1970: at))
    }

    func isFresh(at now: Date = .now) -> Bool { abs(now.timeIntervalSince(at)) <= Self.lasts }
}

/// What the phone sends the watch directly (WatchConnectivity) after it refreshes the lists, so the watch face is
/// current without the watch asking the Companion. The watch uses it only for the same Companion it is paired with.
nonisolated struct WatchPush: Codable {
    let host: String
    let snapshot: Snapshot
    let inbox: [InboxItem]
    /// Kel's saved interval workouts; nil from an iPhone app before build 28.
    var workouts: [IntervalWorkout]? = nil

    static let key = "push"
}
