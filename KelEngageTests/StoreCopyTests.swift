import Foundation
import Testing
@testable import KelEngage_ios_app

/// Made-up documents only (H-20261223-1: tests use made-up data).
private func doc(_ path: String, _ version: Int = 1, _ fields: [String: JSONValue] = [:]) -> StoreDoc {
    StoreDoc(path: path, version: version, data: .object(fields))
}

/// Answers `changes since` from a script of pages, keyed by `since`, and records what was asked.
private final class FakeStore {
    var pages: [Int: Result<StoreChanges, Error>] = [:]
    var asked: [Int] = []
    func changes(_ since: Int) async throws -> StoreChanges {
        asked.append(since)
        guard let page = pages[since] else { return StoreChanges(docs: [], seq: since, more: false) }
        return try page.get()
    }
}

private func tempFile() -> URL { FileManager.default.temporaryDirectory.appending(path: "store-\(UUID().uuidString).json") }

@MainActor
struct StoreCopyTests {
    @Test func firstLoadPagesThroughEverythingThenCatchesUpFromSeq() async {
        let fake = FakeStore(), file = tempFile()
        fake.pages[0] = .success(StoreChanges(docs: [doc("tasks/t1"), doc("groups/g1")], seq: 2, more: true))
        fake.pages[2] = .success(StoreChanges(docs: [doc("meta/settings", 1, ["schema_version": .number(2)])], seq: 3, more: false))
        let copy = StoreCopy(file: file, isOn: { true }, changes: fake.changes)
        #expect(!copy.isComplete)
        await copy.refresh()
        #expect(fake.asked == [0, 2])
        #expect(copy.isComplete && copy.seq == 3 && copy.docs.count == 3)

        // Saved: a new copy starts where this one stopped.
        let again = StoreCopy(file: file, isOn: { true }, changes: fake.changes)
        #expect(again.seq == 3 && again.docs.count == 3 && again.isComplete)
        fake.pages[3] = .success(StoreChanges(docs: [doc("tasks/t1", 2, ["title": .string("Changed")])], seq: 4, more: false))
        await again.refresh()
        #expect(fake.asked.suffix(1) == [3])
        #expect(again.docs["tasks/t1"]?.version == 2)
        try? FileManager.default.removeItem(at: file)
    }

    @Test func aDeletedBriefingLeavesTheCopy() {
        var docs = ["briefings/b-20261201-x": doc("briefings/b-20261201-x"), "tasks/t1": doc("tasks/t1")]
        StoreCopy.apply([StoreDoc(path: "briefings/b-20261201-x", version: 2, data: nil, deleted: true)], to: &docs)
        #expect(docs.keys.sorted() == ["tasks/t1"])
    }

    @Test func notAllowedDeletesTheCopyAtOnce() async {
        let fake = FakeStore(), file = tempFile()
        fake.pages[0] = .success(StoreChanges(docs: [doc("tasks/t1")], seq: 1, more: false))
        let copy = StoreCopy(file: file, isOn: { true }, changes: fake.changes)
        await copy.refresh()
        #expect(FileManager.default.fileExists(atPath: file.path()))
        fake.pages[1] = .failure(CompanionAPI.StoreError.notAllowed)
        await copy.refresh()
        #expect(copy.notAllowed && copy.docs.isEmpty && copy.seq == 0 && !copy.isComplete)
        #expect(!FileManager.default.fileExists(atPath: file.path()))
    }

    @Test func aRestoredStoreIsReadAgainFromTheStart() async {
        let fake = FakeStore()
        fake.pages[0] = .success(StoreChanges(docs: [doc("tasks/t1"), doc("tasks/t2")], seq: 9, more: false))
        let copy = StoreCopy(file: nil, isOn: { true }, changes: fake.changes)
        await copy.refresh()
        fake.pages[9] = .failure(CompanionAPI.StoreError.reload)
        fake.pages[0] = .success(StoreChanges(docs: [doc("tasks/t2")], seq: 4, more: false))
        await copy.refresh()
        #expect(fake.asked == [0, 9, 0])
        #expect(copy.docs.keys.sorted() == ["tasks/t2"] && copy.seq == 4)
    }

    @Test func offlineKeepsTheCopyAndSaysWhy() async {
        let fake = FakeStore()
        fake.pages[0] = .success(StoreChanges(docs: [doc("tasks/t1")], seq: 1, more: false))
        let copy = StoreCopy(file: nil, isOn: { true }, changes: fake.changes)
        await copy.refresh()
        fake.pages[1] = .failure(CompanionAPI.APIError.temporary("Offline"))
        await copy.refresh()
        #expect(copy.docs.count == 1 && copy.problem == "Offline" && !copy.notAllowed)
    }

    @Test func noTokenMeansNoRequest() async {
        let fake = FakeStore()
        let copy = StoreCopy(file: nil, isOn: { false }, changes: fake.changes)
        await copy.refresh()
        #expect(fake.asked.isEmpty)
    }

    @Test func stateIsTheWebAppsShape() {
        let state = StoreCopy.state(from: [
            "meta/settings": doc("meta/settings", 1, ["schema_version": .number(2)]),
            "tasks/b": doc("tasks/b"), "tasks/a": doc("tasks/a", 1, ["id": .string("a")]),
        ])
        #expect(state["meta"]?.object?["id"] == .string("settings"))
        guard case .array(let tasks)? = state["tasks"] else { Issue.record("no tasks"); return }
        #expect(tasks.compactMap { $0.object?["id"] } == [.string("a"), .string("b")])
        #expect(state["waiting"] == .array([]) && state["groups"] == .array([]))
    }
}

/// Runs only where the rules bundle was built into the app (scripts/rules-bundle.sh).
@MainActor
struct RulesTests {
    struct Vector: Decodable { let name: String; let lib: String; let fn: String; let args: JSONValue; let expect: JSONValue }

