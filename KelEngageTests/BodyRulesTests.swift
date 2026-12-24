import Foundation
import Testing
@testable import KelEngage_ios_app

/// Body, Mind and Briefing from Engage web's rules (derive-body.js), on made-up documents only.
@MainActor
struct BodyRulesTests {
    private static func doc(_ path: String, _ fields: [String: JSONValue]) -> StoreDoc { StoreDoc(path: path, version: 1, data: .object(fields)) }
    private static func s(_ v: String) -> JSONValue { .string(v) }
    private static func n(_ v: Double) -> JSONValue { .number(v) }

    private static func entry(_ id: String, _ type: String, _ date: String, _ at: String, _ more: [String: JSONValue]) -> StoreDoc {
        var f: [String: JSONValue] = ["type": s(type), "date": s(date), "createdAt": s(at), "modifiedAt": s(at), "deviceId": s("kel-engage"),
                                      "source": s("manual"), "deleted": .bool(false)]
        f.merge(more) { $1 }
        return doc("entries/\(id)", f)
    }

    private static let docs: [StoreDoc] = [
        doc("meta/settings", ["schema_version": n(2), "health": .object([
            "dailyCalorieTarget": n(2000), "macroTargets": .object(["p": n(150), "c": n(200), "f": n(60)]), "units": s("imperial"),
            "goalWeightKg": n(80), "cutover": s("2026-11-01")])]),
        entry("e1", "meal", "2026-12-23", "2026-12-23T15:10:00.000Z", ["description": s("Oatmeal"), "items": .array([]),
              "calories": n(400), "protein": n(20), "carbs": n(60), "fat": n(8)]),
        entry("e2", "meal", "2026-12-23", "2026-12-24T01:30:00.000Z", ["description": s("Chili"), "items": .array([.object(["name": s("Turkey chili")])]),
              "calories": n(700), "protein": n(50), "carbs": n(60), "fat": n(20), "source": s("recipe"), "recipe_id": s("r1")]),
        entry("e3", "exercise", "2026-12-23", "2026-12-23T18:00:00.000Z", ["activity": s("Run"), "durationMin": n(30), "caloriesBurned": n(300)]),
        entry("e4", "weight", "2026-12-23", "2026-12-23T14:00:00.000Z", ["kg": n(85)]),
        entry("e5", "weight", "2026-12-10", "2026-12-10T14:00:00.000Z", ["kg": n(86)]),
        entry("e6", "meal", "2026-12-22", "2026-12-22T19:00:00.000Z", ["description": s("Big lunch"), "items": .array([]),
              "calories": n(2500), "protein": n(90), "carbs": n(300), "fat": n(90)]),
        entry("e7", "meal", "2026-12-21", "2026-12-21T19:00:00.000Z", ["description": s("Gone"), "items": .array([]),
              "calories": n(999), "protein": n(1), "carbs": n(1), "fat": n(1), "deleted": .bool(true)]),
        doc("recipes/r1", ["name": s("Turkey chili"), "servings": n(4), "ingredients": .array([s("2 cups beans"), s("1/2 onion"), s("salt")]),
            "steps": .array([s("Brown the turkey."), s("Simmer.")]), "per_serving": .object(["calories": n(700), "protein": n(50), "carbs": n(60), "fat": n(20)]),
            "tags": .array([s("dinner")])]),
        doc("recipes/r2", ["name": s("Apple salad"), "servings": n(2), "ingredients": .array([s("1 apple")]), "steps": .array([]),
            "per_serving": .object(["calories": n(200), "protein": n(3), "carbs": n(30), "fat": n(8)]), "tags": .array([s("Lunch")])]),
        doc("recipes/r3", ["name": s("Old"), "archived": .bool(true), "per_serving": .object(["calories": n(1)])]),
        doc("mind/mind-2026-12-22-numbers", ["date": s("2026-12-22"), "game": s("numbers"), "score": n(6)]),
        doc("mind/mind-2026-12-23-numbers", ["date": s("2026-12-23"), "game": s("numbers"), "score": n(7)]),
        doc("briefings/b-20261223-1", ["created": s("2026-12-23T13:00:00.000Z"), "title": s("Morning"), "summary": s("A quiet day."),
            "sections": .array([
                .object(["key": s("attention"), "title": s("Needs attention"), "items": .array([.object(["text": s("Renew the car tag"), "flag": .bool(true)])])]),
                .object(["key": s("news"), "title": s("News"), "items": .array([.object(["text": s("Made-up headline"), "link": s("javascript:alert(1)")])])]),
                .object(["key": s("calendar"), "title": s("Calendar"), "items": .array([.object(["text": s("Dropped on the web")])])]),
            ])]),
        doc("briefings/b-20261222-3", ["created": s("2026-12-22T04:00:00.000Z"), "title": s("Evening"), "sections": .array([])]),
    ]

