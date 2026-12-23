import Foundation
import Observation

/// The phone's copy of Kel's documents in the shared store (IPHONE_PLAN §9, F-015, H-20261223-1). Read only until S-4:
/// the artifact's database is still the source of truth, so the phone never commits; its changes keep going through the
/// inbox (TodayStore).
///
/// One request does both jobs: `changes since 0` pages through every document the phone may read, and `changes since
/// seq` brings the copy up to date. The copy is kept in the app's own container (widgets never read it; they get small
/// summaries), readable after the first unlock so a background refresh works, and left out of iCloud backup since it can
/// be read again. If the store says this phone may not read it (Full data off, or revoked), the copy is deleted at once.
@Observable
final class StoreCopy {
    private struct Saved: Codable {
        let seq: Int
        let docs: [StoreDoc]
        let at: Date
        let complete: Bool
    }

    private(set) var docs: [String: StoreDoc] = [:]
    private(set) var seq = 0
    private(set) var updatedAt: Date?
    /// False while the first load is part way through (the screens wait for it).
    private(set) var isComplete = false
    private(set) var isRefreshing = false
    /// The store refused this phone: Settings › App in Kel Engage hasn't allowed it (or took it back).
    private(set) var notAllowed = false
    private(set) var problem: String?
    /// Goes up with every change to `docs`, so a screen works its lists out again only when something changed.
    private(set) var revision = 0

    @ObservationIgnored private let changes: (Int) async throws -> StoreChanges
    @ObservationIgnored private let isOn: () -> Bool
    @ObservationIgnored private let file: URL?

    static let fileName = "store-copy.json"
    /// About 1,400 documents in pages of 500 or 256 KB: a first load takes a handful. This only stops a runaway.
    static let maxPages = 200

    /// `changes` reads one page; `isOn` says whether there is a Companion with a device token to ask.
    init(file: URL? = URL.applicationSupportDirectory.appending(path: StoreCopy.fileName),
         isOn: @escaping () -> Bool, changes: @escaping (Int) async throws -> StoreChanges) {
        self.file = file
        self.isOn = isOn
        self.changes = changes
        if let file, let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode(Saved.self, from: data) {
            docs = Dictionary(saved.docs.map { ($0.path, $0) }, uniquingKeysWith: { $1 })
            seq = saved.seq
            updatedAt = saved.at
            isComplete = saved.complete
        }
    }

    /// Brings the copy up to date. Safe to call often: with nothing new it is one small request.
    func refresh() async {
        guard !isRefreshing, isOn() else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            try await catchUp()
        } catch CompanionAPI.StoreError.reload {
            forget()
            do { try await catchUp() } catch { handle(error) }
        } catch {
            handle(error)
        }
    }

    private func catchUp() async throws {
        var changed = false
        for _ in 0..<Self.maxPages {
            let page = try await changes(seq)
            if !page.docs.isEmpty { Self.apply(page.docs, to: &docs); changed = true }
            seq = page.seq
            if page.more != true {
                if !isComplete { isComplete = true; changed = true }
                break
            }
        }
        notAllowed = false
        problem = nil
        updatedAt = .now
        if changed { revision += 1 }
        save()
    }

    private func handle(_ error: Error) {
        if error as? CompanionAPI.StoreError == .notAllowed {
            forget()
            notAllowed = true
            problem = nil
        } else {
            problem = error.localizedDescription
            save() // keeps the pages that did arrive, and their place in the list
        }
    }

    /// Deletes the copy (this phone may no longer read the store, or the store was restored).
    func forget() {
        docs = [:]
        seq = 0
        isComplete = false
        updatedAt = nil
        revision += 1
        if let file { try? FileManager.default.removeItem(at: file) }
    }

    /// Each document arrives in its latest state; a deleted one (an old briefing) leaves the copy.
    static func apply(_ page: [StoreDoc], to docs: inout [String: StoreDoc]) {
        for doc in page {
            if doc.deleted == true || doc.data == nil { docs[doc.path] = nil } else { docs[doc.path] = doc }
        }
    }

    /// The state the web app's rules take: one list per collection, each document with its id, and `meta` from
    /// meta/settings (IPHONE_PLAN §9.4). Lists the rules expect are there even when empty.
    func state() -> [String: JSONValue] { Self.state(from: docs) }

    static func state(from docs: [String: StoreDoc]) -> [String: JSONValue] {
        var lists: [String: [(String, JSONValue)]] = [:]
        var meta: JSONValue = .null
        for doc in docs.values {
            guard var object = doc.data?.object else { continue }
            if object["id"] == nil { object["id"] = .string(doc.id) }
            if doc.path == "meta/settings" { meta = .object(object); continue }
            if doc.collection == "meta" { continue }
            lists[doc.collection, default: []].append((doc.id, .object(object)))
        }
        var state: [String: JSONValue] = ["meta": meta]
        for name in ["groups", "projects", "tasks", "waiting", "docs", "changes", "log"] { state[name] = .array([]) }
        for (name, items) in lists { state[name] = .array(items.sorted { $0.0 < $1.0 }.map(\.1)) }
        return state
    }

    /// For previews: empty, never asks.
    static var preview: StoreCopy { StoreCopy(file: nil, isOn: { false }) { _ in throw CompanionAPI.StoreError.notAllowed } }

    private func save() {
        guard let file else { return }
        let saved = Saved(seq: seq, docs: docs.values.sorted { $0.path < $1.path }, at: updatedAt ?? .now, complete: isComplete)
        guard let data = try? JSONEncoder().encode(saved) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        #if os(iOS)
        try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try? data.write(to: file, options: .atomic)
        #endif
        var url = file
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }
}
