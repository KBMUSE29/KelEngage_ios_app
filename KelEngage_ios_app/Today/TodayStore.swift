import Foundation
import Observation

/// What the Today tab shows: the last lists Kel Engage pushed (cached, so it opens offline) and the changes made here on
/// their way to it. Kel Engage applies them when it is next open; the phone never edits the lists itself.
@Observable
final class TodayStore {
    /// A change made on this phone. `serverID` is set once the Companion has it; it leaves this list when the
    /// Companion's inbox no longer has it, which means Kel Engage applied it.
    struct Pending: Codable, Identifiable, Equatable {
        let cid: String
        let change: Change
        let created: Date
        var attempts = 0
        var nextTry: Date
        var serverID: String?
        var sentAt: Date?
        var lastError: String?
        var id: String { cid }
        var isSent: Bool { serverID != nil }
    }

    private struct Cache: Codable {
        let snapshot: Snapshot?
        let inbox: [InboxItem]
        let fetchedAt: Date
    }

    private(set) var snapshot: Snapshot?
    private(set) var inbox: [InboxItem] = []
    private(set) var fetchedAt: Date?
    private(set) var queue: [Pending] = []
    private(set) var isRefreshing = false
    /// Why the lists couldn't be refreshed or a change was refused; shown on Today.
    var problem: String?

    /// Read for each request, because the address and key can change in Settings.
    @ObservationIgnored private let companion: () -> CompanionAPI?
    @ObservationIgnored private let persists: Bool
    @ObservationIgnored private var isFlushing = false
    @ObservationIgnored private var flushAgain = false
    @ObservationIgnored private var retryTask: Task<Void, Never>?

    private static let cacheFile = "today-cache.json", queueFile = "today-queue.json"

    init(companion: @escaping () -> CompanionAPI?) {
        self.companion = companion
        persists = true
        if let cache: Cache = Files.read(Self.cacheFile) {
            snapshot = cache.snapshot
            inbox = cache.inbox
            fetchedAt = cache.fetchedAt
        }
        queue = Files.read(Self.queueFile) ?? []
    }

    /// For previews and tests: nothing is read, saved or sent.
    init(snapshot: Snapshot?, inbox: [InboxItem] = [], queue: [Pending] = []) {
        companion = { nil }
        persists = false
        self.snapshot = snapshot
        self.inbox = inbox
        self.queue = queue
        fetchedAt = .now
    }

    // MARK: - Reading

    func refresh() async {
        guard !isRefreshing, let api = companion() else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        await flush()
        let asked = Date.now
        do {
            let state = try await api.state()
            snapshot = state.snapshot
            inbox = state.inbox
            fetchedAt = .now
            problem = nil
            queue = Self.stillWaiting(queue, inbox: state.inbox, asked: asked)
            if persists { Files.write(Cache(snapshot: snapshot, inbox: inbox, fetchedAt: .now), to: Self.cacheFile) }
            saveQueue()
            await dropHandled()
        } catch {
            problem = error.localizedDescription
        }
    }

    /// Drops the sent changes the inbox no longer lists. One sent in the last two minutes is kept either way: the
    /// Companion's storage can take a minute to list a new item.
    static func stillWaiting(_ queue: [Pending], inbox: [InboxItem], asked: Date) -> [Pending] {
        let waiting = Set(inbox.map(\.id))
        return queue.filter { item in
            guard let serverID = item.serverID, !waiting.contains(serverID) else { return true }
            return (item.sentAt ?? .distantPast) > asked.addingTimeInterval(-120)
        }
    }

    // MARK: - Changes

    @discardableResult
    func enqueue(_ change: Change) -> String {
        let pending = Pending(cid: UUID().uuidString, change: change, created: .now, nextTry: .now)
        queue.append(pending)
        saveQueue()
        Task { await flush() }
        return pending.cid
    }

    /// Sends every change that is due, oldest first. One at a time, so nothing is posted twice at once.
    func flush() async {
        guard !isFlushing else { flushAgain = true; return }
        isFlushing = true
        repeat {
            flushAgain = false
            await sendDue()
        } while flushAgain
        isFlushing = false
        scheduleRetry()
    }

    private func sendDue() async {
        guard let api = companion() else { return }
        for item in queue where !item.isSent && item.nextTry <= .now {
            // Cancelled while an earlier one was being sent.
            guard queue.contains(where: { $0.cid == item.cid }) else { continue }
            do {
                let echoed = try await api.post(item.change, cid: item.cid)
                if queue.contains(where: { $0.cid == item.cid }) {
                    update(item.cid) { $0.serverID = echoed.id; $0.sentAt = .now; $0.lastError = nil }
                } else {
                    // Cancelled while it was on its way.
                    try? await api.cancel(inboxID: echoed.id)
                }
            } catch CompanionAPI.APIError.rejected(let status, _) {
                queue.removeAll { $0.cid == item.cid }
                problem = "\(item.change.summary) was refused (\(status))."
            } catch {
                update(item.cid) {
                    $0.attempts += 1
                    $0.nextTry = .now.addingTimeInterval(Self.backoff($0.attempts))
                    $0.lastError = error.localizedDescription
                }
            }
            saveQueue()
        }
    }