    private static func state() -> [String: JSONValue] { StoreCopy.state(from: Dictionary(uniqueKeysWithValues: docs.map { ($0.path, $0) })) }

    @Test(.enabled(if: Rules.shared.isAvailable)) func aDayIsCountedAsLoggerCountsIt() throws {
        let day = try Rules.shared.derive("day", state: Self.state(), revision: -201, today: "2026-12-23", arg: "2026-12-23", as: DayLog.self)
        let cal = try #require(day.progress?.first)
        #expect(cal.name == "Calories" && cal.consumed == 1100)            // exercise is shown apart, as on the web
        #expect(day.food_count == 2 && day.exercise.first?.name == "Run" && day.exercise_minutes == 30)
        #expect(day.weights.first?.text.contains("lb") == true)
        #expect(day.food.flatMap(\.meals).first { $0.name == "Chili" }?.recipe_id == "r1")
        #expect(day.shares != nil && day.is_today)
        let future = try Rules.shared.derive("day", state: Self.state(), revision: -201, today: "2026-12-23", arg: "2027-01-01", as: DayLog.self)
        #expect(future.day == "2026-12-23")                                 // never a day after today
    }

    @Test(.enabled(if: Rules.shared.isAvailable)) func trendsLeaveOutDeletedEntriesAndMarkTheGoal() throws {
        let t = try Rules.shared.derive("trends", state: Self.state(), revision: -202, today: "2026-12-23", arg: "30", as: TrendsData.self)
        #expect(t.weight.map(\.date) == ["2026-12-10", "2026-12-23"])
        #expect(t.unit == "lb" && t.goal != nil)
        #expect(t.calories.map(\.date) == ["2026-12-22", "2026-12-23"])   // the deleted meal isn't counted
        #expect(t.calories.last?.burned == 300 && t.calorie_target == 2000)
        #expect(t.weight_month.hasPrefix("Last 30 days: down"))
    }

    @Test(.enabled(if: Rules.shared.isAvailable)) func recipesAreMostLoggedFirstAndScale() throws {
        let list = try Rules.shared.derive("recipes", state: Self.state(), revision: -203, today: "2026-12-23", as: RecipeList.self)
        #expect(list.recipes.map(\.name) == ["Turkey chili", "Apple salad"])  // logged once, then by name; archived left out
        #expect(list.tags == ["dinner", "Lunch"])
        let az = try Rules.shared.derive("recipes", state: Self.state(), revision: -203, today: "2026-12-23", arg: "az", as: RecipeList.self)
        #expect(az.recipes.map(\.name) == ["Apple salad", "Turkey chili"])
        let r = try #require(try Rules.shared.derive("recipe", state: Self.state(), revision: -203, today: "2026-12-23", arg: "r1", as: RecipePage?.self))
        #expect(r.scaled.first { $0.k == 2 }?.lines == ["4 cups beans", "1 onion", "salt"])
        #expect(r.logged == 1 && r.steps.count == 2)
        #expect(try Rules.shared.derive("recipe", state: Self.state(), revision: -203, today: "2026-12-23", arg: "r3", as: RecipePage?.self) == nil)
    }

    @Test(.enabled(if: Rules.shared.isAvailable)) func mindShowsTodayAndProgress() throws {
        let m = try Rules.shared.derive("mind", state: Self.state(), revision: -204, today: "2026-12-23", as: MindData.self)
        #expect(m.done == 1 && m.total == 3 && m.streak == 0)
        let numbers = try #require(m.games.first { $0.id == "numbers" })
        #expect(numbers.today == 7 && numbers.yesterday == 6 && numbers.best_before == 6 && numbers.best == 7 && numbers.plays == 2)
    }

