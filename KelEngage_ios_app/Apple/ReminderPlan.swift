import Foundation

/// Decides what to change in the Kel Engage reminders list (D-6): one reminder at 9 AM for each to-do's due date and
/// each Waiting follow-up. Pure, so every rule is tested; `AppleCalendarStore` carries it out with EventKit.
enum ReminderPlan {
    /// A reminder Kel Engage should have.
    struct Wanted: Equatable {
        enum Kind: String, Codable { case task, waiting }
        let kind: Kind
        let id: String
        let title: String
        let due: String
        var notes: String? = nil
        /// Checked off in Kel Engage's app but not applied to its list yet.
        var isCheckedOff = false
        var key: String { "\(kind.rawValue):\(id)" }
    }

    /// A reminder this app made, remembered between launches.
    struct Link: Codable, Equatable {
        let key: String
        var title: String
        var due: String
        var reminderID: String
        /// Survives an iCloud sync that replaces `reminderID`.
        var externalID: String?
        /// Completing it has been passed on to Kel Engage.
        var reported = false
    }

    enum State: Equatable { case open, completed, missing }

    enum Action: Equatable {
        case create(Wanted)
        case update(Link, Wanted)
        case checkOff(taskID: String, title: String, key: String)
        /// Deletes the reminder (if it is still open) and forgets the link.
        case remove(Link)
        /// Forgets the link and leaves the reminder as it is.
        case forget(Link)
    }

    static let overdueDays = 14
    static let horizonDays = 30

    static func wanted(from snapshot: Snapshot, isCheckedOff: (String) -> Bool) -> [Wanted] {
        let tasks = (snapshot.due_soon ?? []).map {
            Wanted(kind: .task, id: $0.id, title: $0.title, due: $0.due, notes: $0.project, isCheckedOff: isCheckedOff($0.id))
        }
        let waiting = (snapshot.waiting ?? []).compactMap { item -> Wanted? in
            guard let due = item.follow_up else { return nil }
            let who = item.person.flatMap { $0.isEmpty ? nil : $0 }
            return Wanted(kind: .waiting, id: item.id, title: "Follow up" + (who.map { " with \($0)" } ?? "") + ": \(item.title)", due: due, notes: item.project)
        }
        return tasks + waiting
    }

    static func actions(snapshot: Snapshot, isCheckedOff: (String) -> Bool, links: [Link], state: (Link) -> State, today: String) -> [Action] {
        let all = wanted(from: snapshot, isCheckedOff: isCheckedOff)
        let byKey = Dictionary(all.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        var result: [Action] = []

        for link in links {
            let current = state(link)
            guard let want = byKey[link.key] else {
                if let action = gone(link, current, snapshot: snapshot, today: today) { result.append(action) }
                continue
            }
            switch current {
            case .completed:
                if want.kind == .task, !link.reported, !want.isCheckedOff {
                    result.append(.checkOff(taskID: want.id, title: want.title, key: link.key))
                } else if want.due != link.due, want.due >= today, !want.isCheckedOff, want.kind == .waiting || !link.reported {
                    // Followed up, and a new follow-up date was set: a new reminder; the completed one stays in Reminders.
                    result += [.forget(link), .create(want)]
                }
            case .open:
                if want.isCheckedOff {
                    result.append(.remove(link))
                } else if want.due != link.due || want.title != link.title {
                    result.append(.update(link, want))
                }
            case .missing:
                // Kel deleted it: it isn't made again for the same date.
                if want.due != link.due, want.due >= today, !want.isCheckedOff { result += [.forget(link), .create(want)] }
            }
        }

        let linked = Set(links.map(\.key)), limit = Days.adding(horizonDays, to: today)
        var made = Set<String>()
        for want in all where !linked.contains(want.key) && !want.isCheckedOff && want.due >= today && want.due <= limit {
            if made.insert(want.key).inserted { result.append(.create(want)) }
        }
        return result
    }

    /// The item is no longer listed: done, moved out of range, or too overdue for `due_soon` to say.
    private static func gone(_ link: Link, _ state: State, snapshot: Snapshot, today: String) -> Action? {
        let isTask = link.key.hasPrefix(Wanted.Kind.task.rawValue + ":")
        // A list that is missing or cut off says nothing about items that aren't in it.
        guard isTask ? snapshot.due_soon != nil : snapshot.waiting != nil else { return nil }
        if isTask {
            if let list = snapshot.due_soon, list.count >= 64, let last = list.last, link.due >= last.due { return nil }
            // `due_soon` starts yesterday, so an older one may still be open: keep it for two weeks.
            if state == .open, link.due < Days.adding(-1, to: today), link.due >= Days.adding(-overdueDays, to: today) { return nil }
        }
        return state == .open ? .remove(link) : .forget(link)
    }
}