    /// Takes a change back, unless Kel Engage has already applied it.
    func cancel(_ cid: String) async {
        guard let item = queue.first(where: { $0.cid == cid }) else { return }
        if let serverID = item.serverID {
            guard let api = companion() else { return }
            do { try await api.cancel(inboxID: serverID) } catch { problem = error.localizedDescription; return }
            inbox.removeAll { $0.id == serverID }
        }
        queue.removeAll { $0.cid == cid }
        saveQueue()
    }

    // MARK: - From the watch or the work page

    /// Weights and meals sent from the watch or the work page: each waits for Kel's tap here (never-happen #5).
    var toConfirm: [InboxItem] {
        let mine = Set(queue.compactMap(\.serverID))
        return inbox.filter { ["weight", "meal_note", "recent_meal"].contains($0.kind) && $0.date != nil && !mine.contains($0.id) && !handled.contains($0.id) }
    }

    /// Saved or dismissed here. Remembered until the Companion has dropped it, so one whose removal didn't get through
    /// never shows, or saves, a second time.
    private(set) var handled: [String] = UserDefaults.standard.stringArray(forKey: "handledInbox") ?? []

    func finish(_ id: String) {
        if !handled.contains(id) { handled.append(id) }
        saveHandled()
        Task { await dropHandled() }
    }

    private func dropHandled() async {
        guard let api = companion() else { return }
        for id in handled where inbox.contains(where: { $0.id == id }) {
            guard (try? await api.cancel(inboxID: id)) != nil else { continue }
            inbox.removeAll { $0.id == id }
        }
    }

    private func saveHandled() {
        // The inbox keeps an item 30 days; 300 is far more than arrive in that time.
        handled = Array(handled.suffix(300))
        if persists { UserDefaults.standard.set(handled, forKey: "handledInbox") }
    }

    // MARK: - What the screens ask

    func isCheckedOff(_ taskID: String) -> Bool {
        checkOffCID(taskID) != nil || inbox.contains { $0.kind == "check_off" && $0.task_id == taskID }
    }

    func checkOffCID(_ taskID: String) -> String? {
        queue.first { if case .checkOff(let id, _) = $0.change { id == taskID } else { false } }?.cid
    }

    func isPlanDone(_ itemID: String) -> Bool {
        queue.contains { if case .planDone(let id, _, _) = $0.change { id == itemID } else { false } }
            || inbox.contains { $0.kind == "plan_done" && $0.item_id == itemID }
    }

    struct Calories: Equatable {
        /// Logged in Kel Engage, as of its last sync. 0 when that was before today.
        let logged: Double
        /// Scanned food Kel Engage hasn't picked up yet.
        let onTheWay: Double
        let target: Double?
        /// The lists are from an earlier day, so today's meals logged in Kel Engage may be missing.
        let isFromEarlierDay: Bool
        var total: Double { logged + onTheWay }
        var left: Double? { target.map { $0 - total } }
    }

    /// `live`: today's calories from the shared store (eaten, target), which is current without Kel Engage open.
    func calories(today: String = ISO8601.localDay(), live: StoreToday.Calories? = nil) -> Calories {
        let health = snapshot?.health, current = health?.today == today
        let mine = Set(queue.compactMap(\.serverID))
        var onTheWay = queue.reduce(0.0) { if case .scannedFood(let food) = $1.change, food.date == today { $0 + food.calories } else { $0 } }
        onTheWay += inbox.filter { $0.kind == "scanned_food" && $0.date == today && !mine.contains($0.id) }.reduce(0) { $0 + ($1.calories ?? 0) }
        if let live { return Calories(logged: live.eaten, onTheWay: onTheWay, target: live.target, isFromEarlierDay: false) }
        return Calories(logged: current ? health?.calories?.eaten ?? 0 : 0, onTheWay: onTheWay, target: health?.calories?.target, isFromEarlierDay: !current)
    }

    /// Today's training; empty when the lists are from an earlier day (that was that day's plan).
    func plan(today: String = ISO8601.localDay()) -> [Snapshot.Health.PlanItem] {
        snapshot?.health?.today == today ? snapshot?.health?.plan ?? [] : []
    }

    // MARK: - Private

    /// 5 s, 15 s, 45 s … capped at 15 minutes.
    static func backoff(_ attempts: Int) -> TimeInterval {
        min(900, 5 * pow(3, Double(max(0, attempts - 1))))
    }

    private func scheduleRetry() {
        retryTask?.cancel()
        guard companion() != nil, let next = queue.filter({ !$0.isSent }).map(\.nextTry).min() else { return }
        retryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(1, next.timeIntervalSinceNow)))
            guard !Task.isCancelled else { return }
            await self?.flush()
        }
    }

    private func update(_ cid: String, _ change: (inout Pending) -> Void) {
        guard let index = queue.firstIndex(where: { $0.cid == cid }) else { return }
        change(&queue[index])
    }

    private func saveQueue() {
        if persists { Files.write(queue, to: Self.queueFile) }
    }
}

/// Today's screen from the shared store (derive-body.js › KEPhone.today), used once this iPhone may read it.
struct StoreToday: Decodable {
    struct Calories: Decodable, Equatable { let eaten: Double; let target: Double? }
    let todos: [Snapshot.TodoItem]
    let calories: Calories
    let plan: [Snapshot.Health.PlanItem]
    let recent: [Snapshot.Health.RecentMeal]
}
