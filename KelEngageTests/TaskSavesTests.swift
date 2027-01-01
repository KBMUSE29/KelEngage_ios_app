import Foundation
import Testing
@testable import KelEngage_ios_app

/// Changing tasks, checklists, Next Action, projects, briefing items, targets and streaks (derive-tasks.js), on made-up
/// documents only, applied as the store would.
@MainActor
@Suite(.enabled(if: Rules.shared.isAvailable))
struct TaskSavesTests {
    private static let today = "2026-12-23"
    private static var next = -90_000
    private static func rev() -> Int { next -= 1; return next }
    private static func s(_ v: String) -> JSONValue { .string(v) }
    private static func n(_ v: Double) -> JSONValue { .number(v) }

    private final class World {
        var docs: [String: [String: JSONValue]]
        init(_ docs: [String: [String: JSONValue]]) { self.docs = docs }
        var state: [String: JSONValue] {
            StoreCopy.state(from: Dictionary(uniqueKeysWithValues: docs.map { ($0.key, StoreDoc(path: $0.key, version: 1, data: .object($0.value))) }))
        }
        @discardableResult func save(_ request: StoreCopy.Save) throws -> StoreCopy.SavePlan {
            let plan = try StoreCopy.plan(request, state: state, revision: TaskSavesTests.rev(), today: TaskSavesTests.today, now: .now)
            if let problem = plan.problem { throw StoreCopy.SaveError.rules(problem) }
            for op in plan.ops {
                let o = try #require(op.object), data = try #require(o["data"]?.object)
                guard case .string(let path)? = o["path"] else { throw StoreCopy.SaveError.notLoaded }
                #expect(o["op"] == .string("set") || docs[path] != nil)
                docs[path] = o["op"] == .string("set") ? data : (docs[path] ?? [:]).merging(data) { $1 }
            }
            return plan
        }
        func derive<T: Decodable>(_ name: String, _ arg: String = "", as type: T.Type) throws -> T {
            try Rules.shared.derive(name, state: state, revision: TaskSavesTests.rev(), today: TaskSavesTests.today, arg: arg, as: type)
        }
        func lists() throws -> ActionsLists { try derive("actions", as: ActionsLists.self) }
        func form(_ id: String) throws -> TaskForm { try #require(try derive("taskForm", id, as: TaskFormData?.self)).form }
        func texts(_ id: String) throws -> [String] { try #require(try derive("task", id, as: TaskDetail?.self)).checklist.map(\.words) }
    }

    private static func task(_ id: String, _ title: String, _ order: Double, _ more: [String: JSONValue] = [:]) -> [String: JSONValue] {
        ["id": s(id), "title": s(title), "order": n(order), "status": s("queued"), "project_id": .null, "places": .array([])].merging(more) { $1 }
    }
    private static func world() -> World {
        World([
            "meta/settings": ["schema_version": n(2), "store": .object(["switched": s("2026-12-23T00:00:00Z")]),
                              "health": .object(["dailyCalorieTarget": n(2000), "macroTargets": .object(["p": n(150), "c": n(200), "f": n(60)]), "goalWeightKg": n(90.05), "units": s("imperial"), "cutover": s("2026-11-01")])],
            "groups/g1": ["id": s("g1"), "name": s("Home"), "order": n(1)], "groups/g2": ["id": s("g2"), "name": s("Software"), "order": n(2)],
            "projects/p1": ["id": s("p1"), "name": s("Deck"), "group_id": s("g1"), "priority": n(1), "status": s("active")],
            "projects/p2": ["id": s("p2"), "name": s("Shed"), "group_id": s("g1"), "priority": n(2), "status": s("active")],
            "tasks/a": task("a", "Books", 1, ["due": s("2026-12-20"), "minutes": n(10), "places": .array([s("home")]),
                                              "checklist": .array([.object(["id": s("ck-1"), "text": s("Pack"), "done": .bool(true)]), .object(["id": s("ck-2"), "text": s("Drive"), "done": .bool(false)])])]),
            "tasks/b": task("b", "Dentist", 2), "tasks/c": task("c", "Tags", 3, ["due": s("2026-12-25")]),
            "tasks/s1": task("s1", "Boards", 1, ["project_id": s("p1"), "status": s("next")]), "tasks/s2": task("s2", "Paint", 2, ["project_id": s("p1")]),
            "briefings/b-20261223-am": ["id": s("b-20261223-am"), "created": s("2026-12-23T11:00:00.000Z"), "title": s("Morning"),
                                        "sections": .array([.object(["key": s("email"), "title": s("Email"), "items": .array([.object([
                                            "text": s("Made-up school form"), "link": s("https://mail.google.com/mail/u/0/#inbox/18c2f0a1b2c3d4e5")])])])])],
        ])
    }

    @Test func anEditSavesOnlyWhatChangedAndNeverOverSomethingNewer() throws {
        let w = Self.world(), was = try w.form("a")
        var form = was
        form.title = " Library  books "; form.due = ""; form.repeat_unit = "weeks"; form.repeat_every = 2
        w.docs["tasks/a"]?["minutes"] = Self.n(45)   // changed elsewhere; not touched here
        try w.save(.taskEdit("a", form, was: was))
        let now = try w.form("a")
        #expect(now.title == "Library books" && now.due.isEmpty && now.minutes == 45 && now.repeat_unit == "weeks" && now.repeat_every == 2)
        // The same field changed on both sides is refused.
        var other = was
        other.title = "Something else"
        #expect(throws: StoreCopy.SaveError.self) { try w.save(.taskEdit("a", other, was: was)) }
        #expect(try w.form("a").title == "Library books")
        var bad = now
        bad.link = "http://example.com"
        #expect(throws: StoreCopy.SaveError.self) { try w.save(.taskEdit("a", bad, was: now)) }
    }
    @Test func movingATaskIntoAProjectDropsItsRepeat() throws {
        let w = Self.world(), was = try w.form("b")
        var form = was
        form.project_id = "p2"; form.title = "Call"
        try w.save(.taskEdit("b", form, was: was))
        #expect(w.docs["tasks/b"]?["project_id"] == .string("p2") && w.docs["tasks/b"]?["status"] == .string("next") && w.docs["tasks/b"]?["title"] == .string("Call"))
    }
    @Test func aToDoIsAddedWithItsDetailsAndOnlyAPlainOneCanWait() throws {
        let w = Self.world()
        let form = TaskForm(title: "New", notes: "Why", due: "2026-12-30", minutes: 15, places: ["phone"], link: "https://example.com/x")
        let plain = StoreCopy.Save.taskAdd(form, id: "t-1", first: true, waiting: .init(person: "Sam", followUp: "2026-12-26"))
        #expect(plain.canWait)
        #expect(try w.save(plain).ops.allSatisfy { $0.object?["op"] == .string("set") })
        let waiting = try w.derive("waiting", as: WaitingLists.self)
        #expect((waiting.soon + waiting.later).map(\.person) == ["Sam"])
        // A second try of the same sheet adds nothing.
        #expect(try w.save(plain).ops.isEmpty)
        let pinned = StoreCopy.Save.taskAdd(TaskForm(title: "Pinned"), id: "t-2", next: true)
        #expect(!pinned.canWait)
        try w.save(pinned)
        #expect(try w.lists().next_five.map(\.id) == ["t-2"])
        #expect(!StoreCopy.Save.taskAdd(TaskForm(title: "Step", project_id: "p1"), id: "t-3").canWait)
    }
    @Test func aStepCanGoFirst() throws {
        let w = Self.world()
        try w.save(.taskAdd(TaskForm(title: "Measure", project_id: "p1"), id: "t-3", first: true))
        let page = try #require(try w.derive("project", "p1", as: ProjectPage?.self))
        #expect(page.plan.map(\.id) == ["t-3", "s1", "s2"] && page.plan.map(\.status) == ["next", "queued", "queued"])
    }
    @Test func removingArchivesAndUndoBringsItBack() throws {
        let w = Self.world()
        try w.save(.taskRemove("s1"))
        #expect(try w.derive("task", "s1", as: TaskDetail?.self) == nil)
        #expect(w.docs["tasks/s1"]?["status"] == .string("archived") && w.docs["tasks/s2"]?["status"] == .string("next"))
        try w.save(.taskRestore("s1"))
        #expect(w.docs["tasks/s1"]?["status"] == .string("next") && w.docs["tasks/s2"]?["status"] == .string("queued"))
    }
    @Test func waitingMovesTheNextStepUp() throws {
        let w = Self.world()
        try w.save(.taskWait("s1", .init(person: "Lumber yard", followUp: "2026-12-26")))
        #expect(w.docs["tasks/s1"]?["status"] == .string("waiting") && w.docs["tasks/s2"]?["status"] == .string("next"))
        #expect(throws: StoreCopy.SaveError.self) { try w.save(.taskWait("s1", .init(person: "Again"))) }
        #expect(throws: StoreCopy.SaveError.self) { try w.save(.taskWait("s2", .init(person: "  "))) }
    }
    @Test func listsAreReorderedOnlyWhileTheyAreTheSame() throws {
        let w = Self.world()
        try w.save(.todosMoved(["c", "a", "b"], was: ["a", "b", "c"], item: "c", priority: .normal))
        #expect(try w.lists().all_todos.map(\.id) == ["c", "a", "b"])
        #expect(throws: StoreCopy.SaveError.self) { try w.save(.todosMoved(["a", "b", "c"], was: ["a", "b", "c"], item: "c", priority: .normal)) }
        try w.save(.taskMove("b", toTop: true))
        #expect(try w.lists().all_todos.first?.id == "b")
        let plan = try w.save(.planOrder("p1", ["s2", "s1"], was: ["s1", "s2"]))
        #expect(plan.ops.count == 2)   // one op per document
        #expect(w.docs["tasks/s2"]?["status"] == .string("next"))
        try w.save(.projectsOrder("g1", ["p2", "p1"], was: ["p1", "p2"]))
        #expect(try w.derive("projects", as: ProjectsLists.self).groups[0].projects.map(\.id) == ["p2", "p1"])
    }
    @Test func highIsFirstInBothOrdersAndAMoveCanChangeIt() throws {
        let w = Self.world()
        try w.save(.taskPriority("b", .high))
        try w.save(.taskPriority("a", .low))
        #expect(try w.lists().due_first == ["b", "c", "a"] && w.lists().my_order == ["b", "c", "a"])
        #expect(try w.lists().all_todos.map(\.id) == ["a", "b", "c"])
        // c dropped above b (High) becomes High; undo puts back both.
        try w.save(.todosMoved(["c", "b", "a"], was: ["a", "b", "c"], item: "c", priority: .high))
        #expect(try w.lists().my_order == ["c", "b", "a"] && w.docs["tasks/c"]?["priority"] == .string("high"))
        try w.save(.todosMoved(["a", "b", "c"], was: ["c", "b", "a"], item: "c", priority: .normal))
        #expect(try w.lists().my_order == ["b", "c", "a"] && w.docs["tasks/c"]?["priority"] == .some(.null))
        // The editor shows and saves it too.
        let was = try w.form("b")
        var form = was
        #expect(was.priority == "high")
        form.priority = ""
        try w.save(.taskEdit("b", form, was: was))
        #expect(try w.lists().all_todos.first { $0.id == "b" }?.priority == "")
        try w.save(.taskAdd(TaskForm(title: "New", priority: "high"), id: "t-9"))
        #expect(try w.lists().my_order.first == "t-9")
    }
    @Test func aRepeatingToDoComesBackWithItsPriority() throws {
        let w = Self.world()
        w.docs["tasks/b"]?["repeat"] = .object(["every": Self.n(1), "unit": Self.s("days")])
        try w.save(.taskPriority("b", .high))
        try w.save(.checkOff("b"))
        let copy = try #require(w.docs.first { $0.value["repeat_of"] == .string("b") }), id = String(copy.key.dropFirst(6))
        #expect(copy.value["priority"] == nil)
        #expect(try w.form(id).priority == "high")
    }
    @Test func waitingAndAllProjectsKeepKelsOrder() throws {
        let w = Self.world()
        try w.save(.taskWait("a", .init(person: "Sam", followUp: "2026-12-30")))
        try w.save(.taskWait("b", .init(person: "Lee", followUp: "2026-12-20")))
        func people() throws -> [String] {
            let lists = try w.derive("waiting", as: WaitingLists.self)
            return lists.order.compactMap { id in (lists.soon + lists.later).first { $0.id == id }?.person }
        }
        #expect(try people() == ["Lee", "Sam"])   // overdue first, until it's dragged
        let was = try w.derive("waiting", as: WaitingLists.self).order
        try w.save(.waitingOrder(was.reversed(), was: was))
        #expect(try people() == ["Sam", "Lee"])
        #expect(throws: StoreCopy.SaveError.self) { try w.save(.waitingOrder(was, was: was)) }
        try w.save(.allProjectsOrder(["p2", "p1"], was: ["p1", "p2"]))
        #expect(try w.derive("projects", as: ProjectsLists.self).active.map(\.id) == ["p2", "p1"])
    }
    @Test func aDroppedRowTakesThePriorityOfItsNewPlace() throws {
        let of: (String) -> Priority = { ["a": .high, "b": .high, "d": .low][$0] ?? .normal }
        let rows = ["a", "b", "c", "d"]
        let up = try #require(ListMove(rows, from: [2], to: 0)), down = try #require(ListMove(rows, from: [0], to: 4))
        #expect(up.shown == ["c", "a", "b", "d"] && up.priority(of) == .high)
        #expect(down.shown == ["b", "c", "d", "a"] && down.priority(of) == .low)
        #expect(try #require(ListMove(rows, from: [0], to: 2)).priority(of) == .high)
        #expect(ListMove(rows, from: [1], to: 1) == nil)
        // Rows that don't show keep their places.
        #expect(try #require(ListMove(["a", "c"], from: [1], to: 0)).whole(["a", "b", "c"]) == ["c", "b", "a"])
    }
    @Test func pastDueMovesToTodayAndUndoPutsTheDayBack() throws {
        let w = Self.world()
        #expect(try w.save(.overdueToday).note == "1 moved to today")
        #expect(w.docs["tasks/a"]?["due"] == .string(Self.today) && w.docs["tasks/c"]?["due"] == .string("2026-12-25"))
        try w.save(.overdueUndo(["a": "2026-12-20"], movedTo: Self.today))
        #expect(w.docs["tasks/a"]?["due"] == .string("2026-12-20"))
    }
    @Test func filtersAndTheNextItemComeWithTheLists() throws {
        let todos = try Self.world().lists().all_todos
        #expect(todos.first?.next == "Drive")
        #expect(todos.filter(TodoFilter.quick.keeps).map(\.id) == ["a"])
        #expect(todos.filter(TodoFilter.soon.keeps).map(\.id) == ["a", "c"])
        #expect(todos.filter(TodoFilter.place("phone").keeps).map(\.id) == ["b", "c"])   // no place means anywhere
    }

    @Test func aChecklistIsEditedAndPutBack() throws {
        let w = Self.world()
        try w.save(.checkAdd("a", "- Snacks\n- Card"))
        #expect(try w.texts("a") == ["Pack", "Drive", "Snacks", "Card"])
        try w.save(.checkRename("a", "ck-2", "Drive there", was: "Drive"))
        #expect(throws: StoreCopy.SaveError.self) { try w.save(.checkRename("a", "ck-2", "Walk", was: "Drive")) }
        let arg = #"{"id":"a","op":"clear","item":""}"#
        let undo = try #require(try w.derive("checkUndo", arg, as: ChecklistUndo?.self))
        try w.save(.checkClear("a"))
        #expect(try w.texts("a") == ["Drive there", "Snacks", "Card"])
        try w.save(.checkRestore("a", undo))
        #expect(try w.texts("a") == ["Pack", "Drive there", "Snacks", "Card"])
        // Undo never writes over a checklist changed since.
        #expect(throws: StoreCopy.SaveError.self) { try w.save(.checkRestore("a", undo)) }
        try w.save(.checkUntick("a"))
        #expect(try #require(try w.derive("task", "a", as: TaskDetail?.self)).checklist.allSatisfy { !$0.done })
        try w.save(.checkRemove("a", "ck-1"))
        #expect(try w.texts("a").first == "Drive there")
    }

    @Test func nextActionIsChosenInOrder() throws {
        let w = Self.world()
        try w.save(.nextSet(["s1", "b"], was: []))
        let picker = try w.derive("nextPicker", as: NextPickerData.self)
        #expect(picker.picked.map(\.id) == ["s1", "b"] && picker.max == 7 && !picker.choices.contains { $0.id == "b" })
        try w.save(.next("b", false))
        #expect(try w.lists().next_five.map(\.id) == ["s1"])
        #expect(throws: StoreCopy.SaveError.self) { try w.save(.nextSet(["a"], was: ["s1", "b"])) }
    }

    @Test func projectsAreMadeEditedParkedAndReopened() throws {
        let w = Self.world()
        try w.save(.projectAdd(.init(name: "Fence", group_id: "g1"), id: "p-3"))
        #expect(w.docs["projects/p-3"]?["priority"] == .number(3))
        try w.save(.projectEdit("p1", .init(name: "Back deck", group_id: "g2", link: "https://example.com/d"), was: .init(name: "Deck", group_id: "g1")))
        #expect(w.docs["projects/p1"]?["name"] == .string("Back deck") && w.docs["projects/p1"]?["group_id"] == .string("g2"))
        try w.save(.projectStatus("p1", "done"))
        #expect(w.docs["projects/p1"]?["status"] == .string("done"))
        try w.save(.projectStatus("p1", "active"))
        #expect(w.docs["projects/p1"]?["status"] == .string("active"))
        w.docs["docs/design-p1"] = ["id": Self.s("design-p1"), "project_id": Self.s("p1"), "kind": Self.s("design"), "doc_version": Self.n(3),
                                    "sections": .array([.object(["title": Self.s("Plan"), "text": Self.s("## Wood\n- **Cedar**")])])]
        let doc = try #require(try w.derive("design", "p1", as: DesignDoc?.self))
        #expect(doc.sections.map(\.title) == ["Plan"] && doc.link == "https://example.com/d")
    }
    @Test func designNotesAreCutIntoBlocks() {
        let blocks = MarkdownBlock.blocks("# Top\nOne\ntwo\n\n- a\n  - b\n1. c\n[x] d\n> q\n```\ncode - x\n```")
        #expect(blocks.map(\.kind) == [.heading, .text, .item(mark: "•", indent: 0), .item(mark: "•", indent: 1), .item(mark: "1.", indent: 0), .item(mark: "☑", indent: 0), .quote, .code])
        #expect(blocks.map(\.text) == ["Top", "One\ntwo", "a", "b", "c", "d", "q", "code - x"])
    }

    @Test func aBriefingItemBecomesOneToDoAndAnEmailIsHandled() throws {
        let w = Self.world(), ref = "b-20261223-am|0|0"
        #expect(try w.derive("briefing", as: BriefingData.self).sections.flatMap(\.items).map(\.ref) == [ref])
        let made = try w.derive("briefingTodo", ref, as: TaskFormData.self)
        #expect(made.already == false && made.form.link.hasPrefix("https://mail.google.com"))
        try w.save(.briefingTodo(ref, made.form, id: "t-9", first: false, next: false))
        #expect(w.docs["tasks/t-9"]?["from"]?.object?["thread"] == .string("18c2f0a1b2c3d4e5"))
        #expect(try w.derive("briefing", as: BriefingData.self).sections.flatMap(\.items).first?.todo == true)
        #expect(throws: StoreCopy.SaveError.self) { try w.save(.briefingTodo(ref, made.form, id: "t-10", first: false, next: false)) }
        try w.save(.emailDone(ref))
        #expect(try w.derive("briefing", as: BriefingData.self).sections.isEmpty)
        try w.save(.emailUndo(ref))
        #expect(try w.derive("briefing", as: BriefingData.self).sections.count == 1)
    }

    private static func entry(_ id: String, _ type: String, _ day: String, _ more: [String: JSONValue]) -> [String: JSONValue] {
        ["id": s(id), "type": s(type), "date": s(day), "source": s("manual"), "createdAt": s(day + "T18:00:00.000Z"), "modifiedAt": s(day + "T18:00:00.000Z"), "deviceId": s("d"), "deleted": .bool(false)].merging(more) { $1 }
    }

    @Test func targetsKeepTheExactGoalAndSuggestCalories() throws {
        let w = Self.world()
        w.docs["entries/w1"] = Self.entry("w1", "weight", "2026-12-20", ["kg": Self.n(100)])
        let data = try w.derive("targets", as: TargetsData.self)
        #expect(data.form.goal == "198.5")
        var form = data.form
        form.calories = "2,100"
        try w.save(.targets(form, was: data.form, calc: nil))
        let health = try #require(w.docs["meta/settings"]?["health"]?.object)
        #expect(health["dailyCalorieTarget"] == .number(2100) && health["goalWeightKg"] == .number(90.05))
        #expect(throws: StoreCopy.SaveError.self) { try w.save(.targets(form, was: data.form, calc: nil)) }
        let ask = #"{"height":"70","age":"40","sex":"male","activity":"light","goal":"180","weeks":"12","units":"imperial"}"#
        let answer = try w.derive("suggestCalories", ask, as: CalorieSuggestion.self)
        #expect((1200...2600).contains(answer.calories ?? 0) && answer.problem == nil)
        #expect(try w.derive("suggestCalories", #"{"height":"70","units":"imperial"}"#, as: CalorieSuggestion.self).problem != nil)
    }
    @Test func aMealSaysWhatIsLeftToday() throws {
        let w = Self.world()
        let meal = StoreCopy.Save.typedMeal(.init(description: "Soup", calories: "600", protein: "", carbs: "", fat: "", date: Self.today))
        #expect(try w.save(meal).note == "Meal saved · 1,400 cal left today")
        let earlier = StoreCopy.Save.typedMeal(.init(description: "Soup", calories: "600", protein: "", carbs: "", fat: "", date: "2026-12-22"))
        #expect(try w.save(earlier).note == "Meal saved")
    }
    @Test func aDayIsDoneOnceItHasAMealAndExercise() throws {
        let w = Self.world()
        #expect(throws: StoreCopy.SaveError.self) { try w.save(.dayDone(Self.today, true)) }
        w.docs["entries/m1"] = Self.entry("m1", "meal", Self.today, ["description": Self.s("Soup"), "calories": Self.n(300), "protein": Self.n(1), "carbs": Self.n(1), "fat": Self.n(1), "items": .array([])])
        w.docs["entries/x1"] = Self.entry("x1", "exercise", Self.today, ["activity": Self.s("Running"), "durationMin": Self.n(30), "caloriesBurned": Self.n(300), "distanceKm": Self.n(5)])
        try w.save(.dayDone(Self.today, true))
        #expect(try w.derive("streaks", Self.today, as: StreaksData.self).current == 1)
        try w.save(.dayDone(Self.today, false))
        #expect(try w.derive("streaks", Self.today, as: StreaksData.self).done == false)
        w.docs["entries/x0"] = Self.entry("x0", "exercise", "2026-12-20", ["activity": Self.s("Running"), "durationMin": Self.n(60), "caloriesBurned": Self.n(500), "distanceKm": Self.n(9)])
        let stats = try #require(try w.derive("runStats", as: RunStats?.self))
        #expect(stats.count == 2 && stats.longest_day == "2026-12-20" && stats.runs.first?.versus.contains("faster") == true)
    }
    @Test func finishedThingsShowByDay() throws {
        let w = Self.world()
        w.docs["history/2026-12-21"] = ["id": Self.s("2026-12-21"), "date": Self.s("2026-12-21"), "done": .array([.object(["text": Self.s("Raked leaves"), "ts": Self.s("2026-12-21T18:00:00.000Z")])]), "events": .array([])]
        let history = try w.derive("history", as: HistoryData.self)
        #expect(history.days.map(\.day) == ["2026-12-21"] && history.days[0].done.map(\.text) == ["Raked leaves"])
    }
    @Test func aDescribedWorkoutNeverTakesClaudesCalories() throws {
        let w = Self.world()
        w.docs["entries/w1"] = Self.entry("w1", "weight", "2026-12-20", ["kg": Self.n(100)])
        let arg = #"{"date":"2026-12-23","answer":{"activities":[{"activity":"Walking","durationMin":30,"calories":9999},{"activity":"Squats","sets":[{"exercise":"Squats","reps":8,"weightKg":40}]}]}}"#
        let rows = try #require(try w.derive("exerciseFromWords", arg, as: ExerciseAnswer.self).rows)
        #expect(rows.count == 2 && rows[0].minutes == "30" && rows[1].reps == "8")
        #expect((Double(rows[0].calories) ?? 0) > 0 && rows[0].calories != "9999")
    }

    @Test func noticesOpenTheirPageInTheApp() {
        #expect(NoticePlan.place("kel.due.2026-12-24") == .todos)
        #expect(NoticePlan.place("kel.week.2026-12-27") == .week)
        #expect(NoticePlan.place("kel.date.2026-12-27.0") == .week)
        #expect(NoticePlan.place("kel.failed.x") == nil)
    }
}