    @Test(.enabled(if: Rules.shared.isAvailable)) func briefingIsGroupedAsOnTheWebAndLinksAreSafe() throws {
        let b = try Rules.shared.derive("briefing", state: Self.state(), revision: -205, today: "2026-12-23", as: BriefingData.self)
        #expect(b.title == "Morning" && b.latest)
        #expect(b.sections.map(\.key) == ["attention", "news"])            // calendar is dropped, as on the web
        #expect(b.sections[1].items.first?.link == nil)                     // only https links are kept
        #expect(b.earlier.map(\.title) == ["Morning", "Evening"])
        let older = try Rules.shared.derive("briefing", state: Self.state(), revision: -205, today: "2026-12-23", arg: "b-20261222-3", as: BriefingData.self)
        #expect(older.title == "Evening" && !older.latest)
    }

    @Test(.enabled(if: Rules.shared.isAvailable)) func todayReadsTheStoreLikeLogger() throws {
        let t = try Rules.shared.derive("today", state: Self.state(), revision: -208, today: "2026-12-23", as: StoreToday.self)
        #expect(t.calories.eaten == 1100 && t.calories.target == 2300)    // the run's 300 cal raise the target, as on Logger
        #expect(t.plan.isEmpty && t.todos.isEmpty)
        let store = TodayStore(snapshot: nil)
        let c = store.calories(today: "2026-12-23", live: t.calories)
        #expect(c.total == 1100 && c.left == 1200 && !c.isFromEarlierDay)
    }

    // MARK: - Logger's saves after the switch (made as Engage web makes them)

    private static let plan = doc("plan/current", ["schemaVersion": n(1), "updatedAt": s("2026-12-20T12:00:00.000Z"), "weeks": .array([
        .object(["weekStart": s("2026-12-20"), "generatedAt": s("2026-12-20T12:00:00.000Z"), "feedback": .array([]), "items": .array([
            .object(["id": s("i1"), "day": s("2026-12-23"), "activity": s("Run"), "durationMin": n(30)]),
            .object(["id": s("i2"), "day": s("2026-12-23"), "activity": s("Squats"), "sets": n(3), "reps": n(8)]),
        ])])])])
    private static var saveRevision = -400
    private static func list(_ v: JSONValue?) -> [JSONValue] { if case .array(let a)? = v { a } else { [] } }
    private static func save(_ request: StoreCopy.Save, extra: [StoreDoc] = []) throws -> (StoreCopy.SavePlan, [String: JSONValue]?) {
        saveRevision -= 1
        let state = StoreCopy.state(from: Dictionary(uniqueKeysWithValues: (docs + extra).map { ($0.path, $0) }))
        let plan = try StoreCopy.plan(request, state: state, revision: saveRevision, today: "2026-12-23", now: Date(timeIntervalSince1970: 1_798_070_000))
        return (plan, plan.ops.first?.object?["data"]?.object)
    }
    private static func envelopeIsWebs(_ d: [String: JSONValue]?, source: String) {
        #expect(d?["deviceId"] == s("kel-engage") && d?["source"] == s(source) && d?["deleted"] == .bool(false))
        #expect(d?["createdAt"] == s("2026-12-23T23:53:20.000Z") && d?["modifiedAt"] == d?["createdAt"])
        #expect(d?["test"] == nil)                                         // after the Health cutover, entries count
    }

    @Test(.enabled(if: Rules.shared.isAvailable)) func aWeighInIsSavedInKilograms() throws {
        let (plan, d) = try Self.save(.weight(value: 187.4, unit: "lb", date: "2026-12-23"))
        #expect(plan.ops.count == 1 && plan.note == "Weight saved")
        guard case .number(let kg)? = d?["kg"] else { Issue.record("no kg"); return }
        #expect(abs(kg - 187.4 * 0.45359237) < 0.001 && d?["type"] == Self.s("weight") && d?["date"] == Self.s("2026-12-23"))
        Self.envelopeIsWebs(d, source: "manual")
        let (bad, _) = try Self.save(.weight(value: 20, unit: "lb", date: "2026-12-23"))
        #expect(bad.ops.isEmpty && bad.problem?.contains("80 to 500 lb") == true)
    }

    @Test(.enabled(if: Rules.shared.isAvailable)) func aScannedFoodIsAMealFromTheBarcode() throws {
        let food = ScannedFood(barcode: "0123456789012", name: "Granola bar", quantity: "1 bar (40 g)", servings: 2, calories: 380,
                               protein: 8, carbs: 50, fat: 14, date: "2026-12-23")
        let (plan, d) = try Self.save(.scannedFood(food))
        #expect(plan.note == "Granola bar logged" && d?["type"] == Self.s("meal") && d?["calories"] == Self.n(380))
        #expect(Self.list(d?["items"]).first?.object?["quantity"] == Self.s("2 × 1 bar (40 g)"))
        #expect(Self.list(d?["items"]).first?.object?["foodId"] == Self.s("off:0123456789012"))
        Self.envelopeIsWebs(d, source: "barcode")
    }

