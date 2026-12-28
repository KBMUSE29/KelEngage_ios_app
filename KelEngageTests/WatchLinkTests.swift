import Foundation
import Testing
@testable import KelEngage_ios_app

/// The watch gets the lists after every change on the iPhone, and its face is only woken for lists that differ.
@MainActor
struct WatchLinkTests {
    private func lists(_ at: String, _ title: String) -> Snapshot {
        Snapshot(v: 1, at: at, today: "2026-12-26", focus: nil, todos: [.init(id: "t1", title: title, minutes: nil, project: nil)], groups: [], waiting: nil, health: nil)
    }

    @Test func onlyTheTimeChangingIsTheSameLists() {
        let a = WatchLink.content(lists("2026-12-26T20:00:00.000Z", "Made up"), [])
        #expect(a != nil && a == WatchLink.content(lists("2026-12-26T21:00:00.000Z", "Made up"), []))
        #expect(a != WatchLink.content(lists("2026-12-26T20:00:00.000Z", "Made up 2"), []))
    }

    @Test func aChangeToTheListsIsAnnounced() async {
        let page = StoreChanges(docs: [StoreDoc(path: "tasks/t1", version: 1, data: .object(["title": .string("Made up")]))], seq: 1, more: false)
        let copy = StoreCopy(file: nil, isOn: { true }, changes: { _ in page })
        var told = 0
        copy.onChange = { told += 1 }
        await copy.refresh()
        #expect(told > 0)
    }

    private func item(_ json: String) throws -> InboxItem { try JSONDecoder().decode(InboxItem.self, from: Data(json.utf8)) }

    @Test func weightsAndMealsFromTheWatchWaitForATap() throws {
        let weight = try item(#"{"id":"w1abcdef","kind":"weight","date":"2026-12-28","kg":90.72,"title":"Weight 200 lb"}"#)
        let meal = try item(#"{"id":"w2abcdef","kind":"recent_meal","date":"2026-12-28","key":"oats","name":"Oats","calories":320}"#)
        let note = try item(#"{"id":"w3abcdef","kind":"meal_note","date":"2026-12-28","text":"two eggs"}"#)
        let check = try item(#"{"id":"w4abcdef","kind":"check_off","task_id":"t1","title":"Call"}"#)
        let store = TodayStore(snapshot: nil, inbox: [weight, meal, note, check])
        #expect(store.toConfirm.map(\.id) == ["w1abcdef", "w2abcdef", "w3abcdef"])
        #expect(FromWatch.save(weight, anyway: false) == .weight(value: 90.72, unit: "kg", date: "2026-12-28", confirm: false))
        #expect(FromWatch.save(meal, anyway: false) == .recentMeal(key: "oats", date: "2026-12-28"))
        #expect(FromWatch.save(note, anyway: false) == nil)
        #expect(FromWatch.title(note) == "two eggs" && FromWatch.detail(weight, today: "2026-12-28") == "Today · Weigh-in")
        store.finish("w1abcdef")
        #expect(store.toConfirm.map(\.id) == ["w2abcdef", "w3abcdef"], "handled once, even while the Companion still lists it")
    }
}