    /// Every made-up call Engage web recorded (engage-rules-vectors.json) gives the same answer in JavaScriptCore.
    @Test(.enabled(if: Rules.shared.isAvailable)) func phoneAnswersLikeEngageWeb() throws {
        let url = try #require(Bundle.main.url(forResource: "engage-rules-vectors", withExtension: "json"))
        let vectors = try JSONDecoder().decode([Vector].self, from: Data(contentsOf: url))
        #expect(vectors.count >= 10)
        for v in vectors {
            let args = String(decoding: try JSONEncoder().encode(v.args), as: UTF8.self)
            let got = try JSONDecoder().decode(JSONValue.self, from: Data(try Rules.shared.call(lib: v.lib, fn: v.fn, argsJSON: args).utf8))
            #expect(got == v.expect, "\(v.name)")
        }
        #expect(Rules.shared.info?.schema_version == 2)
    }

    @Test(.enabled(if: Rules.shared.isAvailable)) func snapshotAndTodosComeFromKelEngagesRules() throws {
        let docs: [StoreDoc] = [
            doc("meta/settings", 1, ["schema_version": .number(2)]),
            doc("groups/g1", 1, ["name": .string("Home"), "order": .number(1)]),
            doc("projects/p1", 1, ["name": .string("Garage"), "group_id": .string("g1"), "status": .string("active"), "priority": .number(1)]),
            doc("tasks/t1", 1, ["title": .string("Buy shelves"), "project_id": .string("p1"), "status": .string("next"), "order": .number(1)]),
            doc("tasks/t3", 1, ["title": .string("Call dentist"), "status": .string("next"), "order": .number(2), "due": .string("2026-12-20")]),
            doc("tasks/t4", 1, ["title": .string("Pay water bill"), "status": .string("next"), "order": .number(1), "due": .string("2026-12-23")]),
            doc("tasks/t5", 1, ["title": .string("Change filter"), "status": .string("next"), "order": .number(3), "hidden_until": .string("2027-01-05")]),
        ]
        let byPath = Dictionary(uniqueKeysWithValues: docs.map { ($0.path, $0) })
        let lists = try Rules.shared.derive("actions", state: StoreCopy.state(from: byPath), revision: -100, today: "2026-12-23", as: ActionsLists.self)
        #expect(lists.all_todos.map(\.id) == ["t4", "t3"])          // Kel's order
        #expect(lists.due_first == ["t3", "t4"])                     // soonest due first
        #expect(lists.past_due == 1 && lists.due_today == 1)
        #expect(lists.later.map(\.id) == ["t5"])
        #expect(lists.groups.first?.items.first?.project == "Garage")
        #expect(!lists.read_only)
    }

    private static let projectDocs: [StoreDoc] = [
        doc("meta/settings", 1, ["schema_version": .number(2)]),
        doc("groups/g1", 1, ["name": .string("Home"), "order": .number(1)]),
        doc("projects/p1", 1, ["name": .string("Garage"), "group_id": .string("g1"), "status": .string("active"), "priority": .number(2)]),
        doc("projects/p2", 1, ["name": .string("Porch"), "group_id": .string("g1"), "status": .string("active"), "priority": .number(1)]),
        doc("projects/p3", 1, ["name": .string("Shed"), "group_id": .string("g1"), "status": .string("done"), "priority": .number(3),
                                "closed_at": .string("2026-12-10T15:00:00Z")]),
        doc("tasks/t1", 1, ["title": .string("Buy shelves"), "project_id": .string("p1"), "status": .string("done"), "order": .number(1),
                             "done_at": .string("2026-12-21T15:00:00Z")]),
        doc("tasks/t2", 1, ["title": .string("Hang shelves"), "project_id": .string("p1"), "status": .string("next"), "order": .number(2), "minutes": .number(45)]),
        doc("tasks/t3", 1, ["title": .string("Sweep"), "project_id": .string("p1"), "status": .string("queued"), "order": .number(3)]),
        doc("tasks/t6", 1, ["title": .string("Paint quote"), "project_id": .string("p2"), "status": .string("waiting"), "order": .number(1)]),
        doc("tasks/t7", 1, ["title": .string("Return library books"), "status": .string("waiting"), "order": .number(1)]),
        doc("waiting/w1", 1, ["task_id": .string("t6"), "person": .string("Sam"), "since": .string("2026-12-10"), "follow_up": .string("2026-12-20")]),
        doc("waiting/w2", 1, ["task_id": .string("t7"), "person": .string("Alex"), "since": .string("2026-12-22"), "follow_up": .null]),
        doc("waiting/w3", 1, ["task_id": .string("t7"), "person": .string("Old"), "since": .string("2026-12-01"), "received_at": .string("2026-12-02T10:00:00Z")]),
    ]

    private static func projectState() -> [String: JSONValue] {
        StoreCopy.state(from: Dictionary(uniqueKeysWithValues: projectDocs.map { ($0.path, $0) }))
    }

    @Test(.enabled(if: Rules.shared.isAvailable)) func projectsAreListedAsOnTheWeb() throws {
        let lists = try Rules.shared.derive("projects", state: Self.projectState(), revision: -102, today: "2026-12-23", as: ProjectsLists.self)
        let home = try #require(lists.groups.first)
        #expect(home.projects.map(\.id) == ["p2", "p1", "p3"])              // by priority
        let garage = try #require(home.projects.first { $0.id == "p1" })
        #expect(garage.line == "Hang shelves" && garage.minutes == 45 && garage.left == 2 && garage.done == 1 && garage.total == 3)
        let porch = try #require(home.projects.first { $0.id == "p2" })
        #expect(porch.line == "Waiting on someone" && porch.tone == "amber")
        let shed = try #require(home.projects.first { $0.id == "p3" })
        #expect(shed.line == "Closed" && shed.closed != nil && shed.pct == nil)
    }