    @Test(.enabled(if: Rules.shared.isAvailable)) func aRecentMealIsACopyOfTheUsualOne() throws {
        let (plan, d) = try Self.save(.recentMeal(key: "big lunch", date: "2026-12-23"))
        #expect(plan.note == "Big lunch logged" && d?["calories"] == Self.n(2500) && d?["date"] == Self.s("2026-12-23"))
        Self.envelopeIsWebs(d, source: "copy")
        let (gone, _) = try Self.save(.recentMeal(key: "gone", date: "2026-12-23"))  // deleted, so not recent
        #expect(gone.ops.isEmpty && gone.problem != nil)
    }

    @Test(.enabled(if: Rules.shared.isAvailable)) func trainingDoneLogsThePlannedExercise() throws {
        let (plan, d) = try Self.save(.planDone("i2"), extra: [Self.plan])
        #expect(plan.note == "Squats logged" && d?["type"] == Self.s("exercise") && d?["activity"] == Self.s("Squats"))
        Self.envelopeIsWebs(d, source: "plan")
        let (again, _) = try Self.save(.planDone("i1"), extra: [Self.plan])    // the run e3 is logged, but not from the plan
        #expect(again.problem == nil)
        let (missing, _) = try Self.save(.planDone("nope"), extra: [Self.plan])
        #expect(missing.ops.isEmpty && missing.problem?.contains("plan") == true)
    }

    @Test(.enabled(if: Rules.shared.isAvailable)) func aMealIsEditedAndDeletedNeverRemoved() throws {
        let edit = StoreCopy.Save.MealEdit(description: "Oatmeal with berries", calories: 450, protein: 20, carbs: 70, fat: 8)
        let (plan, d) = try Self.save(.editMeal("e1", edit))
        #expect(plan.ops.first?.object?["op"] == Self.s("update") && d?["calories"] == Self.n(450))
        #expect(d?["modifiedAt"] == Self.s("2026-12-23T23:53:20.000Z") && d?["createdAt"] == nil)   // identity fields stay
        #expect(Self.list(d?["items"]).count == 1)                              // the items still add up to the meal
        let (del, dd) = try Self.save(.deleteEntry("e1"))
        #expect(del.ops.first?.object?["op"] == Self.s("update") && dd?["deleted"] == .bool(true))   // a tombstone, never a delete
        let (restore, _) = try Self.save(.restoreEntry("e7"))
        #expect(restore.ops.count == 1)
        let (bad, _) = try Self.save(.editMeal("e1", .init(description: " ", calories: 1, protein: 0, carbs: 0, fat: 0)))
        #expect(bad.ops.isEmpty && bad.problem != nil)
    }

    @Test(.enabled(if: Rules.shared.isAvailable)) func aToDoIsAddedAsTheWebAddsIt() throws {
        let (plan, d) = try Self.save(.addTodo(title: "Buy stamps", top: true))
        #expect(plan.note == "Added to the top" && d?["title"] == Self.s("Buy stamps") && d?["status"] == Self.s("queued"))
        guard case .string(let path)? = plan.ops.first?.object?["path"] else { Issue.record("no path"); return }
        #expect(path.hasPrefix("tasks/t-i") && d?["id"] == Self.s(String(path.dropFirst(6))))
    }

    // MARK: - Soul (made-up words)

    private static let soulDocs: [StoreDoc] = [
        doc("soul_focus/f1", ["text": s("Walk after lunch"), "status": s("active"), "created": s("2026-12-20T10:00:00.000Z"), "updated": s("2026-12-20T10:00:00.000Z")]),
        doc("soul_focus/f2", ["text": s("Call Mom Sundays"), "status": s("done"), "created": s("2026-12-10T10:00:00.000Z"), "updated": s("2026-12-21T10:00:00.000Z")]),
        doc("soul_sessions/s1", ["date": s("2026-12-22"), "mood": n(4), "summary": s("You talked about a busy week."), "created": s("2026-12-22T20:00:00.000Z")]),
        doc("soul_journal_index/soul-j-2026-12-23", ["date": s("2026-12-23"), "first_line": s("A calm morning."), "drive_file_id": s("abc123"), "entries": n(2)]),
        doc("soul_journal_index/soul-j-2026-12-22", ["date": s("2026-12-22"), "first_line": s("Rain."), "link": s("javascript:alert(1)")]),
    ]

