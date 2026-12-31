import SwiftUI
import UserNotifications
import WatchKit

/// How the watch draws a run guide cue from the phone: one big symbol and a distance, no words, readable at a glance
/// while running. The Workout app stays where it was and comes back after it.
final class RunCueController: WKUserNotificationHostingController<RunCueView> {
    private var cue: RunCue = .right
    private var meters: Int?

    override var body: RunCueView { RunCueView(cue: cue, meters: meters) }

    override func didReceive(_ notification: UNNotification) {
        let info = notification.request.content.userInfo
        cue = (info["cue"] as? String).flatMap(RunCue.init(rawValue:)) ?? .right
        meters = info["meters"] as? Int
    }
}

/// Shows a cue the phone sent straight here: over the app while it's open, else as a notification of its own, as over the Workout app.
@Observable final class RunCues {
    static let shared = RunCues()
    private(set) var shown: RunCueNote?
    @ObservationIgnored private var clear: Task<Void, Never>?

    /// Asked with the app open, since a cue can come while it isn't.
    func askToNotify() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { @Sendable _, _ in }
    }

    func show(_ note: RunCueNote, isOpen: Bool = WKApplication.shared().applicationState == .active, now: Date = .now) {
        guard note.isFresh(at: now) else { return }
        guard isOpen else { return notify(note) }
        WKInterfaceDevice.current().play(note.cue.isOffRoute ? .failure : .notification)
        shown = note
        clear?.cancel()
        clear = Task {
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { shown = nil }
        }
    }

    func hide() { clear?.cancel(); shown = nil }

    private func notify(_ note: RunCueNote) {
        let content = UNMutableNotificationContent()
        content.title = note.cue.glyph + (note.meters.map { " \($0) m" } ?? "")
        content.body = RunCueView.spoken(note.cue)
        content.categoryIdentifier = RunCue.category
        content.userInfo = note.message
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "runcue", content: content, trigger: nil))
    }
}

struct RunCueView: View {
    let cue: RunCue
    let meters: Int?

    private var color: Color {
        if cue.isOffRoute { return .red }
        return cue == .backOn || cue == .finish || cue == .start ? .green : .white
    }

    var body: some View {
        VStack(spacing: 2) {
            Image(systemName: cue.symbol)
                .font(.system(size: 72, weight: .heavy))
                .foregroundStyle(color)
                .accessibilityLabel(Self.spoken(cue))
            if let meters {
                Text("\(meters) m").font(.system(size: 30, weight: .bold, design: .rounded).monospacedDigit())
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// For VoiceOver only; nothing is spoken out loud.
    static func spoken(_ cue: RunCue) -> String {
        switch cue {
        case .left: "Turn left"
        case .right: "Turn right"
        case .sharpLeft: "Sharp left"
        case .sharpRight: "Sharp right"
        case .uTurn: "U-turn"
        case .offLeft: "Off route, the route is to your left"
        case .offRight: "Off route, the route is to your right"
        case .offAhead: "Off route, the route is ahead"
        case .offBehind: "Off route, the route is behind you"
        case .off: "Off route"
        case .backOn: "Back on route"
        case .finish: "Route complete"
        case .start: "Run guide on"
        }
    }
}

#Preview("Turn left") { RunCueView(cue: .left, meters: 35) }
#Preview("Off route") { RunCueView(cue: .offRight, meters: 40) }
#Preview("Finish") { RunCueView(cue: .finish, meters: nil) }
