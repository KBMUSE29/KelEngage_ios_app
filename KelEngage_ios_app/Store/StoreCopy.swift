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
    /// Never the same in two copies: the rules cache the state by it.
    private(set) var revision = StoreCopy.nextRevision() { didSet { onChange?() } }
    /// Called after every change to the lists, so the watch gets them (`AppSync`).
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored private static var lastRevision = 0
    private static func nextRevision() -> Int { lastRevision += 1; return lastRevision }

    /// New entries saved here and not yet in the store, oldest first. The screens show and count them.
    private(set) var waiting: [WaitingSave] = []
    private(set) var isSending = false
    /// Waiting entries deleted here, kept for Undo.
    @ObservationIgnored private var dropped: [String: WaitingSave] = [:]
    @ObservationIgnored private var retry: Task<Void, Never>?

    /// A save is on its way (the buttons wait for it).
    private(set) var isSaving = false
    /// POST /api/store/commit. Nil in previews and read-only tests.
    @ObservationIgnored var commit: ((_ cid: String, _ schema: Int, _ ops: [JSONValue]) async throws -> StoreCommitReply)?
    @ObservationIgnored private let changes: (Int) async throws -> StoreChanges
    @ObservationIgnored private let isOn: () -> Bool
    @ObservationIgnored private let file: URL?
    /// Beside the copy but its own file: forgetting the copy never loses an entry that wasn't sent (never-happen #1).
    private var waitingFile: URL? { file?.deletingPathExtension().appendingPathExtension("waiting.json") }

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
        if let waitingFile, let data = try? Data(contentsOf: waitingFile) {
            if let saved = try? JSONDecoder().decode([WaitingSave].self, from: data) {
                waiting = saved
            } else {
                // Never written over: set aside so it can still be recovered.
                try? FileManager.default.moveItem(at: waitingFile, to: waitingFile.appendingPathExtension("unread-\(Int(Date.now.timeIntervalSince1970))"))
            }
        }
    }

    /// Brings the copy up to date. Safe to call often: with nothing new it is one small request.
    func refresh() async {
        guard !isRefreshing, isOn() else { return }
        isRefreshing = true
        defer { isRefreshing = false; retryLater() }
        do {
            try await catchUp()
            await sendWaiting()
        } catch CompanionAPI.StoreError.reload {
            forget()
            do { try await catchUp(); await sendWaiting() } catch { handle(error) }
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
        if changed { revision = Self.nextRevision() }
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
        revision = Self.nextRevision()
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
    func state() -> [String: JSONValue] {
        guard !waiting.isEmpty else { return Self.state(from: docs) }
        // What waits to be sent already shows and counts.
        return Self.state(from: waiting.reduce(docs) { $1.applied(to: $0) })
    }

    static func state(from docs: [String: StoreDoc]) -> [String: JSONValue] {
        var lists: [String: [(String, JSONValue)]] = [:]
        var meta: JSONValue = .null
        for doc in docs.values {
            guard var object = doc.data?.object else { continue }
            if object["id"] == nil { object["id"] = .string(doc.id) }
            if doc.path == "meta/settings" { meta = .object(object); continue }
            // Pictures sent with feedback are big, and no rule reads them.
            if doc.collection == "meta" || doc.collection == "feedback_pictures" { continue }
            lists[doc.collection, default: []].append((doc.id, .object(object)))
        }
        var state: [String: JSONValue] = ["meta": meta]
        for name in ["groups", "projects", "tasks", "waiting", "docs", "changes", "log", "entries", "plan", "recipes", "mind",
                     "briefings", "dismissed", "history", "days", "feedback"] { state[name] = .array([]) }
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
        /// A checklist step set to done or not (not flipped, so a repeat changes nothing).
        case checkStep(task: String, item: String, done: Bool)
        /// Soul: Working on (add, or set to done / dropped / active) and today's practice.
        case soulFocusAdd(String), soulFocusSet(String, status: String), practice(Bool)
        /// Training plan, recipe and Card Palace changes (PlanSaves.swift, derive-plan.js).
        case change(StoreChange)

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
            case .checkStep: "check_step"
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
            case .change(let change): change.kind
            }
        }
        var id: String {
            switch self {
            case .checkOff(let id), .received(let id), .nudged(let id), .snooze(let id, _), .mindScore(let id, _, _),
                 .planDone(let id), .editMeal(let id, _), .deleteEntry(let id), .restoreEntry(let id), .soulFocusSet(let id, _),
                 .editWeight(let id, _, _, _), .editExercise(let id, _): id
            case .checkStep(let task, _, _): task
            case .change(let change): change.id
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
            case .checkStep(_, let item, let done): return .object(["item": .string(item), "done": .bool(done)])
            case .soulFocusAdd(let text): return .object(["text": .string(text)])
            case .soulFocusSet(_, let status): return .object(["status": .string(status)])
            case .practice(let on): return .object(["on": .bool(on)])
            case .change(let change): return change.data
            default: return nil
            }
        }
        /// The id of the document a new-document save makes: an entry's is a UUID, as Engage web makes them.
        var newID: String? {
            switch self {
            case .addTodo: StoreCopy.newID("t")
            case .editMeal(_, let edit) where edit.as_recipe: StoreCopy.newID("rc")
            case .soulFocusAdd: StoreCopy.newID("sf")
            case .change(let change): change.newID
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
        /// An edit or delete of an entry that hasn't reached the store.
        case stillWaiting
        /// Kept on this iPhone, but the store said no.
        case refused(String)
        case notKept
        /// A weigh-in far from the nearest one: shown with Save Anyway.
        case confirm(String)
        var errorDescription: String? {
            switch self {
            case .rules(let message), .confirm(let message): message
            case .offline: "Saving needs a connection. Nothing was changed."
            case .stillWaiting: "This entry hasn't reached Kel Engage yet. Change it once it's sent. Nothing was changed."
            case .refused(let why): "It's kept on this iPhone, but Kel Engage didn't take it. \(why)"
            case .notKept: "This iPhone couldn't store the entry, so it wasn't saved. Free up some space and try again."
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
        if case .deleteEntry(let id) = request, try dropWaiting("entries/" + id) { return "Deleted" }
        if case .restoreEntry(let id) = request, try bringBack("entries/" + id) { return "Restored" }
        // A check-off that never left this iPhone is simply taken back.
        if case .change(let change) = request, change.kind == "uncheck",
           let item = waiting.first(where: { $0.isCheckOff && !$0.tried && $0.replay?.kind == .checkOff && $0.replay?.id == change.id }) {
            cancelWaiting(item.id)
            return "Back on your list"
        }
        // So is a workout's Done whose entry is still here.
        if case .change(let change) = request, change.kind == "plan_undone", isComplete,
           let undone = try? plan(request, today: today, now: now), let path = undone.ops.first.flatMap(WaitingSave.path),
           waiting.contains(where: { $0.paths.contains(path) }) {
            guard try dropWaiting(path) else { throw SaveError.stillWaiting }
            return undone.note
        }
        if request.canWait { return try await keepThenSend(request, today: today, now: now) }
        isSaving = true
        defer { isSaving = false }
        await refresh()
        if !request.id.isEmpty, waiting.contains(where: { $0.docs.contains { $0.id == request.id } }) { throw SaveError.stillWaiting }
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

    // MARK: - New entries, kept here first

    /// Writes the entry to this iPhone, then sends it. Whatever happens after that (no signal, a lost answer, the app
    /// closed), it is here until the store has it.
    private func keepThenSend(_ request: Save, today: String, now: Date) async throws -> String? {
        guard isComplete else { throw SaveError.notLoaded }
        guard isSwitched else { throw SaveError.notSwitched }
        let logID = Self.newID("l")
        let plan = try plan(request, today: today, now: now, logID: logID)
        guard !plan.ops.isEmpty else { return nil }
        var replay: WaitingSave.Replay?
        switch request {
        case .checkOff(let id): replay = .init(kind: .checkOff, id: id, today: today, now: now, logID: logID)
        case .checkStep(let task, let step, let done):
            replay = .init(kind: .checkStep, id: task, today: today, now: now, logID: logID, item: step, done: done)
        case .planDone(let id): replay = .init(kind: .planDone, id: id, today: today, now: now, logID: logID)
        case .change(let change) where change.kind == "plan_watch":
            replay = .init(kind: .planWatch, id: change.id, today: today, now: now, logID: logID)
        default: break
        }
        // Only a check-off may change documents that exist (its ops are made again on the latest copy before it's sent);
        // anything else that waits must be new, so nothing newer can be written over.
        guard replay?.kind == .checkOff || replay?.kind == .checkStep || plan.ops.allSatisfy({ op in
            guard let path = WaitingSave.path(op) else { return false }
            return op.object?["op"] == .string("set") && docs[path] == nil
        }) else { throw SaveError.rules("That can't be saved as a new entry.") }
        let item = WaitingSave(id: Self.newCID(), schema: plan.schema, ops: plan.ops,
                               label: request.waitingLabel(waiting.reduce(docs) { $1.applied(to: $0) }), replay: replay)
        try setWaiting(waiting + [item])
        await refresh()
        // Another refresh was under way and may have passed this one by.
        while isRefreshing { try? await Task.sleep(for: .milliseconds(50)) }
        if problem == nil, isComplete, let left = waiting.first(where: { $0.id == item.id }), !left.tried, left.refusal == nil { await refresh() }
        guard let left = waiting.first(where: { $0.id == item.id }) else { return plan.note }
        if let refusal = left.refusal { throw SaveError.refused(refusal) }
        return "Saved on this iPhone. It sends when you're back online."
    }

    /// Sends what waits, oldest first, right after a catch-up (so an entry whose answer got lost is seen to be there).
    private func sendWaiting() async {
        guard !isSending, isComplete, isSwitched, let commit, !waiting.isEmpty else { return }
        isSending = true
        defer { isSending = false }
        var sent = false
        loop: for id in waiting.map(\.id) {
            guard var item = waiting.first(where: { $0.id == id }) else { continue }   // deleted meanwhile
            if item.isIn(docs) { finish(id); continue }
            if !item.tried {
                switch madeAgain(item) {
                case .send(let fresh): item = fresh
                case .alreadyDone: finish(id); continue
                case .refused(let why): update(id) { $0.refusal = why }; continue
                }
            }
            item.tried = true
            // Exactly what is about to be sent goes on disk first, so a repeat is the same change.
            update(id) { $0 = item }
            do {
                let reply = try await commit(item.cid ?? id, item.schema, item.ops)
                let versions = Dictionary(reply.results.map { ($0.path, $0.version) }, uniquingKeysWith: { $1 })
                docs = item.applied(to: docs, versions: versions)
                save()
                finish(id)
                sent = true
            } catch CompanionAPI.APIError.rejected(let status, _) {
                update(id) { $0.tried = false; $0.refusal = "Kel Engage refused it (\(status))." }
            } catch CompanionAPI.StoreError.newerSchema {
                update(id) { $0.tried = false; $0.refusal = CompanionAPI.StoreError.newerSchema.localizedDescription }
            } catch CompanionAPI.StoreError.conflict {
                try? await catchUp()
                if item.isIn(docs) {
                    finish(id)
                } else if item.isCheckOff {
                    update(id) { $0.tried = false }   // the to-do changed elsewhere: asked again on the newer copy
                    sent = true
                } else {
                    update(id) { $0.tried = false; $0.refusal = "Kel Engage refused it (409)." }
                }
            } catch CompanionAPI.StoreError.notAllowed {
                update(id) { $0.tried = false }
                handle(CompanionAPI.StoreError.notAllowed)
                break loop
            } catch CompanionAPI.StoreError.reload {
                update(id) { $0.tried = false }
                forget()
                break loop
            } catch {
                break loop   // no clear answer: sent again as it is, later
            }
        }
        if sent { try? await catchUp() }
    }

    private enum MadeAgain { case send(WaitingSave), alreadyDone, refused(String) }

    /// Just before the first try, asks the rules again on what the store has now: done elsewhere meanwhile means there is
    /// nothing to send, and a check-off gets ops (and versions) for the latest copy.
    private func madeAgain(_ item: WaitingSave) -> MadeAgain {
        guard let replay = item.replay else { return .send(item) }
        Self.sendRevision -= 1
        let late = Date.now.timeIntervalSince(item.created) > 60
        let plan: SavePlan
        do {
            plan = try Self.plan(replay.request, state: Self.state(from: docs), revision: Self.sendRevision, today: replay.today,
                                 now: replay.now, logID: replay.logID, sent: late ? .now : nil)
        } catch {
            return item.isCheckOff ? .refused(error.localizedDescription) : .send(item)
        }
        if plan.note == "read only" { return .refused(CompanionAPI.StoreError.newerSchema.localizedDescription) }
        guard item.isCheckOff else {
            // Training: the entry made at the tap is sent, even when the plan has moved on since.
            return plan.ops.isEmpty && plan.problem == nil ? .alreadyDone : .send(item)
        }
        if let problem = plan.problem { return .refused(problem) }
        if plan.ops.isEmpty { return .alreadyDone }
        var fresh = item
        fresh.cid = Self.newCID()
        fresh.schema = plan.schema
        fresh.ops = withVersions(plan.ops)
        return .send(fresh)
    }
    /// The rules cache the state by revision; these never meet a screen's.
    private static var sendRevision = -1_000_000

    /// Takes back something that was never sent, and any check-off of a to-do it would have made.
    func cancelWaiting(_ id: String) {
        guard let item = waiting.first(where: { $0.id == id }), !item.tried else { return }
        let made = Set(item.docs.map(\.path))
        try? setWaiting(waiting.filter { other in
            other.id != id && !(other.isCheckOff && !other.tried && other.replay.map { made.contains("tasks/" + $0.id) } == true)
        })
    }

    private func finish(_ id: String) { try? setWaiting(waiting.filter { $0.id != id }) }

    private func update(_ id: String, _ change: (inout WaitingSave) -> Void) {
        guard let i = waiting.firstIndex(where: { $0.id == id }) else { return }
        var list = waiting
        change(&list[i])
        try? setWaiting(list)
    }

    /// Changes the list and its file together. When the file can't be written nothing changes, except that an entry the
    /// store has must leave the list either way (sent again, it would only be recognised).
    private func setWaiting(_ list: [WaitingSave]) throws {
        if let waitingFile {
            do {
                try FileManager.default.createDirectory(at: waitingFile.deletingLastPathComponent(), withIntermediateDirectories: true)
                let data = try JSONEncoder().encode(list)
                #if os(iOS)
                try data.write(to: waitingFile, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                #else
                try data.write(to: waitingFile, options: .atomic)
                #endif
            } catch where list.count > waiting.count {
                throw SaveError.notKept
            } catch {}
        }
        waiting = list
        revision = Self.nextRevision()
    }

    /// Deletes an entry that was never sent. False when it isn't waiting; one that may have arrived has to be sent first.
    private func dropWaiting(_ path: String) throws -> Bool {
        guard let i = waiting.firstIndex(where: { $0.paths.contains(path) }), !waiting[i].tried else { return false }
        var list = waiting, gone = waiting[i]
        list[i].ops.removeAll { WaitingSave.path($0) == path }
        gone.ops.removeAll { WaitingSave.path($0) != path }
        if list[i].ops.isEmpty { list.remove(at: i) }
        try setWaiting(list)
        dropped[path] = gone
        return true
    }

    private func bringBack(_ path: String) throws -> Bool {
        guard let gone = dropped[path] else { return false }
        try setWaiting(waiting + [WaitingSave(id: Self.newCID(), schema: gone.schema, ops: gone.ops, created: gone.created)])
        dropped[path] = nil
        Task { await refresh() }
        return true
    }

    /// While the app runs and something waits, looks again every half minute.
    private func retryLater() {
        retry?.cancel()
        guard waiting.contains(where: { $0.refusal == nil }) else { return }
        retry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(30))
            guard !Task.isCancelled else { return }
            self?.retry = nil   // so the refresh below doesn't cancel the task it runs in
            await self?.refresh()
        }
    }

    func plan(_ request: Save, today: String, now: Date, logID: String = StoreCopy.newID("l")) throws -> SavePlan {
        let plan = try Self.plan(request, state: state(), revision: revision, today: today, now: now, logID: logID)
        if plan.ops.isEmpty && plan.note == "read only" { throw SaveError.readOnly }
        if let problem = plan.problem { throw plan.confirm == true ? SaveError.confirm(problem) : SaveError.rules(problem) }
        return plan
    }

    /// The rules' ops for a save on a given state (derive-actions.js › KEPhone.save).
    /// `sent`: when a check-off goes out, if that's well after the tap.
    static func plan(_ request: Save, state: [String: JSONValue], revision: Int, today: String, now: Date,
                     logID: String = StoreCopy.newID("l"), sent: Date? = nil) throws -> SavePlan {
        var arg: [String: JSONValue] = ["kind": .string(request.kind), "id": .string(request.id),
                                        "now": .string(isoTime(now)), "log_id": .string(logID)]
        if let sent { arg["sent"] = .string(isoTime(sent)) }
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
