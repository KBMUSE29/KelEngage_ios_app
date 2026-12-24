import Foundation
import Observation

/// The phone's copy of Kel's documents in the shared store (IPHONE_PLAN §9, F-015, H-20261223-1). Read only until the
/// switch (S-4): while the artifact's database is the source of truth the phone never commits, and its changes go through
/// the inbox (TodayStore). Once the web app marks the switch (`meta/settings` › `store.switched`, H-20261223-2), `save`
/// commits the ops Kel Engage's own rules give for a tap.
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

    /// A save is on its way (the buttons wait for it).
    private(set) var isSaving = false
    /// POST /api/store/commit. Nil in previews and read-only tests.
    @ObservationIgnored var commit: ((_ cid: String, _ schema: Int, _ ops: [JSONValue]) async throws -> StoreCommitReply)?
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
        for name in ["groups", "projects", "tasks", "waiting", "docs", "changes", "log", "entries", "plan", "recipes", "mind",
                     "briefings", "dismissed", "history", "days"] { state[name] = .array([]) }
        for (name, items) in lists { state[name] = .array(items.sorted { $0.0 < $1.0 }.map(\.1)) }
        return state
    }

    // MARK: - Saving (S-4)

    /// What a tap asks for. The rules decide the ops; the phone never builds one itself.
    enum Save: Equatable {
        case checkOff(String), received(String), nudged(String), snooze(String, days: Int)
        /// The day's first finished play of a Mind game (game id, score); later plays are practice and save nothing.
        case mindScore(String, score: Int, max: Int? = nil)
        /// Logger and Today: what used to wait in the inbox for Engage web, now saved as Engage web saves it.
        case addTodo(title: String, top: Bool)
        /// A weigh-in. `confirm` saves it even when it is a big jump from the nearest one (+ Weight's Save Anyway).
        case weight(value: Double, unit: String, date: String, note: String = "", confirm: Bool = false)
        /// + Meal › Enter by hand: what was eaten with Kel's own numbers (as typed; the rules read them).
        case typedMeal(TypedMeal)
        /// Estimate with AI: the draft Kel reviewed, saved when he taps Save.
        case estimatedMeal(EstimatedMeal)
        /// + Exercise: rows as `KEPhone.exercise` made them, one entry each.
        case exercise(date: String, rows: [JSONValue])
        case editWeight(String, value: String, note: String, confirm: Bool)
        case editExercise(String, ExerciseEdit)
        case recentMeal(key: String, date: String)
        case planDone(String)
        case scannedFood(ScannedFood)
        case editMeal(String, MealEdit)
        case deleteEntry(String), restoreEntry(String)
        /// Soul: Working on (add, or set to done / dropped / active) and today's practice.
        case soulFocusAdd(String), soulFocusSet(String, status: String), practice(Bool)

        struct TypedMeal: Codable, Equatable {
            var description: String, calories: String, protein: String, carbs: String, fat: String, date: String
        }
        struct ExerciseEdit: Codable, Equatable {
            var activity: String, minutes: String, calories: String, distance: String, note: String
        }
        struct MealEdit: Codable, Equatable {
            var description: String, calories: Double, protein: Double, carbs: Double, fat: Double
            /// The items as edited; nil when the sheet didn't show them.
            var items: [MealItem]? = nil
            var as_recipe: Bool = false
        }
        /// What Estimate with AI saves: the reviewed draft (numbers as typed), and the answer as it came.
        struct EstimatedMeal: Codable, Equatable {
            var description: String, date: String
            var calories: String, protein: String, carbs: String, fat: String
            var items: [MealItem]
            var raw: JSONValue?
            var as_recipe = false
            var recipe_id: String? = nil
        }
        /// One line of a meal (KH's MealItem): p, c, f are protein, carbs and fat in grams.
        struct MealItem: Codable, Equatable, Identifiable, Hashable {
            var name: String
            var quantity: String
            var calories: Double?
            var p: Double?, c: Double?, f: Double?
            var foodId: String? = nil
            var id: String { name + "|" + quantity + "|" + String(calories ?? -1) }
        }

        /// The store save for a change Today used to send through the inbox; nil for a meal note, which needs Engage
        /// web's estimate (never-happen #5) and so still goes through the inbox.
        init?(_ change: Change) {
            switch change {
            case .addTodo(let title, let top): self = .addTodo(title: title, top: top)
            case .checkOff(let id, _): self = .checkOff(id)
            // The sheet checked for a jump before it closed, so this one is saved as it is.
            case .weight(let value, let unit, let date): self = .weight(value: value, unit: unit, date: date, confirm: true)
            case .recentMeal(let key, _, _, let date): self = .recentMeal(key: key, date: date)
            case .planDone(let id, _, _): self = .planDone(id)
            case .scannedFood(let food): self = .scannedFood(food)
            case .mealNote: return nil
            }
        }

        var kind: String {
            switch self {
            case .checkOff: "check_off"
            case .received: "received"
            case .nudged: "nudged"
            case .snooze: "snooze"
            case .mindScore: "mind_score"
            case .addTodo: "add_todo"
            case .weight: "weight"
            case .recentMeal: "recent_meal"
            case .planDone: "plan_done"
            case .scannedFood: "scanned_food"
            case .editMeal: "edit_meal"
            case .typedMeal: "typed_meal"
            case .estimatedMeal: "estimated_meal"
            case .exercise: "exercise"
            case .editWeight: "edit_weight"
            case .editExercise: "edit_exercise"
            case .deleteEntry: "delete_entry"
            case .restoreEntry: "restore_entry"
            case .soulFocusAdd: "soul_focus_add"
            case .soulFocusSet: "soul_focus_set"
            case .practice: "practice"
            }
        }
        var id: String {
            switch self {
            case .checkOff(let id), .received(let id), .nudged(let id), .snooze(let id, _), .mindScore(let id, _, _),
                 .planDone(let id), .editMeal(let id, _), .deleteEntry(let id), .restoreEntry(let id), .soulFocusSet(let id, _),
                 .editWeight(let id, _, _, _), .editExercise(let id, _): id
            case .addTodo, .weight, .recentMeal, .scannedFood, .soulFocusAdd, .practice, .typedMeal, .estimatedMeal, .exercise: ""
            }
        }
        /// What the save carries beyond an id.
        var data: JSONValue? {
            func json(_ value: some Encodable) -> JSONValue? {
                (try? JSONEncoder().encode(value)).flatMap { try? JSONDecoder().decode(JSONValue.self, from: $0) }
            }
            switch self {
            case .addTodo(let title, let top): return .object(["title": .string(title), "top": .bool(top)])
            case .weight(let value, let unit, let date, let note, let confirm):
                return .object(["value": .number(value), "unit": .string(unit), "date": .string(date), "note": .string(note),
                                "check": .bool(true), "confirm": .bool(confirm)])
            case .typedMeal(let meal): return json(meal)
            case .estimatedMeal(let meal): return json(meal)
            case .exercise(let date, let rows):
                return .object(["date": .string(date), "rows": .array(rows), "ids": .array(rows.map { _ in .string(UUID().uuidString.lowercased()) })])
            case .editWeight(_, let value, let note, let confirm): return .object(["value": .string(value), "note": .string(note), "confirm": .bool(confirm)])
            case .editExercise(_, let edit): return json(edit)
            case .recentMeal(let key, let date): return .object(["key": .string(key), "date": .string(date)])
            case .scannedFood(let food): return json(food)
            case .editMeal(_, let edit): return json(edit)
            case .soulFocusAdd(let text): return .object(["text": .string(text)])
            case .soulFocusSet(_, let status): return .object(["status": .string(status)])
            case .practice(let on): return .object(["on": .bool(on)])
            default: return nil
            }
        }
        /// The id of the document a new-document save makes: an entry's is a UUID, as Engage web makes them.
        var newID: String? {
            switch self {
            case .addTodo: StoreCopy.newID("t")
            case .editMeal(_, let edit) where edit.as_recipe: StoreCopy.newID("rc")
            case .soulFocusAdd: StoreCopy.newID("sf")
            case .weight, .recentMeal, .planDone, .scannedFood, .typedMeal, .estimatedMeal, .exercise: UUID().uuidString.lowercased()
            default: nil
            }
        }
        /// After a 409 the rules run again on the newer copy. Not for an edit: what Kel typed is never put over a newer
        /// version (never-happen #2); he sees the newer one and edits again.
        var retriesOnConflict: Bool {
            switch self {
            case .editMeal, .editWeight, .editExercise: false
            default: true
            }
        }
    }

    enum SaveError: LocalizedError, Equatable {
        case notSwitched, readOnly, notLoaded, offline, rules(String)
        /// A weigh-in far from the nearest one: shown with Save Anyway.
        case confirm(String)
        var errorDescription: String? {
            switch self {
            case .rules(let message), .confirm(let message): message
            case .offline: "Saving needs a connection. Nothing was changed."
            case .notSwitched: "Saving from the iPhone starts when Kel Engage switches to the shared store. Until then, change this in Kel Engage."
            case .readOnly: "Kel Engage is read only right now."
            case .notLoaded: "Kel Engage's lists haven't loaded yet."
            }
        }
    }

    /// The rules' answer for a save (derive-actions.js › KEPhone.save).
    struct SavePlan: Decodable {
        let ops: [JSONValue]
        let switched: Bool
        let schema: Int
        let note: String
        /// Something Kel can fix ("That weight is outside 80 to 500 lb…"); nothing is saved.
        var problem: String? = nil
        /// The problem is a weigh-in jump Kel may confirm.
        var confirm: Bool? = nil
    }

    /// True once the web app has marked the switch: the store is the source of truth and the phone may save.
    var isSwitched: Bool {
        if case .string(let at)? = docs["meta/settings"]?.data?.object?["store"]?.object?["switched"] { return !at.isEmpty }
        return false
    }

    /// Saves one tap straight to the store: catches up, asks the rules for the ops on the fresh copy, adds each
    /// document's version, and commits them all or none. If something changed elsewhere first (409), it reads again and
    /// tries once more: every save here is a tap whose intent still holds on the newer copy (never text Kel typed).
    /// Returns the rules' note ("Next: …"), or nil when there was nothing to change. Never saves offline.
    @discardableResult
    func save(_ request: Save, today: String = ISO8601.localDay(), now: Date = .now) async throws -> String? {
        guard let commit else { throw SaveError.notSwitched }
        isSaving = true
        defer { isSaving = false }
        await refresh()
        // The catch-up failed, so nothing was sent: the caller may keep the change for later (Today's inbox).
        if problem != nil { throw SaveError.offline }
        for attempt in 0..<2 {
            guard isComplete else { throw SaveError.notLoaded }
            guard isSwitched else { throw SaveError.notSwitched }
            let plan = try plan(request, today: today, now: now)
            guard !plan.ops.isEmpty else { return nil }
            let ops = withVersions(plan.ops)
            do {
                _ = try await commit(Self.newCID(), plan.schema, ops)
                await refresh()
                return plan.note
            } catch CompanionAPI.StoreError.conflict where attempt == 0 && request.retriesOnConflict {
                await refresh()
            } catch CompanionAPI.StoreError.reload {
                forget()
                await refresh()
                throw CompanionAPI.StoreError.reload
            } catch CompanionAPI.StoreError.notAllowed {
                handle(CompanionAPI.StoreError.notAllowed)
                throw CompanionAPI.StoreError.notAllowed
            }
        }
        throw CompanionAPI.StoreError.conflict
    }

    func plan(_ request: Save, today: String, now: Date) throws -> SavePlan {
        let plan = try Self.plan(request, state: state(), revision: revision, today: today, now: now)
        if plan.ops.isEmpty && plan.note == "read only" { throw SaveError.readOnly }
        if let problem = plan.problem { throw plan.confirm == true ? SaveError.confirm(problem) : SaveError.rules(problem) }
        return plan
    }

    /// The rules' ops for a save on a given state (derive-actions.js › KEPhone.save).
    static func plan(_ request: Save, state: [String: JSONValue], revision: Int, today: String, now: Date) throws -> SavePlan {
        var arg: [String: JSONValue] = ["kind": .string(request.kind), "id": .string(request.id),
                                        "now": .string(isoTime(now)), "log_id": .string(newID("l"))]
        if case .snooze(_, let days) = request { arg["days"] = .number(Double(days)) }
        if case .mindScore(_, let score, let max) = request {
            arg["days"] = .number(Double(score))
            if let max { arg["data"] = .object(["max": .number(Double(max))]) }
        }
        if let data = request.data { arg["data"] = data }
        if let id = request.newID { arg["new_id"] = .string(id) }
        let json = String(decoding: try JSONEncoder().encode(arg), as: UTF8.self)
        return try Rules.shared.derive("save", state: state, revision: revision, today: today, arg: json, as: SavePlan.self)
    }

    /// Each op carries the version the phone read (the store refuses a stale one); a new document carries none.
    func withVersions(_ ops: [JSONValue]) -> [JSONValue] {
        ops.map { op in
            guard var o = op.object, case .string(let path)? = o["path"], let version = docs[path]?.version else { return op }
            o["if_version"] = .number(Double(version))
            return .object(o)
        }
    }

    static func newCID() -> String { "ios-" + UUID().uuidString }
    /// Ids as the web app makes them (prefix, time in base 36, a few random letters), marked as the iPhone's.
    static func newID(_ prefix: String) -> String {
        let time = String(Int(Date.now.timeIntervalSince1970 * 1000), radix: 36)
        let random = String(UUID().uuidString.lowercased().filter(\.isLetter).prefix(5))
        return "\(prefix)-i\(time)\(random)"
    }
    static func isoTime(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: date)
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
