import Foundation
import Observation
import Security

/// Everything the watch knows: the pairing token, the last snapshot (cached so the app opens instantly offline),
/// and the queue of changes on their way to the Companion (docs/watch-companion-design.md §4).
@Observable
final class WatchStore {
    enum Server: String, Codable, CaseIterable {
        case production, staging
        var url: URL { self == .staging ? CompanionAPI.staging : CompanionAPI.production }
        var label: String { self == .staging ? "Staging" : "Kel Engage" }
    }

    /// A change the watch asked for. `serverID` is set once the Companion took it; it then waits in the server inbox
    /// until the phone app applies it, and is dropped from here when the inbox no longer lists it.
    struct Pending: Codable, Identifiable, Equatable {
        let cid: String
        let change: Change
        let created: Date
        var attempts = 0
        var nextTry: Date
        var serverID: String?
        var lastError: String?
        /// The Companion saved it to the shared store: it's done, and goes with the next lists.
        var applied: Bool?
        var id: String { cid }
        var isSent: Bool { serverID != nil }
    }

    private(set) var server: Server
    private(set) var token: String?
    private(set) var snapshot: Snapshot?
    private(set) var inbox: [InboxItem] = []
    private(set) var fetchedAt: Date?
    private(set) var queue: [Pending] = []
    private(set) var isRefreshing = false
    var lastError: String?

    var isPaired: Bool { token != nil }
    private var api: CompanionAPI { CompanionAPI(baseURL: server.url, token: token) }

    init() {
        server = Self.startingServer()
        token = WatchKeychain.token(for: server)
        if let cache: Cache = Files.read("cache.json"), cache.server == server {
            snapshot = cache.snapshot
            inbox = cache.inbox
            fetchedAt = cache.fetchedAt
        }
        queue = Files.read("queue.json") ?? []
    }

    /// Always Kel Engage. Until build 22 a button in More could switch to staging, which had no way back without a second pairing:
    /// forgetting that choice brings such a watch home, with the key it already has.
    static func startingServer(_ defaults: UserDefaults = .standard) -> Server {
        defaults.removeObject(forKey: "server")
        #if DEBUG
        // For development: launch with `-server staging`.
        return Server(rawValue: defaults.string(forKey: "server") ?? "") ?? .production
        #else
        return .production
        #endif
    }

    // MARK: - Pairing