    @Test(.enabled(if: Rules.shared.isAvailable)) func soulShowsWhatTheStoreHasAndNoUnsafeLinks() throws {
        let state = StoreCopy.state(from: Dictionary(uniqueKeysWithValues: (Self.docs + Self.soulDocs).map { ($0.path, $0) }))
        let soul = try Rules.shared.derive("soul", state: state, revision: -501, today: "2026-12-23", as: SoulData.self)
        #expect(soul.allowed && soul.focus.map(\.text) == ["Walk after lunch"] && soul.finished.map(\.text) == ["Call Mom Sundays"])
        #expect(soul.sessions.first?.mood_label == "Good" && soul.sessions.first?.summary.contains("busy week") == true)
        #expect(soul.journal.first?.link == "https://docs.google.com/document/d/abc123/edit" && soul.journal.first?.entries == 2)
        #expect(soul.journal.last?.link == nil)                              // only https links, never a script
        let none = try Rules.shared.derive("soul", state: Self.state(), revision: -502, today: "2026-12-23", as: SoulData.self)
        #expect(!none.allowed && none.focus.isEmpty)                         // no Soul permission: nothing shown
    }

    @Test(.enabled(if: Rules.shared.isAvailable)) func workingOnIsAddedAndFinishedAsTheWebDoes() throws {
        let (add, d) = try Self.save(.soulFocusAdd("  Read before bed "), extra: Self.soulDocs)
        #expect(add.note == "Added" && d?["text"] == Self.s("Read before bed") && d?["status"] == Self.s("active"))
        let (set, sd) = try Self.save(.soulFocusSet("f1", status: "done"), extra: Self.soulDocs)
        #expect(set.ops.first?.object?["op"] == Self.s("update") && sd?["status"] == Self.s("done"))
        let (empty, _) = try Self.save(.soulFocusAdd("   "), extra: Self.soulDocs)
        #expect(empty.ops.isEmpty && empty.problem != nil)
        let (practice, _) = try Self.save(.practice(true), extra: Self.soulDocs)   // no lesson this month
        #expect(practice.ops.isEmpty && practice.problem?.contains("No lesson") == true)
    }

    @Test(.enabled(if: Rules.shared.isAvailable)) func thePalaceShowsItsRouteRunsAndCharacters() throws {
        var docs = Self.docs
        docs.append(Self.doc("mind_palace/current", ["name": Self.s("Home"), "level": Self.n(1), "ranks": .object(["K": Self.s("a lion")]),
            "floors": .array([.object(["id": Self.s("fl1"), "name": Self.s("Ground")])]),
            "rooms": .array([.object(["id": Self.s("r1"), "name": Self.s("Kitchen"), "floor": Self.s("fl1"), "type": Self.s("Room")]),
                             .object(["id": Self.s("r2"), "name": Self.s("Hall"), "floor": Self.s("fl1"), "type": Self.s("Hallway")])])]))
        docs.append(Self.doc("palace_runs/p1", ["palace": Self.s("current"), "date": Self.s("2026-12-22"), "level": Self.n(1), "cards": Self.n(5),
            "right": Self.n(5), "seconds": Self.n(65), "created": Self.s("2026-12-22T20:00:00.000Z")]))
        let state = StoreCopy.state(from: Dictionary(uniqueKeysWithValues: docs.map { ($0.path, $0) }))
        let p = try Rules.shared.derive("palace", state: state, revision: -601, today: "2026-12-23", as: PalaceData.self)
        #expect(p.has && p.name == "Home" && p.best == 5 && p.perfect == 1 && p.best_time == "1:05")
        #expect(p.floors?.first?.rooms.map(\.first) == [1, 6] && p.floors?.first?.rooms.last?.last == 10)
        #expect(p.deck?.count == 52 && p.deck?.first { $0.id == "KS" }?.character.hasPrefix("a lion") == true)
        let none = try Rules.shared.derive("palace", state: Self.state(), revision: -602, today: "2026-12-23", as: PalaceData.self)
        #expect(!none.has)
    }

