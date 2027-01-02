#if os(iOS)
import Foundation
import UserNotifications

/// The buttons on a "Due tomorrow" notification about one thing, and on the timer's. They work without opening the app.
enum NoticeActions {
    static let todo = "kel.due.todo", step = "kel.due.step"
    private enum Act: String { case done = "kel.done", tonight = "kel.later", next = "kel.next", more = "kel.more", finish = "kel.finish" }

    static func register() {
        func button(_ act: Act, _ title: String) -> UNNotificationAction { UNNotificationAction(identifier: act.rawValue, title: title, options: act == .done || act == .next || act == .finish ? .authenticationRequired : []) }
        UNUserNotificationCenter.current().setNotificationCategories([
            .init(identifier: todo, actions: [button(.done, "Done"), button(.tonight, "Tonight"), button(.next, "Next Day")], intentIdentifiers: []),
            .init(identifier: step, actions: [button(.done, "Done"), button(.tonight, "Tonight")], intentIdentifiers: []),
            .init(identifier: FocusTimer.category, actions: [button(.finish, "Done"), button(.more, "5 More Min")], intentIdentifiers: []),
        ])
    }

    /// False when it was a plain tap.
    static func carryOut(_ action: String, _ request: UNNotificationRequest) async -> Bool {
        guard let act = Act(rawValue: action) else { return false }
        switch act {
        case .finish: await PhoneActions.focusDone?()
        case .more: PhoneActions.focusMore.map { more in Task { await more() } }
        case .done: if let id = request.content.userInfo["task"] as? String { await AppServices.saveFromOutside(.checkOff(id), "check that off") }
        case .next:
            if let id = request.content.userInfo["task"] as? String, case .string(let due)? = AppServices.storeCopy.docs["tasks/" + id]?.data?.object?["due"] {
                await AppServices.saveFromOutside(.due([id], Days.adding(1, to: due)), "move that")
            } else { await AppServices.notifications.tell("Couldn't move that", "Open Kel Engage and try again.") }
        case .tonight: await remindTonight(request.content)
        }
        return true
    }

    /// The same notice again at 8 PM, or in two hours when it's later than that.
    static func tonight(_ now: Date = .now, calendar: Calendar = .current) -> Date {
        let eight = calendar.date(bySettingHour: 20, minute: 0, second: 0, of: now) ?? now
        return eight.timeIntervalSince(now) > 600 ? eight : now.addingTimeInterval(7200)
    }

    private static func remindTonight(_ content: UNNotificationContent) async {
        guard let id = content.userInfo["task"] as? String else { return }
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(60, tonight().timeIntervalSinceNow), repeats: false)
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: NoticePlan.tonightPrefix + id, content: content, trigger: trigger))
    }

    /// A reminder for tonight goes when its task is done or no longer due.
    static func dropFinished(open: Set<String>) async {
        let center = UNUserNotificationCenter.current()
        let stale = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(NoticePlan.tonightPrefix) && !open.contains(String($0.dropFirst(NoticePlan.tonightPrefix.count))) }
        if !stale.isEmpty { center.removePendingNotificationRequests(withIdentifiers: stale) }
    }
}
#endif
