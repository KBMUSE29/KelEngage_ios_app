import Foundation
import Testing
@testable import KelEngage_ios_app

/// The Now card, the evening, search, What Fits, patterns, the race page and their saves (derive-now.js), on made-up
/// documents only.
@MainActor
@Suite(.enabled(if: Rules.shared.isAvailable))
struct NowTests {
    private static let today = "2026-12-23"   // a Wednesday
    private static var next = -190_000
    private static func s(_ v: String) -> JSONValue { .string(v) }
    private static func n(_ v: Double) -> JSONValue { .number(v) }

    private final class World {
        var docs: [String: [String: JSONValue]]
        init(_ docs: [String: [String: JSONValue]]) { self.docs = docs }
        private var state: [String: JSONValue] { StoreCopy.state(from: Dictionary(uniqueKeysWithValues: docs.map { ($0.key, StoreDoc(path: $0.key, version: 1, data: .object($0.value))) })) }
        private func rev() -> Int { NowTests.next -= 1; return NowTests.next }
        @discardableResult func save(_ request: StoreCopy.Save) throws -> StoreCopy.SavePlan {
            let plan = try StoreCopy.plan(request, state: state, revision: rev(), today: NowTests.today, now: .now)
            if let problem = plan.problem { throw StoreCopy.SaveError.rules(problem) }
            for op in plan.ops {
                let o = try #require(op.object), data = try #require(o["data"]?.object)
                guard case .string(let path)? = o["path"] else { throw StoreCopy.SaveError.notLoaded }
                docs[path] = o["op"] == .string("set") ? data : (docs[path] ?? [:]).merging(data) { $1 }
            }
            return plan
        }
        func derive<T: Decodable>(_ name: String, _ arg: String = "", as type: T.Type) throws -> T {
            try Rules.shared.derive(name, state: state, revision: rev(), today: NowTests.today, arg: arg, as: type)
        }
        func now(_ hour: Int, _ minute: Int = 0, busy: String = "null", skipped: String = "[]", moved: String = "[]", first: String = "null") throws -> NowData {
            try derive("now", #"{"minute":\#(hour * 60 + minute),"busy":\#(busy),"skipped":\#(skipped),"moved":\#(moved),"first":\#(first)}"#, as: NowData.self)
        }
    }
    private static func task(_ id: String, _ title: String, _ more: [String: JSONValue] = [:]) -> [String: JSONValue] {
        ["id": s(id), "title": s(title), "order": n(1), "status": s("queued"), "project_id": .null, "places": .array([])].merging(more) { $1 }
    }
    private static func world(_ more: [String: [String: JSONValue]] = [:]) -> World {
        World([
            "meta/settings": ["schema_version": n(2), "store": .object(["switched": s("2026-12-23T00:00:00Z")]),
                              "health": .object(["dailyCalorieTarget": n(2000), "macroTargets": .object(["p": n(150), "c": n(200), "f": n(60)]), "units": s("imperial"), "cutover": s("2026-10-01")])],
            "groups/g1": ["id": s("g1"), "name": s("Home"), "order": n(1)],
            "projects/p1": ["id": s("p1"), "name": s("Deck"), "group_id": s("g1"), "priority": n(1), "status": s("active")],
            "tasks/big": task("big", "Clear the garage", ["due": s("2026-12-20"), "minutes": n(120)]),
            "tasks/small": task("small", "Return books", ["due": s("2026-12-23"), "minutes": n(20), "notes": s("Ask about the fence panels too")]),
            "tasks/later": task("later", "Fence quote", ["due": s("2027-01-09")]),
            "tasks/step": task("step", "Order boards", ["project_id": s("p1"), "status": s("next")]),
        ].merging(more) { $1 })
    }

