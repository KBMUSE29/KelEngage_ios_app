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
}
