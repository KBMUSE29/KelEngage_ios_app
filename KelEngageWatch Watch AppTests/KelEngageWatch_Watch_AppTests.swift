import Foundation
import Testing
@testable import KelEngageWatch_Watch_App

/// The watch must read exactly what the Kel Engage app pushes and send exactly what the Companion's `cleanChange`
/// accepts (companion/src/core.mjs). The state below is the Companion's own test fixture (fixtures/snapshots.json,
/// "base"), trimmed, plus a health part shaped like `X.workHealth.snapshot()` and one waiting check-off.
struct CompanionContractTests {
    @Test func aWatchLeftOnStagingComesHome() throws {
        let name = "staging-test-\(UUID().uuidString)", defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("staging", forKey: "server")
        #expect(WatchStore.startingServer(defaults) == .production)
        #expect(defaults.string(forKey: "server") == nil)
    }

    static let stateJSON = #"""
{"snapshot": {"v": 1, "at": "2026-10-07T18:00:00.000Z", "today": "2026-10-07", "focus": "", "todos": [{"id": "todo-1", "title": "Call the dentist", "minutes": 10, "places": []}, {"id": "todo-2", "title": "Return library books", "minutes": 20, "places": ["errand"]}], "groups": [{"id": "software", "name": "Software", "items": [{"id": "t-ledger-1", "title": "Install the kit, reproduce the bug", "minutes": 120, "places": ["laptop"], "project": "Ledger", "project_id": "p-ledger"}, {"id": "t-fin-1", "title": "Run project-kickoff", "minutes": 45, "places": ["laptop"], "project": "Finance tracker", "project_id": "p-fin"}]}], "waiting": [{"id": "w-past", "title": "Answer on the side-business request", "project": null, "person": "Neighbor", "follow_up": "2026-10-05", "overdue": true}, {"id": "w-later", "title": "Get a repair quote", "project": "Stone siding", "person": "Contractor", "follow_up": "2026-10-27", "overdue": false}], "health": {"today": "2026-10-07", "units": "imperial", "calories": {"eaten": 1240, "target": 2000}, "weight": {"date": "2026-10-06", "kg": 99.79}, "plan": [{"id": "p1", "activity": "Jog/walk combination", "detail": "35 min", "done": false}], "recent": [{"key": "oatmeal", "name": "Oatmeal with berries", "calories": 320}]}}, "inbox": [{"id": "wabc123def", "at": "2026-10-07T18:05:00.000Z", "kind": "check_off", "task_id": "todo-1", "title": "Call the dentist"}]}

"""#

    @Test func decodesTheRealSnapshotIncludingFieldsTheWatchIgnores() throws {
        let state = try JSONDecoder().decode(StateResponse.self, from: Data(Self.stateJSON.utf8))
        let snap = try #require(state.snapshot)
        #expect(snap.v == 1)
        #expect(snap.todos.map(\.title) == ["Call the dentist", "Return library books"])
        #expect(snap.groups.first?.items.first?.project == "Ledger")
        #expect(snap.waiting?.first?.overdue == true)
        #expect(snap.health?.calories?.target == 2000)
        #expect(snap.health?.usesPounds == true)
        #expect(snap.health?.plan?.first?.activity == "Jog/walk combination")
        #expect(snap.atDate != nil)
        #expect(state.inbox.first?.task_id == "todo-1")
    }

    @Test func aMissingSnapshotAndHealthDecode() throws {
        let state = try JSONDecoder().decode(StateResponse.self, from: Data(#"{"snapshot": null, "inbox": []}"#.utf8))
        #expect(state.snapshot == nil)
        let bare = try JSONDecoder().decode(Snapshot.self, from: Data(#"{"v":1,"todos":[],"groups":[]}"#.utf8))
        #expect(bare.health == nil)
    }

    @Test func changeBodiesUseTheCompanionsFieldNames() {
        let cid = "0F0E0D0C-1111-4222-8333-444455556666"
        let body = { (c: Change) in c.body(cid: cid) }
        #expect(body(.addTodo(title: "Bring forks", top: true))["kind"] as? String == "add_todo")
        #expect(body(.addTodo(title: "Bring forks", top: true))["top"] as? Bool == true)
        #expect(body(.checkOff(taskID: "todo-1", title: "Call"))["task_id"] as? String == "todo-1")
        let weight = body(.weight(value: 218.4, unit: "lb", date: "2026-12-09"))
        #expect(weight["kind"] as? String == "weight" && weight["value"] as? Double == 218.4 && weight["unit"] as? String == "lb")
        #expect(body(.mealNote(text: "Oatmeal", date: "2026-12-09"))["kind"] as? String == "meal_note")
        let meal = body(.recentMeal(key: "oatmeal", name: "Oatmeal", calories: nil, date: "2026-12-09"))
        #expect(meal["kind"] as? String == "recent_meal" && meal["calories"] == nil)
        #expect(body(.planDone(itemID: "p1", title: "Jog", date: "2026-12-09"))["item_id"] as? String == "p1")
        // The Companion's cid pattern: ^[A-Za-z0-9-]{8,64}$
        #expect(body(.mealNote(text: "x", date: "2026-12-09"))["cid"] as? String == cid)
        #expect(cid.range(of: "^[A-Za-z0-9-]{8,64}$", options: .regularExpression) != nil)
    }

    @Test func healthChangesWaitForThePhoneAndOthersDont() {
        #expect(Change.weight(value: 1, unit: "lb", date: "x").waitsForPhone)
        #expect(!Change.checkOff(taskID: "a", title: "b").waitsForPhone)
        #expect(!Change.planDone(itemID: "a", title: "b", date: "x").waitsForPhone)
    }

    @Test func queuedChangesSurviveARelaunch() throws {
        let p = WatchStore.Pending(cid: "abc12345", change: .addTodo(title: "Milk", top: false), created: .now, nextTry: .now)
        let back = try JSONDecoder().decode(WatchStore.Pending.self, from: JSONEncoder().encode(p))
        #expect(back == p)
    }

    @Test func retriesBackOffFrom5SecondsTo15Minutes() {
        #expect(WatchStore.backoff(1) == 5)
        #expect(WatchStore.backoff(2) == 15)
        #expect(WatchStore.backoff(3) == 45)
        #expect(WatchStore.backoff(20) == 900)
    }

    @Test func localDayIsTheWatchsCalendarDate() {
        var c = DateComponents(); c.year = 2026; c.month = 12; c.day = 9; c.hour = 23; c.minute = 30
        let late = Calendar.current.date(from: c)!
        #expect(ISO8601.localDay(late) == "2026-12-09")
    }

    /// The iPhone's lists are current without Engage web open; the Companion's are from when it last was. Opening the watch
    /// app used to put the older ones back over the iPhone's (Kel, 2026-12-26: "the watch app doesn't seem to be syncing").
    @Test func olderListsFromTheCompanionNeverReplaceNewerOnesFromThePhone() {
        func lists(_ at: String?) -> Snapshot { Snapshot(v: 1, at: at, today: "2026-12-26", focus: nil, todos: [], groups: [], waiting: nil, health: nil) }
        let phone = lists("2026-12-26T21:00:00.000Z"), web = lists("2026-12-24T09:00:00.000Z"), later = lists("2026-12-26T22:00:00.000Z")
        #expect(WatchStore.newest(phone, fetched: web) == phone)
        #expect(WatchStore.newest(phone, fetched: later) == later)
        #expect(WatchStore.newest(nil, fetched: web) == web)
        #expect(WatchStore.newest(phone, fetched: nil) == phone)
        #expect(WatchStore.newest(lists(nil), fetched: web) == web)
    }

    @Test func aChangeSavedAtOnceSaysSo() throws {
        let saved = try JSONDecoder().decode(InboxItem.self, from: Data(#"{"id":"w1","kind":"check_off","task_id":"t","title":"x","applied":true}"#.utf8))
        #expect(saved.applied == true)
        // A queue written by an earlier build still opens.
        let old = #"[{"cid":"abc12345","change":{"addTodo":{"title":"Milk","top":false}},"created":0,"attempts":0,"nextTry":0}]"#
        #expect(try JSONDecoder().decode([WatchStore.Pending].self, from: Data(old.utf8)).first?.applied == nil)
        #expect(WatchStore.undoTime > 3, "sent only after Undo is gone")
    }
}