    @Test func nowPicksWhatFitsBeforeTheNextEventAndSaysWhy() throws {
        let w = Self.world()
        // Nothing on the calendar: the oldest due is first.
        #expect(try w.now(9).pick?.id == "big")
        #expect(try w.now(9).pick?.why == "Past due. Takes 2 hr.")
        // An hour free: two hours don't fit, twenty minutes do.
        let fit = try w.now(9, busy: "[[600,660]]")
        #expect(fit.pick?.id == "small" && fit.pick?.why == "Due today. Takes 20 min, and you’re free until 10:00 AM.")
        #expect(fit.order == ["big", "small"] && fit.minutes == 140 && fit.then_minutes == 120)
        // During an event there's no free time to promise.
        #expect(try w.now(9, 30, busy: "[[540,600]]").pick?.why == "Past due. Takes 2 hr.")
        // Not Now moves on, and comes round again when everything was put aside.
        #expect(try w.now(9, skipped: #"["big"]"#).pick?.id == "small")
        #expect(try w.now(9, skipped: #"["big","small"]"#).pick?.id == "big")
        #expect(try w.now(9, first: #""step""#).pick?.why == "You picked this to do first.")
    }
    @Test func whatMovedToTomorrowWaitsEvenInNextAction() throws {
        let w = Self.world(["meta/settings": ["schema_version": Self.n(2), "store": .object(["switched": Self.s("2026-12-23T00:00:00Z")]),
                                              "next_five": .object(["ids": .array([Self.s("big")]), "updated": Self.s("2026-12-23T00:00:00Z")])]])
        try w.save(.due(["big", "small"], "2026-12-24"))
        #expect(try w.now(9).pick?.id == "big")   // Due tomorrow and chosen as a Next Action: fine to do early.
        let after = try w.now(9, moved: #"["big","small"]"#)
        #expect(after.pick?.id != "big" && !after.order.contains("big"))
        // Undone, it's due again and comes back by itself.
        try w.save(.overdueUndo(["big": "2026-12-20"], movedTo: "2026-12-24"))
        #expect(try w.now(9, moved: #"["big","small"]"#).pick?.id == "big")
    }
    @Test func aDayWithMoreThanFitsSaysSo() throws {
        let w = Self.world()
        #expect(try w.now(9).too_full == nil)
        // From 6 PM there are three hours, two of them taken; overlapping events count once.
        #expect(try w.now(18, busy: "[[1080,1200],[1110,1200]]").too_full == "About 2 hr 20 min to do, and 1 hr free before 9 PM. Something can wait.")
        #expect(try w.now(22).too_full == nil)
    }
    @Test func toDosMoveToTomorrowTogetherAndBack() throws {
        let w = Self.world()
        #expect(try w.save(.due(["big", "small"], "2026-12-24")).note == "2 moved to tomorrow")
        #expect(w.docs["tasks/big"]?["due"] == Self.s("2026-12-24") && w.docs["tasks/small"]?["due"] == Self.s("2026-12-24"))
        try w.save(.overdueUndo(["big": "2026-12-20", "small": "2026-12-23"], movedTo: "2026-12-24"))
        #expect(w.docs["tasks/big"]?["due"] == Self.s("2026-12-20") && w.docs["tasks/small"]?["due"] == Self.s("2026-12-23"))
        #expect(throws: StoreCopy.SaveError.self) { try w.save(.due(["step"], "2026-12-24")) }
    }
    @Test func theTimersMinutesAreKeptOnTheTask() throws {
        let w = Self.world()
        try w.save(.checkOff("small"))
        try w.save(.took("small", minutes: 32))
        #expect(w.docs["tasks/small"]?["took"] == Self.n(32) && w.docs["tasks/small"]?["status"] == Self.s("done"))
        #expect(try w.save(.took("gone", minutes: 5)).ops.isEmpty)
    }

    private struct Heard: Decodable, Equatable { let title: String, due: String?, minutes: Double? }
    @Test(arguments: [
        ("call dentist tomorrow 10 min", "call dentist", "2026-12-24", 10.0), ("Call Sam 1 hour friday", "Call Sam", "2026-12-25", 60),
        ("Renew tags by jan 5", "Renew tags", "2027-01-05", nil), ("Water plants in 3 days", "Water plants", "2026-12-26", nil),
        ("Wrap gifts tonight, 30m", "Wrap gifts", "2026-12-23", 30), ("Read 20 pages", "Read 20 pages", nil, nil),
        ("Buy what the cat sat", "Buy what the cat sat", nil, nil), ("tomorrow", "tomorrow", nil, nil), ("Pay bill feb 30", "Pay bill feb 30", nil, nil),
    ] as [(String, String, String?, Double?)])
    func aTypedDayAndTimeAreRead(_ typed: String, _ title: String, _ due: String?, _ minutes: Double?) throws {
        #expect(try Self.world().derive("readTodo", typed, as: Heard.self) == Heard(title: title, due: due, minutes: minutes))
    }

    @Test func searchFindsEverythingButSoul() throws {
        let w = Self.world([
            "tasks/old": Self.task("old", "Measure the fence", ["status": Self.s("done"), "done_at": Self.s("2026-12-01T18:00:00Z")]),
            "entries/m1": ["id": Self.s("m1"), "type": Self.s("meal"), "date": Self.s("2026-12-22"), "description": Self.s("Fence-painting sandwich"), "calories": Self.n(400)],
            "soul_journal_index/j1": ["id": Self.s("j1"), "date": Self.s("2026-12-22"), "first_line": Self.s("PRIVATE fence words")],
            "soul_focus/f1": ["id": Self.s("f1"), "text": Self.s("PRIVATE fence focus"), "status": Self.s("active")],
        ])
        let found = try w.derive("search", "FENCE", as: SearchFound.self)
        #expect(Set(found.tasks.map(\.id)) == ["later", "small"] && found.done.map(\.id) == ["old"] && found.food.map(\.id) == ["m1"])
        #expect(found.tasks.first { $0.id == "small" }?.detail.contains("fence panels") == true)
        #expect(try w.derive("search", "private", as: SearchFound.self).isEmpty)
        #expect(try w.derive("search", "  ", as: SearchFound.self).isEmpty)
        #expect(try w.derive("search", "deck", as: SearchFound.self).projects.map(\.id) == ["p1"])
    }

    private static func recipe(_ id: String, _ calories: Double, _ protein: Double) -> [String: JSONValue] {
        ["id": s(id), "name": s("Recipe \(id)"), "servings": n(1), "per_serving": .object(["calories": n(calories), "protein": n(protein), "carbs": n(10), "fat": n(5)]), "ingredients": .array([]), "steps": .array([]), "tags": .array([])]
    }
    @Test func whatFitsLeavesOutWhatGoesOverAndPutsProteinFirst() throws {
        let meal: [String: JSONValue] = ["id": Self.s("m1"), "type": Self.s("meal"), "date": Self.s(Self.today), "description": Self.s("Lunch"), "calories": Self.n(1240), "protein": Self.n(100), "carbs": Self.n(0), "fat": Self.n(0)]
        let w = Self.world(["entries/m1": meal, "recipes/a": Self.recipe("a", 500, 20), "recipes/b": Self.recipe("b", 640, 48), "recipes/c": Self.recipe("c", 900, 80)])
        let fits = try w.derive("whatFits", as: WhatFitsSheet.Fits.self)
        #expect(fits.calories == 760 && fits.protein == 50 && fits.recipes.map(\.id) == ["b", "a"] && fits.recipes.first?.leaves == 120)
        w.docs["meta/settings"]?["health"] = .null
        #expect(try !w.derive("whatFits", as: WhatFitsSheet.Fits.self).has_target)
    }

    @Test func patternsNeedEnoughDaysAndABigEnoughDifference() throws {
        func meals(_ days: ClosedRange<Int>, weekend: Double) -> [String: [String: JSONValue]] {
            Dictionary(uniqueKeysWithValues: days.map { back in
                let day = Days.adding(-back, to: Self.today), w = Calendar.current.component(.weekday, from: Days.date(day)!)
                return ("entries/m\(back)", ["id": Self.s("m\(back)"), "type": Self.s("meal"), "date": Self.s(day), "description": Self.s("Food"), "calories": Self.n(w == 1 || w == 7 ? weekend : 1900)])
            })
        }
        func texts(_ docs: [String: [String: JSONValue]]) throws -> [PatternsView.Finding] { try Self.world(docs).derive("patterns", as: [PatternsView.Finding].self) }
        let found = try texts(meals(1...28, weekend: 2200))
        #expect(found.map(\.text) == ["Weekends run about 300 cal higher than weekdays."] && found.first?.detail == "8 weekend days · 20 weekdays")
        #expect(try texts(meals(1...28, weekend: 1950)).isEmpty)
        #expect(try texts(meals(1...7, weekend: 2600)).isEmpty)
    }

    @Test func aRaceShowsTheLongestRunAndTheNextOne() throws {
        func run(_ id: String, _ day: String, _ km: Double, _ activity: String = "Running") -> [String: JSONValue] {
            ["id": Self.s(id), "type": Self.s("exercise"), "date": Self.s(day), "activity": Self.s(activity), "durationMin": Self.n(60), "distanceKm": Self.n(km), "caloriesBurned": Self.n(500)]
        }
        func plan(_ date: String) -> [String: JSONValue] {
            ["schemaVersion": Self.n(1), "updatedAt": Self.s("2026-12-20T12:00:00.000Z"), "goals": .array([.object(["id": Self.s("g1"), "name": Self.s("Made-up half marathon"), "type": Self.s("race"), "date": Self.s(date)])]), "weeks": .array([])]
        }
        let w = Self.world(["plan/current": plan("2027-04-17"), "entries/r1": run("r1", "2026-12-22", 11.43), "entries/r2": run("r2", "2026-12-15", 8), "entries/w1": run("w1", "2026-12-16", 20, "Walking")])
        let race = try #require(try w.derive("race", "g1", as: RaceView.Race?.self))
        #expect(race.goal == 13.1 && race.longest == 7.1 && race.days_left == 115 && race.week == 7.1 && race.last_week == 5)
        #expect(race.next?.distance == 8 && race.next?.day == "2026-12-26" && race.note == nil && race.weeks.count == 8)
        w.docs["plan/current"] = plan("2026-12-30")
        let close = try #require(try w.derive("race", "g1", as: RaceView.Race?.self))
        #expect(close.next == nil && close.note != nil)
        #expect(try w.derive("race", "gone", as: RaceView.Race?.self) == nil)
    }
    @Test func onlyOneThingIsTheMonthsFocus() throws {
        let w = Self.world(["soul_focus/f1": ["id": Self.s("f1"), "text": Self.s("Listen first"), "status": Self.s("active")], "soul_focus/f2": ["id": Self.s("f2"), "text": Self.s("Walk more"), "status": Self.s("active")]])
        try w.save(.monthFocus("f1", true))
        try w.save(.monthFocus("f2", true))
        #expect(try w.derive("monthFocus", as: MonthFocus.self) == MonthFocus(id: "f2", text: "Walk more"))
        try w.save(.monthFocus("f2", false))
        #expect(try w.derive("monthFocus", as: MonthFocus.self).id == nil)
    }
    @Test func theWeeksSuggestionIsTheOldestPastDue() throws {
        struct Suggestion: Decodable { let id: String }
        let w = Self.world()
        #expect(try w.derive("weekSuggestion", as: Suggestion?.self) == nil)   // three days late isn't old
        w.docs["tasks/big"]?["due"] = Self.s("2026-12-01")
        #expect(try w.derive("weekSuggestion", as: Suggestion?.self)?.id == "big")
        try w.save(.next("big", true))
        #expect(try w.derive("weekSuggestion", as: Suggestion?.self) == nil)
    }
    @Test func aWaitingStepSaysWhoAndSinceWhen() throws {
        let w = Self.world()
        try w.save(.taskWait("step", .init(person: "Sam", followUp: "")))
        let id = try #require(w.docs.keys.first { $0.hasPrefix("waiting/") })
        w.docs[id]?["since"] = Self.s("2026-12-13")
        #expect(try #require(try w.derive("project", "p1", as: ProjectPage?.self)).plan.first?.waiting == "Waiting on Sam, 10 days")
    }
    @Test func aDayWithExerciseButNoMealsIsInTheBurnedChart() throws {
        let w = Self.world(["entries/x": ["id": Self.s("x"), "type": Self.s("exercise"), "date": Self.s("2026-12-21"), "activity": Self.s("Plank"), "durationMin": Self.n(10), "caloriesBurned": Self.n(40)]])
        let t = try w.derive("trends", "30", as: TrendsData.self)
        #expect(t.calories.isEmpty && t.active.map(\.value) == [40] && t.says.burned == "You exercised on 1 of 30 days.")
    }

    // MARK: Kept on this iPhone

    private func defaults() -> UserDefaults { let name = "NowTests-\(UUID().uuidString)"; return UserDefaults(suiteName: name)! }
    @Test func notNowFirstThingAndClosedLastOneDay() {
        let d = defaults(), m = DayMemory(d)
        m.setFirst("t1", for: "2026-12-24"); m.skip("a", on: "2026-12-23"); m.skip("b", on: "2026-12-23"); m.close("2026-12-23")
        let again = DayMemory(d)
        #expect(again.skipped("2026-12-23") == ["a", "b"] && again.skipped("2026-12-24").isEmpty)
        again.move(["c"], on: "2026-12-23")
        #expect(again.moved("2026-12-23") == ["c"] && again.moved("2026-12-24").isEmpty)
        #expect(again.first("2026-12-24") == "t1" && again.first("2026-12-23") == nil)
        #expect(again.isClosed("2026-12-23") && !again.isClosed("2026-12-24"))
        again.skip("t1", on: "2026-12-24")
        #expect(again.first("2026-12-24") == nil)
    }
    @Test func theTimerKeepsItsMinutesUntilTheyAreSaved() async {
        let d = defaults(), timer = FocusTimer(d, isQuiet: true), start = Date.now
        timer.start("t1", "Made up", minutes: 15, now: start)
        timer.more(now: start)
        #expect(timer.session?.end == start.addingTimeInterval(1200))
        var saved: [StoreCopy.Save] = []
        await timer.finish(now: start.addingTimeInterval(1080)) { if case .checkOff = $0 { saved.append($0) } else { throw StoreCopy.SaveError.offline } }
        #expect(timer.session == nil && timer.unsaved == ["t1": 18] && saved.count == 1)
        await FocusTimer(d, isQuiet: true).flush { saved.append($0) }
        #expect(saved.count == 2 && FocusTimer(d, isQuiet: true).unsaved.isEmpty)
    }
    @Test func eveningAndFreshness() throws {
        let cal = Calendar.current, at = { (h: Int) in cal.date(bySettingHour: h, minute: 0, second: 0, of: .now)! }
        #expect(!Evening.isNow(at(19), starts: 20) && Evening.isNow(at(20), starts: 20) && !Evening.isNow(at(23), starts: 0))
        #expect(Freshness.isFresh(.now.addingTimeInterval(-60)) && !Freshness.isFresh(.now.addingTimeInterval(-3600)))
        #expect(cal.component(.hour, from: NoticeActions.tonight(at(18))) == 20 && NoticeActions.tonight(at(21)) == at(23))
    }
}
