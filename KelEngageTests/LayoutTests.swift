import SwiftUI
import Testing
import UIKit
@testable import KelEngage_ios_app

/// Kel's layout of 2026-12-30: what the new pages work out from the rules and from what they're given. All made up.
@MainActor
struct LayoutTests {
    private func state() throws -> [String: JSONValue] {
        // Made up.
        let json = """
        {"waiting":[],"log":[],"meta":{"schema_version":2,"store":{"switched":"2026-01-01T00:00:00.000Z"}},
         "groups":[{"id":"g1","name":"Home","order":1}],
         "projects":[{"id":"p1","name":"Edging made up","group_id":"g1","priority":1,"status":"active"},{"id":"p2","name":"Parked made up","group_id":"g1","priority":2,"status":"parked"}],
         "tasks":[{"id":"s1","title":"Measure","order":1,"project_id":"p1","status":"next","minutes":15,"places":["yard"]},
                  {"id":"s2","title":"Buy","order":2,"project_id":"p1","status":"queued","minutes":30,"places":[]},
                  {"id":"s3","title":"Plan it","order":0,"project_id":"p1","status":"done","places":[]},
                  {"id":"t1","title":"Someday","order":1,"project_id":null,"status":"queued","places":[]},
                  {"id":"t2","title":"Late","order":2,"project_id":null,"status":"queued","due":"2026-12-20","minutes":10,"places":["home"]}]}
        """
        return try JSONDecoder().decode([String: JSONValue].self, from: Data(json.utf8))
    }

    @Test func projectsCarryTheTimeTheirOpenStepsAddUpTo() throws {
        let s = try state()
        let lists = try Rules.shared.derive("projects", state: s, revision: -9001, today: "2026-12-30", as: ProjectsLists.self)
        #expect(lists.active.map(\.id) == ["p1"])
        #expect(lists.active.first?.minutes_left == 45)
        let page = try Rules.shared.derive("project", state: s, revision: -9001, today: "2026-12-30", arg: "p1", as: ProjectPage?.self)
        #expect(page?.minutes_left == 45)
    }

    @Test func aTasksPageHasItsDayTimeAndPlace() throws {
        let s = try state()
        let task = try #require(try Rules.shared.derive("task", state: s, revision: -9001, today: "2026-12-30", arg: "t2", as: TaskDetail?.self))
        #expect(task.due == "2026-12-20" && task.minutes == 10 && task.places == ["home"] && task.repeat == nil)
    }

    @Test func pastDueComesFirstInActions() throws {
        let s = try state()
        let lists = try Rules.shared.derive("actions", state: s, revision: -9001, today: "2026-12-30", as: ActionsLists.self)
        #expect(lists.due_first == ["t2", "t1"])
    }

    @Test func talksAndJournalDaysAreOneListByDate() {
        let talks = [SoulData.Session(id: "a", date: "2026-12-26", mood: nil, mood_label: "", summary: ""), .init(id: "b", date: "2026-12-22", mood: nil, mood_label: "", summary: "")]
        let days = [SoulData.JournalDay(id: "c", date: "2026-12-27", first_line: "", entries: 1, link: nil), .init(id: "d", date: "2026-12-26", first_line: "", entries: 1, link: nil)]
        #expect(LookingBackView.merged(talks, days, .all).map(\.id) == ["day-c", "day-d", "talk-a", "talk-b"])
        #expect(LookingBackView.merged(talks, days, .talks).map(\.id) == ["talk-a", "talk-b"])
        #expect(LookingBackView.merged(talks, days, .journal).map(\.id) == ["day-c", "day-d"])
    }
}
