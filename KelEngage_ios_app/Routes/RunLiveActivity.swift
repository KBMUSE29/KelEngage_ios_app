#if os(iOS)
import ActivityKit
import Foundation

/// Keeps the run guide's Live Activity in step with the run. Updates are spaced out (iOS limits them), except when
/// something Kel must see changes: off route, a turn, paused, finished.
final class RunActivityController {
    private var activity: Activity<RunActivityAttributes>?
    private var last: RunActivityAttributes.ContentState?
    private var lastSent = Date.distantPast

    func start(routeName: String, total: Double, state: RunActivityAttributes.ContentState) {
        guard activity == nil, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        activity = try? Activity.request(
            attributes: RunActivityAttributes(routeName: routeName, total: total),
            content: .init(state: state, staleDate: nil))
        last = state
        lastSent = .now
    }

    func update(_ state: RunActivityAttributes.ContentState) {
        guard let activity, state != last else { return }
        let important = state.offRoute != last?.offRoute || state.nextTurn != last?.nextTurn || state.finished != last?.finished
            || (state.clockStart == nil) != (last?.clockStart == nil)
        let moved = abs(state.left - (last?.left ?? 0)) >= 50
        guard important || (moved && Date.now.timeIntervalSince(lastSent) >= 15) else { return }
        last = state
        lastSent = .now
        Task { await activity.update(.init(state: state, staleDate: nil)) }
    }

    /// Ends it, leaving the summary on the Lock Screen for a few minutes.
    func end(_ state: RunActivityAttributes.ContentState) {
        guard let activity else { return }
        self.activity = nil
        Task { await activity.end(.init(state: state, staleDate: nil), dismissalPolicy: .after(.now.addingTimeInterval(300))) }
    }
}
#endif