    @Test(.enabled(if: Rules.shared.isAvailable)) func aProjectPageHasItsPlan() throws {
        let page = try #require(try Rules.shared.derive("project", state: Self.projectState(), revision: -103, today: "2026-12-23", arg: "p1",
                                                        as: ProjectPage?.self))
        #expect(page.group == "Home" && page.done == 1 && page.total == 3)
        #expect(page.plan.map(\.status) == ["done", "next", "queued"])
        #expect(page.plan.map(\.n) == [1, 2, 3])
        #expect(page.last_done == "2026-12-21" && page.last_ago == 2)
        let missing = try Rules.shared.derive("project", state: Self.projectState(), revision: -103, today: "2026-12-23", arg: "nope", as: ProjectPage?.self)
        #expect(missing == nil)
    }

    /// H-20261224-4: https addresses in a to-do's notes, checklist and link open in the browser; rows show the words only.
    @Test(.enabled(if: Rules.shared.isAvailable)) func aTasksLinksAreFoundAsTheWebFindsThem() throws {
        let docs: [StoreDoc] = [
            doc("meta/settings", 1, ["schema_version": .number(2)]),
            doc("tasks/t1", 1, ["title": .string("Add credit: https://pay.example/billing"), "status": .string("next"), "order": .number(1),
                                 "notes": .string("Use <b>this</b>: https://a.example/k?x=1\n- [GitHub](https://github.example/new)"),
                                 "link": .string("https://main.example/x"),
                                 "checklist": .array([
                                    .object(["id": .string("ck-1"), "text": .string("Check credit: https://pay.example/billing"), "done": .bool(false)]),
                                    .object(["id": .string("ck-2"), "text": .string("No link here"), "done": .bool(true)]),
                                 ])]),
            doc("tasks/t2", 1, ["title": .string("javascript:alert(1)"), "status": .string("next"), "order": .number(2),
                                 "link": .string("http://plain.example")]),
        ]
        let state = StoreCopy.state(from: Dictionary(uniqueKeysWithValues: docs.map { ($0.path, $0) }))
        let lists = try Rules.shared.derive("actions", state: state, revision: -110, today: "2026-12-24", as: ActionsLists.self)
        #expect(lists.all_todos.first?.title == "Add credit")

        let task = try #require(try Rules.shared.derive("task", state: state, revision: -110, today: "2026-12-24", arg: "t1", as: TaskDetail?.self))
        #expect(task.title == "Add credit: https://pay.example/billing")
        #expect(task.notes.compactMap(\.url) == ["https://a.example/k?x=1", "https://github.example/new"])
        #expect(task.notes.map(\.text).joined().contains("<b>this</b>"))      // text stays text
        #expect(task.link?.text == "main.example" && task.link?.url == "https://main.example/x")
        #expect(task.checklist.map(\.words) == ["Check credit", "No link here"])
        #expect(task.checklist[0].parts.compactMap(\.url) == ["https://pay.example/billing"] && task.checklist[1].parts.compactMap(\.url).isEmpty)
        #expect(task.checklist.map(\.done) == [false, true])

        let unsafe = try #require(try Rules.shared.derive("task", state: state, revision: -110, today: "2026-12-24", arg: "t2", as: TaskDetail?.self))
        #expect(unsafe.link == nil && unsafe.notes.isEmpty)
        #expect(try Rules.shared.derive("task", state: state, revision: -110, today: "2026-12-24", arg: "gone", as: TaskDetail?.self) == nil)
    }

    /// Kel, 2026-12-26: the same address is linked once, in the sentence that first mentions it: notes, then steps. The to-do's own
    /// link shows at the top only when neither has it.
    @Test(.enabled(if: Rules.shared.isAvailable)) func aRepeatedLinkIsInItsSentenceOnce() throws {
        func item(_ id: String, _ text: String) -> JSONValue { .object(["id": .string(id), "text": .string(text), "done": .bool(false)]) }
        let docs = [doc("meta/settings", 1, ["schema_version": .number(2)]),
                    doc("tasks/t1", 1, ["title": .string("Set up made up"), "status": .string("next"), "link": .string("https://a.example/start"),
                                        "notes": .string("See https://n.example/x and again https://n.example/x"),
                                        "checklist": .array([item("ck-1", "Start: https://a.example/start"), item("ck-2", "Drive: https://a.example/library"),
                                                             item("ck-3", "Docs: https://a.example/library"), item("ck-4", "Read: https://n.example/x")])])]
        let state = StoreCopy.state(from: Dictionary(uniqueKeysWithValues: docs.map { ($0.path, $0) }))
        let task = try #require(try Rules.shared.derive("task", state: state, revision: -111, today: "2026-12-26", arg: "t1", as: TaskDetail?.self))
        #expect(task.link == nil)
        #expect(task.notes.compactMap(\.url) == ["https://n.example/x"])
        #expect(task.checklist.map { $0.parts.compactMap(\.url) } == [["https://a.example/start"], ["https://a.example/library"], [], []])
        #expect(task.checklist.map(\.words) == ["Start", "Drive", "Docs", "Read"])
        // Two pages of one site say which page, so they don't look like the same link.
        #expect(task.checklist.map { $0.parts.map(\.text).joined() } == ["Start: a.example/start", "Drive: a.example/library", "Docs", "Read"])
    }

    @Test(.enabled(if: Rules.shared.isAvailable)) func waitingIsSoonestFollowUpFirst() throws {
        let lists = try Rules.shared.derive("waiting", state: Self.projectState(), revision: -104, today: "2026-12-23", as: WaitingLists.self)
        #expect(lists.soon.map(\.person) == ["Sam"])                       // received ones are gone
        #expect(lists.soon.first?.overdue == true && lists.soon.first?.project == "Porch" && lists.soon.first?.days == 13)
        #expect(lists.later.map(\.person) == ["Alex"])
        #expect(lists.later.first?.project == nil && lists.later.first?.follow_up == nil)
    }

    @Test(.enabled(if: Rules.shared.isAvailable)) func aNewerSchemaIsReadOnly() throws {
        let state = StoreCopy.state(from: ["meta/settings": doc("meta/settings", 1, ["schema_version": .number(99)])])
        let lists = try Rules.shared.derive("actions", state: state, revision: -101, today: "2026-12-23", as: ActionsLists.self)
        #expect(lists.read_only)
    }

    // MARK: - Saving after the switch (S-4, H-20261223-2)

    /// Records each commit; `answers` scripts what the store says, in order (nil = saved).
    private final class FakeCommits {
        var made: [(cid: String, schema: Int, ops: [JSONValue])] = []
        var answers: [Error?] = []
        func commit(_ cid: String, _ schema: Int, _ ops: [JSONValue]) async throws -> StoreCommitReply {
            made.append((cid, schema, ops))
            if !answers.isEmpty, let error = answers.removeFirst() { throw error }
            return StoreCommitReply(results: [], seq: 99)
        }
    }

    private static func savingCopy(switched: Bool) async -> (StoreCopy, FakeCommits) {
        var docs = projectDocs
        var meta: [String: JSONValue] = ["schema_version": .number(2)]
        if switched { meta["store"] = .object(["on": .bool(true), "switched": .string("2026-12-23T18:00:00.000Z")]) }
        docs[0] = doc("meta/settings", 4, meta)
        let fake = FakeStore(), commits = FakeCommits()
        fake.pages[0] = .success(StoreChanges(docs: docs, seq: 20, more: false))
        let copy = StoreCopy(file: nil, isOn: { true }, changes: fake.changes)
        copy.commit = commits.commit
        await copy.refresh()
        return (copy, commits)
    }

    private static func op(_ ops: [JSONValue], _ path: String) -> [String: JSONValue]? {
        ops.compactMap(\.object).first { $0["path"] == .string(path) }
    }

    @Test(.enabled(if: Rules.shared.isAvailable)) func nothingIsSavedBeforeTheSwitch() async {
        let (copy, commits) = await Self.savingCopy(switched: false)
        #expect(!copy.isSwitched)
        await #expect(throws: StoreCopy.SaveError.notSwitched) { try await copy.save(.checkOff("t2"), today: "2026-12-23") }
        #expect(commits.made.isEmpty)
    }

    @Test(.enabled(if: Rules.shared.isAvailable)) func checkingOffAStepCommitsTheRulesOpsWithVersions() async throws {
        let (copy, commits) = await Self.savingCopy(switched: true)
        #expect(copy.isSwitched)
        let note = try await copy.save(.checkOff("t2"), today: "2026-12-23")
        #expect(note == "Next: Sweep")                                       // the rules move the next step up
        let made = try #require(commits.made.first)
        #expect(made.schema >= 1 && made.cid.hasPrefix("ios-"))
        let task = try #require(Self.op(made.ops, "tasks/t2"))
        #expect(task["op"] == .string("update") && task["if_version"] == .number(1))
        #expect(task["data"]?.object?["status"] == .string("done"))
        let next = try #require(Self.op(made.ops, "tasks/t3"))
        #expect(next["data"]?.object?["status"] == .string("next"))
        let log = try #require(made.ops.compactMap(\.object).first { if case .string(let p)? = $0["path"] { p.hasPrefix("log/") } else { false } })
        #expect(log["op"] == .string("set") && log["if_version"] == nil)    // a new document carries no version
    }

    // MARK: Undoing a check-off (Kel, 2026-12-28)

    /// Runs saves on made-up documents as the store would.
    private final class Undoing {
        var docs: [String: StoreDoc]
        private var rev = -9000
        private let now = ISO8601DateFormatter().date(from: "2026-12-23T18:00:00Z")!
        init(_ docs: [StoreDoc]) { self.docs = Dictionary(uniqueKeysWithValues: docs.map { ($0.path, $0) }) }
        func save(_ request: StoreCopy.Save) throws -> StoreCopy.SavePlan {
            rev -= 1
            let plan = try StoreCopy.plan(request, state: StoreCopy.state(from: docs), revision: rev, today: "2026-12-23", now: now)
            for op in plan.ops.compactMap(\.object) {
                guard case .string(let path)? = op["path"], let data = op["data"]?.object else { continue }
                let old = op["op"] == .string("set") ? [:] : docs[path]?.data?.object ?? [:]
                docs[path] = StoreDoc(path: path, version: 2, data: .object(old.merging(data) { $1 }))
            }
            return plan
        }
        func lists() throws -> ActionsLists {
            rev -= 1
            return try Rules.shared.derive("actions", state: StoreCopy.state(from: docs), revision: rev, today: "2026-12-23", as: ActionsLists.self)
        }
        func field(_ path: String, _ name: String) -> JSONValue? { docs[path]?.data?.object?[name] }
    }

    @Test(.enabled(if: Rules.shared.isAvailable)) func undoPutsAStepBackAsNextAndTakesItOutOfTheLog() throws {
        let w = Undoing(Self.projectDocs)
        _ = try w.save(.checkOff("t2"))
        #expect(try w.lists().done?.map(\.id) == ["t2"])
        #expect(try w.lists().done?.first?.project == "Garage")
        let undone = try w.save(.uncheck("t2"))
        #expect(undone.note == "Back on your list")
        #expect(Set(undone.ops.compactMap { $0.object?["path"] }.map { "\($0)" }).count == undone.ops.count)   // one op a document
        #expect(w.field("tasks/t2", "status") == .string("next") && w.field("tasks/t3", "status") == .string("queued"))
        #expect(w.field("tasks/t2", "done_at") == .null)
        let log = try #require(w.docs.keys.first { $0.hasPrefix("log/") })
        #expect(w.field(log, "undone") == .bool(true))
        #expect(try w.lists().done?.isEmpty == true)
        #expect(try w.save(.uncheck("t2")).ops.isEmpty)   // a second tap changes nothing
    }

    @Test(.enabled(if: Rules.shared.isAvailable)) func undoOfARepeatingToDoTakesItsNextCopyAway() throws {
        let w = Undoing([doc("meta/settings", 1, ["schema_version": .number(2)]),
                         doc("tasks/r1", 1, ["title": .string("Water plants made up"), "status": .string("queued"), "order": .number(1),
                                              "repeat": .object(["every": .number(3), "unit": .string("day")])])])
        _ = try w.save(.checkOff("r1"))
        let copy = try #require(w.docs.keys.first { $0.hasPrefix("tasks/t-r-") })
        _ = try w.save(.uncheck("r1"))
        #expect(w.field(copy, "status") == .string("archived") && w.field("tasks/r1", "status") == .string("queued"))
        #expect(try w.lists().all_todos.map(\.id) == ["r1"])
        #expect(try w.lists().later.isEmpty)
        // Once the copy was done too, the older one can't be undone underneath it.
        _ = try w.save(.checkOff("r1"))
        let second = try #require(w.docs.keys.first { $0.hasPrefix("tasks/t-r-") && w.field($0, "status") == .string("queued") })
        _ = try w.save(.checkOff(String(second.dropFirst(6))))
        #expect(try w.save(.uncheck("r1")).problem != nil)
    }

    @Test(.enabled(if: Rules.shared.isAvailable)) func undoWithNoSignalTakesBackACheckOffThatWasNeverSent() async throws {
        let (copy, fake, commits) = await Self.onAndOff()
        fake.pages[20] = .failure(Self.offline)
        _ = try await copy.save(.checkOff("t2"), today: "2026-12-23")
        #expect(try await copy.save(.uncheck("t2"), today: "2026-12-23") == "Back on your list")
        #expect(copy.waiting.isEmpty && Self.status(copy, "t2") == .string("next"))
        fake.pages[20] = nil
        await copy.refresh()
        #expect(commits.made.isEmpty)
    }

    @Test(.enabled(if: Rules.shared.isAvailable)) func aConflictReadsAgainAndTriesOnceMore() async throws {
        let (copy, commits) = await Self.savingCopy(switched: true)
        commits.answers = [CompanionAPI.StoreError.conflict, nil]
        _ = try await copy.save(.received("w1"), today: "2026-12-23")
        #expect(commits.made.count == 2)
        #expect(commits.made[0].cid != commits.made[1].cid)                  // a new cid for the second try
        let ops = commits.made[1].ops
        #expect(Self.op(ops, "waiting/w1")?["data"]?.object?["received_at"] != nil)
        #expect(Self.op(ops, "tasks/t6")?["data"]?.object?["status"] == .string("queued"))
    }

    // MARK: Saved with no signal

    private static let offline = CompanionAPI.APIError.temporary("Offline")
    private static let toast = StoreCopy.Save.typedMeal(.init(description: "Toast made up", calories: "210", protein: "8", carbs: "30", fat: "6", date: "2026-12-23"))

    /// A switched copy whose connection the test turns on and off, kept in `file`.
    private static func onAndOff(_ file: URL? = nil) async -> (StoreCopy, FakeStore, FakeCommits) {
        var docs = projectDocs
        docs[0] = doc("meta/settings", 4, ["schema_version": .number(2), "store": .object(["on": .bool(true), "switched": .string("2026-12-23T18:00:00.000Z")])])
        let fake = FakeStore(), commits = FakeCommits()
        fake.pages[0] = .success(StoreChanges(docs: docs, seq: 20, more: false))
        let copy = StoreCopy(file: file, isOn: { true }, changes: fake.changes)
        copy.commit = commits.commit
        await copy.refresh()
        return (copy, fake, commits)
    }
    private static func meals(_ copy: StoreCopy) -> [String] {
        guard case .array(let entries)? = copy.state()["entries"] else { return [] }
        return entries.compactMap { if case .string(let d)? = $0.object?["description"] { d } else { nil } }
    }

    @Test(.enabled(if: Rules.shared.isAvailable)) func aMealTypedOfflineIsKeptShownAndSentOnceWhenBack() async throws {
        let file = tempFile()
        let (copy, fake, commits) = await Self.onAndOff(file)
        fake.pages[20] = .failure(Self.offline)
        let note = try await copy.save(Self.toast, today: "2026-12-23")
        #expect(note?.contains("Saved on this iPhone") == true)
        #expect(commits.made.isEmpty && copy.waiting.map(\.title) == ["Toast made up"])
        #expect(Self.meals(copy) == ["Toast made up"])                        // shown and counted at once

        // The app is closed and opened again, still offline: it's there.
        let again = StoreCopy(file: file, isOn: { true }, changes: fake.changes)
        again.commit = commits.commit
        #expect(again.waiting == copy.waiting && Self.meals(again) == ["Toast made up"])

        fake.pages[20] = nil
        await again.refresh()
        #expect(commits.made.count == 1 && again.waiting.isEmpty && Self.meals(again) == ["Toast made up"])
        await again.refresh()
        #expect(commits.made.count == 1)
        #expect(StoreCopy(file: file, isOn: { true }, changes: fake.changes).waiting.isEmpty)
    }

    @Test(.enabled(if: Rules.shared.isAvailable)) func aLostAnswerIsAskedAgainWithTheSameCidAndOps() async throws {
        let (copy, _, commits) = await Self.onAndOff()
        commits.answers = [Self.offline]
        #expect(try await copy.save(Self.toast, today: "2026-12-23")?.contains("Saved on this iPhone") == true)
        #expect(copy.waiting.first?.tried == true)
        await copy.refresh()
        #expect(commits.made.count == 2 && copy.waiting.isEmpty)
        #expect(commits.made[0].cid == commits.made[1].cid && commits.made[0].ops == commits.made[1].ops)
    }

    @Test(.enabled(if: Rules.shared.isAvailable)) func anEntryTheStoreAlreadyHasIsNotSentAgain() async throws {
        let (copy, fake, commits) = await Self.onAndOff()
        commits.answers = [Self.offline]
        _ = try await copy.save(Self.toast, today: "2026-12-23")
        let path = try #require(copy.waiting.first?.paths.first)
        fake.pages[20] = .success(StoreChanges(docs: [doc(path, 1, ["description": .string("Toast made up"), "type": .string("meal")])], seq: 21, more: false))
        await copy.refresh()
        #expect(commits.made.count == 1 && copy.waiting.isEmpty && Self.meals(copy) == ["Toast made up"])
    }

    @Test(.enabled(if: Rules.shared.isAvailable)) func aRefusedEntryStaysHereAndSaysWhy() async throws {
        let (copy, _, commits) = await Self.onAndOff()
        commits.answers = [CompanionAPI.APIError.rejected(400, "bad commit")]
        await #expect(throws: StoreCopy.SaveError.refused("Kel Engage refused it (400).")) { try await copy.save(Self.toast, today: "2026-12-23") }
        #expect(copy.waiting.count == 1 && copy.waiting.first?.refusal != nil)
    }

    @Test(.enabled(if: Rules.shared.isAvailable)) func aRevokedPhoneKeepsWhatWasntSent() async throws {
        let (copy, fake, _) = await Self.onAndOff()
        fake.pages[20] = .failure(CompanionAPI.StoreError.notAllowed)
        _ = try? await copy.save(Self.toast, today: "2026-12-23")
        #expect(copy.notAllowed && copy.docs.isEmpty && copy.waiting.count == 1)
    }

    @Test(.enabled(if: Rules.shared.isAvailable)) func anUnsentEntryIsDeletedWithUndoButNotEditedOffline() async throws {
        let (copy, fake, commits) = await Self.onAndOff()
        fake.pages[20] = .failure(Self.offline)
        _ = try await copy.save(Self.toast, today: "2026-12-23")
        let id = try #require(copy.waiting.first?.docs.first?.id)
        await #expect(throws: StoreCopy.SaveError.stillWaiting) {
            try await copy.save(.editMeal(id, .init(description: "Other", calories: 1, protein: 0, carbs: 0, fat: 0)), today: "2026-12-23")
        }
        #expect(try await copy.save(.deleteEntry(id)) == "Deleted")
        #expect(copy.waiting.isEmpty && Self.meals(copy).isEmpty)
        #expect(try await copy.save(.restoreEntry(id)) == "Restored")
        #expect(Self.meals(copy) == ["Toast made up"] && commits.made.isEmpty)
        // An edit of something already in the store still needs a connection.
        await #expect(throws: StoreCopy.SaveError.offline) { try await copy.save(.received("w1"), today: "2026-12-23") }
    }

    private static let food = ScannedFood(barcode: "0001", name: "Bar made up", quantity: "40 g", servings: 1, calories: 180, protein: 9, carbs: 20, fat: 7, date: "2026-12-23")
    private static func status(_ copy: StoreCopy, _ id: String) -> JSONValue? {
        guard case .array(let tasks)? = copy.state()["tasks"] else { return nil }
        return tasks.compactMap(\.object).first { $0["id"] == .string(id) }?["status"]
    }

    @Test(.enabled(if: Rules.shared.isAvailable)) func theOtherLogsWaitOfflineAndSendOnce() async throws {
        let (copy, fake, commits) = await Self.onAndOff()
        _ = try await copy.save(.typedMeal(.init(description: "Toast made up", calories: "210", protein: "8", carbs: "30", fat: "6", date: "2026-12-22")), today: "2026-12-23")
        commits.made = []
        fake.pages[20] = .failure(Self.offline)
        let saves: [StoreCopy.Save] = [.weight(value: 187.4, unit: "lb", date: "2026-12-23", confirm: true), .scannedFood(Self.food),
                                       .recentMeal(key: "toast made up", date: "2026-12-23"), .addTodo(title: "Call made up", top: true)]
        for save in saves { #expect(try await copy.save(save, today: "2026-12-23")?.contains("Saved on this iPhone") == true, "\(save)") }
        #expect(copy.waiting.map(\.title) == ["Weight 187.4 lb", "Bar made up", "Toast made up", "To-do: Call made up"])
        #expect(commits.made.isEmpty)
        fake.pages[20] = nil
        await copy.refresh()
        await copy.refresh()
        #expect(commits.made.count == 4 && copy.waiting.isEmpty)
    }

    @Test(.enabled(if: Rules.shared.isAvailable)) func aCheckOffOfflineShowsAtOnceAndIsMadeAgainOnTheLatestCopy() async throws {
        let (copy, fake, commits) = await Self.onAndOff()
        fake.pages[20] = .failure(Self.offline)
        _ = try await copy.save(.checkOff("t2"), today: "2026-12-23")
        #expect(copy.waiting.map(\.title) == ["Done: Hang shelves"])
        #expect(Self.status(copy, "t2") == .string("done") && Self.status(copy, "t3") == .string("next"))
        #expect(try await copy.save(.checkOff("t2"), today: "2026-12-23") == nil)       // a second tap adds nothing

        // Meanwhile the to-do was renamed elsewhere: the check-off goes on the newer version, and the new name stays.
        fake.pages[20] = .success(StoreChanges(docs: [doc("tasks/t2", 7, ["title": .string("Hang shelves higher"), "project_id": .string("p1"), "status": .string("next"), "order": .number(2)])], seq: 21, more: false))
        await copy.refresh()
        let made = try #require(commits.made.first)
        let op = try #require(Self.op(made.ops, "tasks/t2"))
        #expect(op["op"] == .string("update") && op["if_version"] == .number(7) && op["data"]?.object?["title"] == nil)
        #expect(commits.made.count == 1 && copy.waiting.isEmpty && Self.status(copy, "t2") == .string("done"))
        #expect(copy.docs["tasks/t2"]?.data?.object?["title"] == .string("Hang shelves higher"))
    }

    // MARK: Checklist steps

    private static func steps(_ done: [Bool], title: String = "Set up made up") -> [String: JSONValue] {
        ["title": .string(title), "status": .string("queued"), "order": .number(9),
         "checklist": .array(done.enumerated().map { .object(["id": .string("ck-\($0.offset)"), "text": .string("Step \($0.offset)"), "done": .bool($0.element)]) })]
    }
    private static func ticks(_ list: JSONValue?) -> [Bool] {
        guard case .array(let items)? = list else { return [] }
        return items.map { $0.object?["done"] == .bool(true) }
    }
    private static func ticks(_ copy: StoreCopy) -> [Bool] {
        guard case .array(let tasks)? = copy.state()["tasks"] else { return [] }
        return ticks(tasks.compactMap(\.object).first { $0["id"] == .string("tc") }?["checklist"])
    }
    private static func withSteps() async -> (StoreCopy, FakeStore, FakeCommits) {
        let (copy, fake, commits) = await onAndOff()
        fake.pages[20] = .success(StoreChanges(docs: [doc("tasks/tc", 3, steps([false, false, true]))], seq: 30, more: false))
        await copy.refresh()
        return (copy, fake, commits)
    }

    /// Kel, 2026-12-26: steps on the iPhone couldn't be checked off.
    @Test(.enabled(if: Rules.shared.isAvailable)) func aChecklistStepIsCheckedAndUnchecked() async throws {
        let (copy, _, commits) = await Self.withSteps()
        _ = try await copy.save(.checkStep(task: "tc", item: "ck-0", done: true), today: "2026-12-26")
        let made = try #require(commits.made.first)
        let op = try #require(Self.op(made.ops, "tasks/tc"))
        #expect(op["op"] == .string("update") && op["if_version"] == .number(3) && op["data"]?.object?["status"] == nil)
        #expect(Self.ticks(op["data"]?.object?["checklist"]) == [true, false, true])
        #expect(copy.waiting.isEmpty && Self.ticks(copy) == [true, false, true])
        #expect(try await copy.save(.checkStep(task: "tc", item: "ck-0", done: true), today: "2026-12-26") == nil)   // a second tap adds nothing
        _ = try await copy.save(.checkStep(task: "tc", item: "ck-2", done: false), today: "2026-12-26")
        #expect(commits.made.count == 2 && Self.ticks(copy) == [true, false, false])
    }

    @Test(.enabled(if: Rules.shared.isAvailable)) func stepsCheckedOfflineGoOnTheLatestChecklist() async throws {
        let (copy, fake, commits) = await Self.withSteps()
        fake.pages[30] = .failure(Self.offline)
        _ = try await copy.save(.checkStep(task: "tc", item: "ck-0", done: true), today: "2026-12-26")
        _ = try await copy.save(.checkStep(task: "tc", item: "ck-1", done: true), today: "2026-12-26")
        #expect(Self.ticks(copy) == [true, true, true] && commits.made.isEmpty)
        #expect(copy.waiting.map(\.title) == ["Checked: Step 0", "Checked: Step 1"])
        // Meanwhile a step was added and one unticked elsewhere: both changes stay.
        fake.pages[30] = .success(StoreChanges(docs: [doc("tasks/tc", 8, Self.steps([false, false, false, false], title: "Renamed"))], seq: 31, more: false))
        await copy.refresh()
        #expect(commits.made.count == 2 && copy.waiting.isEmpty && Self.ticks(copy) == [true, true, false, false])
        #expect(copy.docs["tasks/tc"]?.data?.object?["title"] == .string("Renamed"))
    }

    @Test(.enabled(if: Rules.shared.isAvailable)) func aStepChangedElsewhereAtTheSameMomentIsAskedAgain() async throws {
        let (copy, fake, commits) = await Self.withSteps()
        commits.answers = [CompanionAPI.StoreError.conflict, nil]
        _ = try await copy.save(.checkStep(task: "tc", item: "ck-1", done: true), today: "2026-12-26")
        await copy.refresh()
        #expect(commits.made.count == 2 && copy.waiting.isEmpty && Self.ticks(copy) == [false, true, true])
        // A step removed elsewhere says so instead of being lost.
        fake.pages[30] = .failure(Self.offline)
        _ = try await copy.save(.checkStep(task: "tc", item: "ck-0", done: true), today: "2026-12-26")
        fake.pages[30] = .success(StoreChanges(docs: [doc("tasks/tc", 9, Self.steps([]))], seq: 31, more: false))
        await copy.refresh()
        #expect(commits.made.count == 2 && copy.waiting.first?.refusal?.contains("anymore") == true)
    }

    @Test(.enabled(if: Rules.shared.isAvailable)) func aCheckOffDoneElsewhereIsntSent() async throws {
        let (copy, fake, commits) = await Self.onAndOff()
        fake.pages[20] = .failure(Self.offline)
        _ = try await copy.save(.checkOff("t2"), today: "2026-12-23")
        fake.pages[20] = .success(StoreChanges(docs: [doc("tasks/t2", 2, ["title": .string("Hang shelves"), "project_id": .string("p1"), "status": .string("done"), "order": .number(2)])], seq: 21, more: false))
        await copy.refresh()
        #expect(commits.made.isEmpty && copy.waiting.isEmpty)
    }

    @Test(.enabled(if: Rules.shared.isAvailable)) func aCheckOffOfARemovedToDoSaysSoAndCanBeCancelled() async throws {
        let (copy, fake, commits) = await Self.onAndOff()
        fake.pages[20] = .failure(Self.offline)
        _ = try await copy.save(.checkOff("t2"), today: "2026-12-23")
        fake.pages[20] = .success(StoreChanges(docs: [doc("tasks/t2", 2, ["title": .string("Hang shelves"), "project_id": .string("p1"), "status": .string("archived"), "order": .number(2)])], seq: 21, more: false))
        await copy.refresh()
        #expect(commits.made.isEmpty && copy.waiting.first?.refusal?.contains("anymore") == true)
        copy.cancelWaiting(try #require(copy.waiting.first?.id))
        #expect(copy.waiting.isEmpty && Self.status(copy, "t2") == .string("archived"))
    }

    @Test(.enabled(if: Rules.shared.isAvailable)) func aCheckOffsLostAnswerIsAskedAgainWithTheSameCidAndOps() async throws {
        let (copy, _, commits) = await Self.onAndOff()
        commits.answers = [Self.offline]
        _ = try await copy.save(.checkOff("t2"), today: "2026-12-23")
        #expect(copy.waiting.first?.tried == true)
        copy.cancelWaiting(try #require(copy.waiting.first?.id))
        #expect(copy.waiting.count == 1)                                      // it may have arrived, so it can't be cancelled
        await copy.refresh()
        #expect(commits.made.count == 2 && copy.waiting.isEmpty)
        #expect(commits.made[0].cid == commits.made[1].cid && commits.made[0].ops == commits.made[1].ops)
    }

    @Test(.enabled(if: Rules.shared.isAvailable)) func aToDoAddedAndCheckedOffOfflineGoesInOrder() async throws {
        let (copy, fake, commits) = await Self.onAndOff()
        fake.pages[20] = .failure(Self.offline)
        _ = try await copy.save(.addTodo(title: "Call made up", top: false), today: "2026-12-23")
        let id = try #require(copy.waiting.first?.docs.first?.id)
        _ = try await copy.save(.checkOff(id), today: "2026-12-23")
        #expect(copy.waiting.map(\.title) == ["To-do: Call made up", "Done: Call made up"])
        fake.pages[20] = nil
        await copy.refresh()
        #expect(commits.made.count == 2 && copy.waiting.isEmpty)
        #expect(Self.op(commits.made[1].ops, "tasks/" + id)?["op"] == .string("update"))

        // Cancelling the to-do before it's sent takes its check-off with it.
        let (other, off, _) = await Self.onAndOff()
        off.pages[20] = .failure(Self.offline)
        _ = try await other.save(.addTodo(title: "Never mind", top: false), today: "2026-12-23")
        let added = try #require(other.waiting.first?.docs.first?.id)
        _ = try await other.save(.checkOff(added), today: "2026-12-23")
        other.cancelWaiting(try #require(other.waiting.first?.id))
        #expect(other.waiting.isEmpty)
    }

    @Test(.enabled(if: Rules.shared.isAvailable)) func trainingDoneOfflineWaitsAndIsntCountedTwice() async throws {
        let plan = doc("plan/current", 1, ["schemaVersion": .number(1), "updatedAt": .string("2026-12-20T12:00:00.000Z"), "weeks": .array([
            .object(["weekStart": .string("2026-12-20"), "generatedAt": .string("2026-12-20T12:00:00.000Z"), "feedback": .array([]), "items": .array([
                .object(["id": .string("i1"), "day": .string("2026-12-23"), "activity": .string("Run"), "durationMin": .number(30)])])])])])
        for doneElsewhere in [false, true] {
            let (copy, fake, commits) = await Self.onAndOff()
            fake.pages[20] = .success(StoreChanges(docs: [plan], seq: 21, more: false))
            await copy.refresh()
            fake.pages[21] = .failure(Self.offline)
            _ = try await copy.save(.planDone("i1"), today: "2026-12-23")
            #expect(copy.waiting.map(\.title) == ["Run"])
            #expect(try await copy.save(.planDone("i1"), today: "2026-12-23") == nil)
            var entry = try #require(copy.waiting.first?.docs.first?.data?.object)
            entry["id"] = .string("web-made")
            fake.pages[21] = doneElsewhere ? .success(StoreChanges(docs: [doc("entries/web-made", 1, entry)], seq: 22, more: false)) : nil
            await copy.refresh()
            #expect(commits.made.count == (doneElsewhere ? 0 : 1) && copy.waiting.isEmpty)
        }
    }

    @Test(.enabled(if: Rules.shared.isAvailable)) func aLateCheckOffIsDoneAtTheTapButChangedWhenSent() throws {
        let tap = Date(timeIntervalSince1970: 1_798_070_000), sent = tap.addingTimeInterval(7200)
        let plan = try StoreCopy.plan(.checkOff("t2"), state: Self.projectState(), revision: -112, today: "2026-12-23", now: tap, sent: sent)
        let data = try #require(Self.op(plan.ops, "tasks/t2")?["data"]?.object)
        #expect(data["done_at"] == .string(StoreCopy.isoTime(tap)) && data["updated"] == .string(StoreCopy.isoTime(sent)))
    }

    @Test(.enabled(if: Rules.shared.isAvailable)) func exerciseTypedOfflineWaitsToo() async throws {
        let (copy, fake, commits) = await Self.onAndOff()
        let row = try #require(copy.exercise(["op": "blank", "date": "2026-12-23"], as: ExerciseAnswer.self)?.row)
        let named = try #require(copy.exercise(["op": "update", "row": row.json, "patch": ["activity": "Rowing made up", "minutes": "20", "calories": "150"], "date": "2026-12-23"],
                                               as: ExerciseAnswer.self)?.row)
        fake.pages[20] = .failure(Self.offline)
        _ = try await copy.save(.exercise(date: "2026-12-23", rows: [try #require(named.jsonValue)]), today: "2026-12-23")
        #expect(copy.waiting.map(\.title) == ["Rowing made up"])
        fake.pages[20] = nil
        await copy.refresh()
        #expect(commits.made.count == 1 && copy.waiting.isEmpty)
    }

    @Test(.enabled(if: Rules.shared.isAvailable)) func twoConflictsInARowGiveUp() async {
        let (copy, commits) = await Self.savingCopy(switched: true)
        commits.answers = [CompanionAPI.StoreError.conflict, CompanionAPI.StoreError.conflict]
        await #expect(throws: CompanionAPI.StoreError.conflict) { try await copy.save(.nudged("w1"), today: "2026-12-23") }
        #expect(commits.made.count == 2)
    }

    @Test(.enabled(if: Rules.shared.isAvailable)) func nudgedAndSnoozeMoveTheFollowUp() async throws {
        let (copy, commits) = await Self.savingCopy(switched: true)
        let note = try await copy.save(.nudged("w1"), today: "2026-12-23")
        #expect(note == "Follow up Dec 30")
        #expect(Self.op(commits.made[0].ops, "waiting/w1")?["data"]?.object?["follow_up"] == .string("2026-12-30"))
        _ = try await copy.save(.snooze("w2", days: 2), today: "2026-12-23")
        #expect(Self.op(commits.made[1].ops, "waiting/w2")?["data"]?.object?["follow_up"] == .string("2026-12-25"))
    }

    /// Web's two-way sync keeps the later change when both sides changed a document (H-20261223-2): every op the phone
    /// sends stamps the save's time, and a new document carries its id.
    @Test(.enabled(if: Rules.shared.isAvailable)) func everySaveStampsItsTimeAndNewDocumentsCarryTheirID() async throws {
        let now = Date(timeIntervalSince1970: 1_798_070_000)
        let stamp = JSONValue.string(StoreCopy.isoTime(now))
        let saves: [StoreCopy.Save] = [.checkOff("t2"), .checkOff("t7"), .received("w1"), .nudged("w1"), .snooze("w2", days: 2), .mindScore("numbers", score: 6)]
        for save in saves {
            let (copy, commits) = await Self.savingCopy(switched: true)
            _ = try await copy.save(save, today: "2026-12-23", now: now)
            let ops = try #require(commits.made.first?.ops, "\(save) made no ops")
            for op in ops.compactMap(\.object) {
                let data = try #require(op["data"]?.object)
                guard case .string(let path)? = op["path"] else { Issue.record("no path"); continue }
                let field = path.hasPrefix("entries/") ? "modifiedAt" : "updated"
                #expect(data[field] == stamp, "\(save): \(path) has no fresh \(field)")
                if op["op"] == .string("set") {
                    #expect(data["id"] == .string(String(path.split(separator: "/")[1])), "\(save): new \(path) has no id")
                }
            }
        }
    }

    @Test(.enabled(if: Rules.shared.isAvailable)) func checkingOffSomethingDoneChangesNothing() async throws {
        let (copy, commits) = await Self.savingCopy(switched: true)
        let note = try await copy.save(.checkOff("t1"), today: "2026-12-23")
        #expect(note == nil && commits.made.isEmpty)
    }
}
