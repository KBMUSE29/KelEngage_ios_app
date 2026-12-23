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

    @Test(.enabled(if: Rules.shared.isAvailable)) func aNewerSchemaIsReadOnly() throws {
        let state = StoreCopy.state(from: ["meta/settings": doc("meta/settings", 1, ["schema_version": .number(99)])])
        let lists = try Rules.shared.derive("actions", state: state, revision: -101, today: "2026-12-23", as: ActionsLists.self)
        #expect(lists.read_only)
    }
}
