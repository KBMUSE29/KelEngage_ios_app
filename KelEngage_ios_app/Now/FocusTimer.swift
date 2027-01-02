#if os(iOS)
import ActivityKit
import Foundation
import Observation
import SwiftUI
import UserNotifications

/// A timer for one task (Kel, 2027-01-02): it starts from the task's own minutes, shows on the Lock Screen, and Done checks the
/// task off and keeps how long it really took (`took`, which the plan's "took" lines already show).
@Observable
final class FocusTimer {
    static let shared = FocusTimer()
    struct Session: Codable, Equatable { let id: String, title: String, start: Date; var end: Date }
    private(set) var session: Session?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var activity: Activity<FocusActivityAttributes>?
    /// Minutes for a finished task that couldn't be saved yet; sent with the next sync, so none is lost.
    @ObservationIgnored private(set) var unsaved: [String: Int] { didSet { defaults.set(unsaved, forKey: "focusTook") } }
    static let noticeID = NoticePlan.idPrefix + "focus", category = "kel.focus"
    /// For a task with no time of its own.
    static let usual = 25.0

    /// Tests keep it from asking iOS for anything.
    @ObservationIgnored private let isQuiet: Bool

    init(_ defaults: UserDefaults = .standard, isQuiet: Bool = false) {
        self.defaults = defaults
        self.isQuiet = isQuiet
        session = defaults.data(forKey: "focusSession").flatMap { try? JSONDecoder().decode(Session.self, from: $0) }
        unsaved = defaults.dictionary(forKey: "focusTook") as? [String: Int] ?? [:]
        activity = Activity<FocusActivityAttributes>.activities.first
    }

    func start(_ id: String, _ title: String, minutes: Double?, now: Date = .now) {
        stop()
        set(Session(id: id, title: title, start: now, end: now.addingTimeInterval((minutes.flatMap { $0 > 0 ? $0 : nil } ?? Self.usual) * 60)))
        guard !isQuiet else { return }
        if ActivityAuthorizationInfo().areActivitiesEnabled, let content {
            activity = try? Activity.request(attributes: .init(title: title), content: content)
        }
        Task {
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
            ring()
        }
    }

    /// Five minutes from the end, or from now when the time is already up.
    func more(now: Date = .now) {
        guard var s = session else { return }
        s.end = max(s.end, now).addingTimeInterval(300)
        set(s)
        ring()
        if let activity, let content { Task { await activity.update(content) } }
    }

    /// Ends it without checking anything off.
    func stop() {
        set(nil)
        guard !isQuiet else { return }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Self.noticeID])
        let all = Activity<FocusActivityAttributes>.activities
        activity = nil
        Task { for old in all { await old.end(nil, dismissalPolicy: .immediate) } }
    }

    /// Checks the task off, here or later, and keeps the minutes it took.
    func finish(now: Date = .now, save: (StoreCopy.Save) async throws -> Void) async {
        guard let s = session else { return }
        stop()
        unsaved[s.id] = min(1440, max(1, Int((now.timeIntervalSince(s.start) / 60).rounded())))
        try? await save(.checkOff(s.id))   // with no signal it waits in the app's own list
        await flush(save: save)
    }

    func flush(save: (StoreCopy.Save) async throws -> Void) async {
        for (id, minutes) in unsaved {
            do { try await save(.took(id, minutes: minutes)); unsaved[id] = nil } catch StoreCopy.SaveError.rules { unsaved[id] = nil } catch {}
        }
    }

    private var content: ActivityContent<FocusActivityAttributes.ContentState>? {
        session.map { .init(state: .init(start: $0.start, end: $0.end), staleDate: $0.end) }
    }

    private func set(_ s: Session?) {
        session = s
        defaults.set(s.flatMap { try? JSONEncoder().encode($0) }, forKey: "focusSession")
    }

    private func ring() {
        guard !isQuiet, let s = session, s.end.timeIntervalSinceNow > 1 else { return }
        let content = UNMutableNotificationContent()
        content.title = "Time’s up"
        content.body = s.title
        content.sound = .default
        content.categoryIdentifier = Self.category
        let request = UNNotificationRequest(identifier: Self.noticeID, content: content, trigger: UNTimeIntervalNotificationTrigger(timeInterval: s.end.timeIntervalSinceNow, repeats: false))
        Task { try? await UNUserNotificationCenter.current().add(request) }
    }
}

/// The running timer above the tab bar, on every page.
struct FocusBar: View {
    @State private var timer = FocusTimer.shared
    @State private var isOpen = false

    var body: some View {
        if let s = timer.session {
            HStack(spacing: 12) {
                Button { isOpen = true } label: {
                    HStack {
                        Image(systemName: "timer").foregroundStyle(.tint)
                        Text(s.title).lineLimit(1)
                        Spacer(minLength: 4)
                        TimelineView(.periodic(from: s.start, by: 1)) { context in
                            Text(context.date >= s.end ? "Time’s up" : RunActivityFormat.clock(s.end.timeIntervalSince(context.date).rounded(.up))).monospacedDigit().bold()
                        }
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                Button("Done", systemImage: "checkmark") { finish() }.labelStyle(.iconOnly).tint(.green).accessibilityLabel("Done: \(s.title)")
            }
            .padding(.horizontal, 16)
            .confirmationDialog(s.title, isPresented: $isOpen, titleVisibility: .visible) {
                Button("Done") { finish() }
                Button("5 More Min") { timer.more() }
                Button("Stop Without Checking Off", role: .destructive) { timer.stop() }
            }
        }
    }

    private func finish() { Task { await PhoneActions.focusDone?() } }
}
#endif