    func pair(code: String) async -> String? {
        let digits = code.filter(\.isNumber)
        guard digits.count == 6 else { return "Enter the 6 digits from the work page." }
        do {
            let newToken = try await CompanionAPI(baseURL: server.url, token: nil).claim(code: digits, name: "Kel's Watch")
            WatchKeychain.set(newToken, for: server)
            token = newToken
            await refresh()
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// Forgets the token and everything read with it. Revoke the device on the work page as well.
    func unpair() {
        WatchKeychain.set(nil, for: server)
        token = nil
        snapshot = nil
        inbox = []
        fetchedAt = nil
        queue = []
        saveQueue()
        Files.remove("cache.json")
        publishComplication()
    }

    // MARK: - Reading

    func refresh() async {
        guard isPaired, !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        await send()
        do {
            let state = try await api.state(today: ISO8601.localDay())
            snapshot = Self.newest(snapshot, fetched: state.snapshot)
            inbox = state.inbox
            fetchedAt = .now
            lastError = nil
            // A sent change the inbox no longer lists has been applied (or dismissed) on the phone.
            let waiting = Set(state.inbox.map(\.id))
            queue.removeAll { $0.isSent && !waiting.contains($0.serverID ?? "") }
            saveQueue()
            Files.write(Cache(server: server, snapshot: snapshot, inbox: inbox, fetchedAt: fetchedAt), to: "cache.json")
            publishComplication()
        } catch CompanionAPI.APIError.unauthorized {
            unpair()
            lastError = CompanionAPI.APIError.unauthorized.errorDescription
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// The Companion's lists are only as new as the last time Engage web was open, so ones the iPhone sent since stay.
    static func newest(_ mine: Snapshot?, fetched: Snapshot?) -> Snapshot? {
        guard let mine, let fetched else { return fetched ?? mine }
        return (fetched.at ?? "") >= (mine.at ?? "") ? fetched : mine
    }

    /// The lists as the iPhone last fetched them, when newer than the watch's and for the same Companion.
    func applyFromPhone(_ push: WatchPush) {
        guard isPaired, push.host == server.url.host(), (push.snapshot.at ?? "") > (snapshot?.at ?? "") else { return }
        snapshot = push.snapshot
        inbox = push.inbox
        Files.write(Cache(server: server, snapshot: snapshot, inbox: inbox, fetchedAt: fetchedAt), to: "cache.json")
        publishComplication()
    }

    // MARK: - Changes

    /// Queues a change and tries to send it straight away. Returns its client id (for Undo).
    @discardableResult
    func enqueue(_ change: Change) -> String {
        // A check-off waits out its Undo: once sent it's saved for good.
        let wait: TimeInterval = if case .checkOff = change { Self.undoTime } else { 0 }
        let pending = Pending(cid: UUID().uuidString, change: change, created: .now, nextTry: .now.addingTimeInterval(wait))
        queue.append(pending)
        saveQueue()
        publishComplication()
        if wait > 0 { scheduleRetry() } else { Task { await flush() } }
        return pending.cid
    }

    /// How long Undo shows after a check-off, and a little more.
    static let undoTime: TimeInterval = 3.5

    /// Sends what is due, then reads the lists again if something was saved, so the next step shows.
    func flush() async {
        if await send() { await refresh() }
    }

    /// The app is leaving the screen: send now what was waiting out its Undo, while the watch still lets it.
    func sendBeforeLeaving() {
        guard queue.contains(where: { !$0.isSent && $0.attempts == 0 }) else { return }
        for item in queue where !item.isSent && item.attempts == 0 { update(item.cid) { $0.nextTry = .now } }
        ProcessInfo.processInfo.performExpiringActivity(withReason: "Sending changes") { expired in
            guard !expired else { return }
            let done = DispatchSemaphore(value: 0)
            Task { @MainActor in await self.flush(); done.signal() }
            _ = done.wait(timeout: .now() + 20)
        }
    }

    /// Sends every queued change that is due, oldest first. True when one was saved to the shared store.
    @discardableResult
    private func send() async -> Bool {
        guard isPaired else { return false }
        var saved = false
        for item in queue where !item.isSent && item.nextTry <= .now {
            // Undone while an earlier one was being sent.
            guard queue.contains(where: { $0.cid == item.cid }) else { continue }
            do {
                let echoed = try await api.post(item.change, cid: item.cid, liveToday: ISO8601.localDay())
                update(item.cid) { $0.serverID = echoed.id; $0.applied = echoed.applied; $0.lastError = nil }
                if echoed.applied == true { saved = true }
            } catch CompanionAPI.APIError.unauthorized {
                unpair()
                lastError = CompanionAPI.APIError.unauthorized.errorDescription
                return false
            } catch CompanionAPI.APIError.rejected(let status, _) {
                // Retrying can't help; drop it and say why (design §4).
                queue.removeAll { $0.cid == item.cid }
                lastError = "\(item.change.summary) was refused (\(status))."
            } catch {
                update(item.cid) {
                    $0.attempts += 1
                    $0.nextTry = .now.addingTimeInterval(Self.backoff($0.attempts))
                    $0.lastError = error.localizedDescription
                }
            }
        }
        saveQueue()
        scheduleRetry()
        return saved
    }

    /// Undo / Cancel: drops a change still on the watch, or deletes it from the inbox if it was sent.
    func cancel(_ cid: String) async {
        guard let item = queue.first(where: { $0.cid == cid }), item.applied != true else { return }
        if let serverID = item.serverID {
            do { try await api.cancel(inboxID: serverID) } catch { lastError = error.localizedDescription; return }
        }
        queue.removeAll { $0.cid == cid }
        saveQueue()
        publishComplication()
    }

    // MARK: - What the screens ask

    /// A task checked off here that the phone hasn't applied yet (shown struck through with a clock).
    func isCheckedOff(_ taskID: String) -> Bool {
        queue.contains { if case .checkOff(let id, _) = $0.change { id == taskID } else { false } }
            || inbox.contains { $0.kind == "check_off" && $0.task_id == taskID }
    }

    func isPlanDone(_ itemID: String) -> Bool {
        queue.contains { if case .planDone(let id, _, _) = $0.change { id == itemID } else { false } }
            || inbox.contains { $0.kind == "plan_done" && $0.item_id == itemID }
    }

    /// Checked off here and handed over, but not in Kel Engage yet.
    func isWaitingForPhone(_ taskID: String) -> Bool { inbox.contains { $0.kind == "check_off" && $0.task_id == taskID } }

    func pendingCID(forCheckOff taskID: String) -> String? {
        queue.first { if case .checkOff(let id, _) = $0.change { id == taskID } else { false } }?.cid
    }

    // MARK: - Private

    /// 5 s, 15 s, 45 s … capped at 15 minutes.
    static func backoff(_ attempts: Int) -> TimeInterval {
        min(900, 5 * pow(3, Double(max(0, attempts - 1))))
    }

    @ObservationIgnored private var retryTask: Task<Void, Never>?

    private func scheduleRetry() {
        retryTask?.cancel()
        guard let next = queue.filter({ !$0.isSent }).map(\.nextTry).min() else { return }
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

    private func saveQueue() { Files.write(queue, to: "queue.json") }

    /// Keeps the watch-face complications in step with what the app shows.
    private func publishComplication() {
        ComplicationSummary(snapshot: snapshot, isCheckedOff: isCheckedOff).publish()
    }

    private struct Cache: Codable {
        let server: Server
        let snapshot: Snapshot?
        let inbox: [InboxItem]
        let fetchedAt: Date?
    }
}

/// The device token lives only in the watch's keychain, one per server.
enum WatchKeychain {
    private static let service = "com.kellin.KelEngageWatch"

    static func token(for server: WatchStore.Server) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: server.rawValue,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func set(_ token: String?, for server: WatchStore.Server) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: server.rawValue,
        ]
        SecItemDelete(query as CFDictionary)
        guard let token, !token.isEmpty else { return }
        var attributes = query
        attributes[kSecValueData as String] = Data(token.utf8)
        // Readable after first unlock, so a background refresh can use it (design §3).
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(attributes as CFDictionary, nil)
    }
}