    @Test(.enabled(if: Rules.shared.isAvailable)) func theListsForTheWatchAndNotificationsComeFromTheStore() throws {
        var docs = Self.docs
        docs.append(Self.doc("tasks/td1", ["title": Self.s("Renew tags"), "status": Self.s("queued"), "order": Self.n(1), "due": Self.s("2026-12-24"),
                                           "project_id": .null, "created": Self.s("2026-12-01T00:00:00.000Z")]))
        let state = StoreCopy.state(from: Dictionary(uniqueKeysWithValues: docs.map { ($0.path, $0) }))
        let snap = try Rules.shared.derive("snapshot", state: state, revision: -701, today: "2026-12-23", as: Snapshot.self)
        #expect(snap.today == "2026-12-23" && snap.todos.map(\.title) == ["Renew tags"])
        #expect(snap.due_soon?.first?.due == "2026-12-24")                  // what the due-tomorrow notification reads
        #expect(snap.health?.calories?.eaten == 1100 && snap.health?.calories?.target == 2000)
        #expect(snap.health?.weight?.kg == 85 && snap.health?.today == "2026-12-23")
    }

    @Test func todaysChangesMapToStoreSaves() {
        #expect(StoreCopy.Save(.mealNote(text: "soup", date: "2026-12-23")) == nil)   // Engage web estimates it
        #expect(StoreCopy.Save(.checkOff(taskID: "t1", title: "x")) == .checkOff("t1"))
        #expect(StoreCopy.Save(.planDone(itemID: "i1", title: "Run", date: "2026-12-23")) == .planDone("i1"))
    }

    @Test(.enabled(if: Rules.shared.isAvailable)) func noPlanSaysSo() throws {
        let w = try Rules.shared.derive("training", state: Self.state(), revision: -206, today: "2026-12-23", as: TrainingWeek.self)
        #expect(!w.has_plan && w.days.isEmpty)
    }

    @Test(.enabled(if: Rules.shared.isAvailable)) func thisWeeksPlanMarksWhatTheLogDid() throws {
        var docs = Self.docs
        docs.append(Self.doc("plan/current", ["schemaVersion": Self.n(1), "updatedAt": Self.s("2026-12-20T12:00:00.000Z"), "weeks": .array([
            .object(["weekStart": Self.s("2026-12-20"), "generatedAt": Self.s("2026-12-20T12:00:00.000Z"), "feedback": .array([]), "items": .array([
                .object(["id": Self.s("i1"), "day": Self.s("2026-12-23"), "activity": Self.s("Run"), "durationMin": Self.n(30)]),
                .object(["id": Self.s("i2"), "day": Self.s("2026-12-24"), "activity": Self.s("Squats"), "sets": Self.n(3), "reps": Self.n(8)]),
            ])])])]))
        docs.append(Self.entry("e9", "exercise", "2026-12-23", "2026-12-23T19:00:00.000Z", ["activity": Self.s("Run"), "durationMin": Self.n(30),
                                                                                          "caloriesBurned": Self.n(300), "source": Self.s("plan")]))
        let state = StoreCopy.state(from: Dictionary(uniqueKeysWithValues: docs.map { ($0.path, $0) }))
        let w = try Rules.shared.derive("training", state: state, revision: -207, today: "2026-12-23", as: TrainingWeek.self)
        #expect(w.has_plan && w.days.count == 7 && w.done == 1 && w.total == 2)
        let today = try #require(w.days.first { $0.is_today })
        #expect(today.items.first?.done == true && today.items.first?.detail == "30 min")
        #expect(w.days.first { $0.day == "2026-12-24" }?.items.first?.detail == "3 × 8")
    }

    @Test(.enabled(if: Rules.shared.isAvailable)) func theGamesUseTheWebsPuzzlesAndSteps() throws {
        let digits = try Rules.shared.call(lib: "NA", fn: "mindNumbers", argsJSON: #"["2026-12-23:numbers:1x", 6]"#)
        #expect(digits.count == 8)                                          // "123456" with its quotes
        let step = try Rules.shared.call(lib: "NA", fn: "spanStep", argsJSON: #"[{"level":4,"misses":0,"best":0,"trial":1,"done":false}, true]"#)
        #expect(step.contains(#""level":5"#) && step.contains(#""best":4"#))
        let words = try Rules.shared.call(lib: "NA", fn: "scoreWords", argsJSON: #"[["apple","boat"], "Apples, kite"]"#)
        #expect(words.contains(#""score":1"#))
    }
}
