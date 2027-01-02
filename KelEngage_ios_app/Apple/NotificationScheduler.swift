#if os(iOS)
import Contacts
import Foundation
import Observation
import UserNotifications

/// Hands `NoticePlan`'s notifications to iOS (F-013). Everything is worked out and kept on this phone.
@Observable
final class NotificationScheduler {
    var settings: NoticeSettings {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(settings), forKey: Self.key) }
    }
    private(set) var scheduled = 0
    private(set) var isDenied = false

    private static let key = "noticeSettings", scheduledKey = "noticesScheduled"
    @ObservationIgnored private var isRescheduling = false
    @ObservationIgnored private var latest: (() -> [NoticePlan.Notice])?

    init() {
        settings = UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(NoticeSettings.self, from: $0) } ?? NoticeSettings()
    }

    func requestAccess() async -> Bool {
        let granted = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
        isDenied = !granted
        return granted
    }

    static var hasContacts: Bool {
        let status = CNContactStore.authorizationStatus(for: .contacts)
        return status == .authorized || status == .limited
    }

    func requestContacts() async -> Bool {
        _ = try? await CNContactStore().requestAccess(for: .contacts)
        return Self.hasContacts
    }

    /// Replaces everything scheduled with the current plan. A call during another one makes that one go round again
    /// with the newer lists. iOS isn't asked anything until Kel has turned a notification on.
    func reschedule(snapshot: Snapshot?, isCheckedOff: @escaping (String) -> Bool, calendarDates: [ImportantDate]) async {
        await NoticeActions.dropFinished(open: Set((snapshot?.due_soon ?? []).map(\.id).filter { !isCheckedOff($0) }))
        guard settings.anyOn || UserDefaults.standard.bool(forKey: Self.scheduledKey) else { return }
        let contacts = settings.importantDates ? await Self.contactDates(today: ISO8601.localDay()) : []
        latest = { [self] in
            settings.anyOn ? NoticePlan.notices(snapshot: snapshot, isCheckedOff: isCheckedOff, dates: contacts + calendarDates, settings: settings, now: .now) : []
        }
        guard !isRescheduling else { return }
        isRescheduling = true
        defer { isRescheduling = false }
        while let plan = latest {
            latest = nil
            await replaceScheduled(with: plan())
        }
    }

    private func replaceScheduled(with notices: [NoticePlan.Notice]) async {
        let center = UNUserNotificationCenter.current()
        let old = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(NoticePlan.idPrefix) && $0 != FocusTimer.noticeID && !$0.hasPrefix(NoticePlan.tonightPrefix) }
        center.removePendingNotificationRequests(withIdentifiers: old)
        var added = 0
        for notice in notices {
            let content = UNMutableNotificationContent()
            content.title = notice.title
            content.body = notice.body
            content.sound = .default
            if let task = notice.task {
                content.categoryIdentifier = notice.canMove ? NoticeActions.todo : NoticeActions.step
                content.userInfo = ["task": task]
            }
            let when = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: notice.fire)
            let request = UNNotificationRequest(identifier: notice.id, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: false))
            if (try? await center.add(request)) != nil { added += 1 }
        }
        scheduled = added
        UserDefaults.standard.set(added > 0, forKey: Self.scheduledKey)
        let status = await center.notificationSettings().authorizationStatus
        isDenied = settings.anyOn && status == .denied
    }

    /// Says straight away that something Kel created in Kel Engage couldn't be added on this phone.
    func tellAboutFailures(_ titles: [String]) async {
        if !titles.isEmpty { await tell("Couldn't add to your iPhone", titles.joined(separator: "\n")) }
    }

    func tell(_ title: String, _ body: String) async {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "kel.failed.\(UUID().uuidString)", content: content, trigger: nil))
    }

    /// Birthdays and anniversaries from Contacts, on their next occurrence. Read off the main thread.
    nonisolated private static func contactDates(today: String) async -> [ImportantDate] {
        await Task.detached(priority: .utility) {
            guard await hasContacts else { return [] }
            let keys: [any CNKeyDescriptor] = [
                CNContactFormatter.descriptorForRequiredKeys(for: .fullName), CNContactBirthdayKey as CNKeyDescriptor, CNContactDatesKey as CNKeyDescriptor,
            ]
            var found: [(title: String, month: Int, day: Int)] = []
            try? CNContactStore().enumerateContacts(with: CNContactFetchRequest(keysToFetch: keys)) { contact, _ in
                guard let name = CNContactFormatter.string(from: contact, style: .fullName) else { return }
                if let date = contact.birthday, let month = date.month, let day = date.day { found.append(("\(name)’s birthday", month, day)) }
                for entry in contact.dates where entry.label == CNLabelDateAnniversary {
                    let date = entry.value as DateComponents
                    if let month = date.month, let day = date.day { found.append(("\(name)’s anniversary", month, day)) }
                }
            }
            var dates: [ImportantDate] = []
            for item in found {
                if let day = await NoticePlan.nextOccurrence(month: item.month, day: item.day, from: today) { dates.append(await ImportantDate(title: item.title, day: day)) }
            }
            return dates
        }.value
    }
}
#endif
