import Foundation
import Testing
import UIKit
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
        #expect(plan.note.hasPrefix("Granola bar logged") && d?["type"] == Self.s("meal") && d?["calories"] == Self.n(380))
        #expect(Self.list(d?["items"]).first?.object?["quantity"] == Self.s("2 × 1 bar (40 g)"))
        #expect(Self.list(d?["items"]).first?.object?["foodId"] == Self.s("off:0123456789012"))
        Self.envelopeIsWebs(d, source: "barcode")
    }

    @Test(.enabled(if: Rules.shared.isAvailable)) func aRecentMealIsACopyOfTheUsualOne() throws {
        let (plan, d) = try Self.save(.recentMeal(key: "big lunch", date: "2026-12-23"))
        #expect(plan.note.hasPrefix("Big lunch logged · ") && d?["calories"] == Self.n(2500) && d?["date"] == Self.s("2026-12-23"))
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

    @Test(.enabled(if: Rules.shared.isAvailable)) func aBigJumpInWeightAsksFirstAndANoteIsKept() throws {
        // 85 kg on the 23rd; 100 kg the same day is a jump from it.
        let (jump, _) = try Self.save(.weight(value: 220.5, unit: "lb", date: "2026-12-23"))
        #expect(jump.ops.isEmpty && jump.confirm == true && jump.problem?.contains("Save Anyway") == true)
        let (ok, d) = try Self.save(.weight(value: 220.5, unit: "lb", date: "2026-12-23", note: "After the holidays", confirm: true))
        #expect(ok.ops.count == 1 && d?["note"] == Self.s("After the holidays"))
        let (small, _) = try Self.save(.weight(value: 187.0, unit: "lb", date: "2026-12-23"))
        #expect(small.ops.count == 1 && small.problem == nil)
    }

    @Test(.enabled(if: Rules.shared.isAvailable)) func aMealEnteredByHandIsSavedWithItsNumbers() throws {
        let (plan, d) = try Self.save(.typedMeal(.init(description: "Toast", calories: "250", protein: "8", carbs: "", fat: "4,5", date: "2026-12-23")))
        #expect(plan.note.hasPrefix("Meal saved") && d?["type"] == Self.s("meal") && d?["calories"] == Self.n(250))
        #expect(d?["carbs"] == Self.n(0) && d?["items"] == .array([]))      // a blank macro counts as 0
        Self.envelopeIsWebs(d, source: "manual")
        let (none, _) = try Self.save(.typedMeal(.init(description: "Toast", calories: "", protein: "", carbs: "", fat: "", date: "2026-12-23")))
        #expect(none.ops.isEmpty && none.problem == "Enter the calories (a number).")
        let (later, _) = try Self.save(.typedMeal(.init(description: "Toast", calories: "1", protein: "", carbs: "", fat: "", date: "2027-01-01")))
        #expect(later.problem == "Pick a day, today or earlier.")
    }

    @Test(.enabled(if: Rules.shared.isAvailable)) func exerciseIsLoggedWithMETCaloriesOneEntryPerRow() throws {
        let state = Self.state()
        func ex(_ arg: String) throws -> JSONValue {
            try Rules.shared.derive("exercise", state: state, revision: -801, today: "2026-12-23", arg: arg, as: JSONValue.self)
        }
        let hits = try ex(#"{"op":"search","q":"rowing"}"#).object?["hits"]
        #expect(Self.list(hits).isEmpty == false)
        guard let name = Self.list(hits).first?.object?["name"], case .string(let n) = name else { Issue.record("no hit"); return }
        var row = try #require(try ex(#"{"op":"pick","name":"\#(n)","date":"2026-12-23"}"#).object?["row"])
        let rowJSON = String(decoding: try JSONEncoder().encode(row), as: UTF8.self)
        row = try #require(try ex(#"{"op":"update","row":\#(rowJSON),"patch":{"minutes":"30"},"date":"2026-12-23"}"#).object?["row"])
        guard case .string(let cal)? = row.object?["calories"], let kcal = Double(cal) else { Issue.record("no calories"); return }
        #expect(kcal > 100 && kcal < 600)                                  // from the MET table and the 85 kg weigh-in
        var watch = row.object ?? [:]; watch["watch"] = .bool(true)
        let (plan, d) = try Self.save(.exercise(date: "2026-12-23", rows: [row, .object(watch)]))
        #expect(plan.ops.count == 2 && plan.note == "2 exercises saved")
        #expect(d?["type"] == Self.s("exercise") && d?["durationMin"] == Self.n(30) && d?["caloriesBurned"] == Self.n(kcal))
        let second = plan.ops.last?.object?["data"]?.object
        #expect(second?["caloriesBurned"] == Self.n(0) && second?["note"] == Self.s("Counted by Apple Watch"))
        let (none, _) = try Self.save(.exercise(date: "2026-12-23", rows: []))
        #expect(none.problem == "Add an exercise first.")
    }

    @Test(.enabled(if: Rules.shared.isAvailable)) func weighInsAndExerciseAreEditedAsTheWebEditsThem() throws {
        let (w, wd) = try Self.save(.editWeight("e4", value: "186", note: "Morning", confirm: false))
        #expect(w.note == "Weigh-in saved" && wd?["note"] == Self.s("Morning") && w.ops.first?.object?["op"] == Self.s("update"))
        let (far, _) = try Self.save(.editWeight("e4", value: "250", note: "", confirm: false))
        #expect(far.confirm == true && far.ops.isEmpty)
        let (x, xd) = try Self.save(.editExercise("e3", .init(activity: "Run", minutes: "40", calories: "410", distance: "4", note: "")))
        #expect(x.note == "Exercise saved" && xd?["durationMin"] == Self.n(40) && xd?["caloriesBurned"] == Self.n(410))
        guard case .number(let km)? = xd?["distanceKm"] else { Issue.record("no distance"); return }
        #expect(abs(km - 6.44) < 0.01)                                     // 4 mi, stored in km
        let (bad, _) = try Self.save(.editExercise("e3", .init(activity: "", minutes: "40", calories: "1", distance: "", note: "")))
        #expect(bad.problem == "Name the activity.")
        #expect(!StoreCopy.Save.editExercise("e3", .init(activity: "", minutes: "", calories: "", distance: "", note: "")).retriesOnConflict)
        #expect(StoreCopy.Save.checkOff("t1").retriesOnConflict)
    }

    @Test(.enabled(if: Rules.shared.isAvailable)) func wordListLengthGrowsAndIsSavedWithTheScore() throws {
        var docs = Self.docs
        for (i, day) in ["2026-12-20", "2026-12-21"].enumerated() {
            docs.append(Self.doc("mind/mind-\(day)-words", ["date": Self.s(day), "game": Self.s("words"), "score": Self.n(12), "max": Self.n(12), "id": Self.s("w\(i)")]))
        }
        let state = StoreCopy.state(from: Dictionary(uniqueKeysWithValues: docs.map { ($0.path, $0) }))
        let mind = try Rules.shared.derive("mind", state: state, revision: -811, today: "2026-12-23", as: MindData.self)
        #expect(mind.games.first { $0.id == "words" }?.count == 13)        // two perfect rounds add a word
        let plan = try StoreCopy.plan(.mindScore("words", score: 11, max: 13), state: state, revision: -812, today: "2026-12-23", now: .now)
        #expect(plan.ops.first?.object?["data"]?.object?["max"] == Self.n(13))
    }

    @Test(.enabled(if: Rules.shared.isAvailable)) func aMealsItemsAreChangedAsTheWebChangesThem() throws {
        let toast = Self.doc("entries/e8", ["type": Self.s("meal"), "date": Self.s("2026-12-23"), "createdAt": Self.s("2026-12-23T16:00:00.000Z"),
            "modifiedAt": Self.s("2026-12-23T16:00:00.000Z"), "deviceId": Self.s("kel-engage"), "source": Self.s("manual"), "deleted": .bool(false),
            "description": Self.s("Toast and egg"), "calories": Self.n(310), "protein": Self.n(14), "carbs": Self.n(30), "fat": Self.n(12),
            "items": .array([.object(["name": Self.s("Toast"), "quantity": Self.s("2 slices"), "calories": Self.n(200), "p": Self.n(6), "c": Self.n(30), "f": Self.n(2)]),
                             .object(["name": Self.s("Egg"), "quantity": Self.s("1 large"), "calories": Self.n(70), "p": Self.n(6), "c": Self.n(0), "f": Self.n(5)])])])
        let state = StoreCopy.state(from: Dictionary(uniqueKeysWithValues: (Self.docs + [toast]).map { ($0.path, $0) }))
        let day = try Rules.shared.derive("day", state: state, revision: -813, today: "2026-12-23", arg: "2026-12-23", as: DayLog.self)
        let meal = try #require(day.food.flatMap { $0.meals }.first { $0.id == "e8" })
        #expect(meal.items?.map { $0.name } == ["Toast", "Egg"])
        struct Changed: Decodable { let items: [StoreCopy.Save.MealItem]; let totals: [String: Double] }
        func change(_ arg: String, _ rev: Int) throws -> Changed {
            try Rules.shared.derive("mealItems", state: state, revision: rev, today: "2026-12-23", arg: arg, as: Changed.self)
        }
        let items = #"[{"name":"Toast","quantity":"2 slices","calories":200,"p":6,"c":30,"f":2},{"name":"Egg","quantity":"1 large","calories":70,"p":6,"c":0,"f":5}]"#
        let totals = #"{"calories":310,"protein":14,"carbs":30,"fat":12}"#        // 40 cal Kel typed on top of the items stays
        let one = try change(#"{"op":"amount","i":0,"quantity":"1 slice","items":\#(items),"totals":\#(totals)}"#, -812)
        #expect(one.items[0].calories == 100 && one.items[0].c == 15 && one.totals["calories"] == 210 && one.totals["carbs"] == 15)
        let noEgg = try change(#"{"op":"remove","i":1,"items":\#(items),"totals":\#(totals)}"#, -813)
        #expect(noEgg.items.count == 1 && noEgg.totals["calories"] == 240 && noEgg.totals["fat"] == 7)
        let more = try change(#"{"op":"add","item":{"name":"Butter","quantity":"1 tbsp","calories":"100","f":"11"},"items":\#(items),"totals":\#(totals)}"#, -814)
        #expect(more.items.count == 3 && more.totals["calories"] == 410 && more.totals["fat"] == 23)
        #expect(throws: Rules.RulesError.self) { try change(#"{"op":"add","item":{"name":" "},"items":[],"totals":{}}"#, -815) }

        let edit = StoreCopy.Save.MealEdit(description: "Toast", calories: 210, protein: 8, carbs: 15, fat: 7, items: one.items, as_recipe: true)
        let (plan, _) = try Self.save(.editMeal("e8", edit), extra: [toast])
        #expect(plan.note.hasPrefix("Meal saved, and kept as a recipe") && plan.ops.count == 2)
        #expect(plan.ops.first?.object?["path"].flatMap { if case .string(let p) = $0 { p.hasPrefix("recipes/rc") } else { false } } == true)
        let saved = plan.ops.last?.object?["data"]?.object
        #expect(Self.list(saved?["items"]).count == 2 && saved?["calories"] == Self.n(210))
    }

    @Test(.enabled(if: Rules.shared.isAvailable)) func aSkippedWorkoutIsNotDone() throws {
        let plan = Self.doc("plan/current", ["schemaVersion": Self.n(1), "updatedAt": Self.s("2026-12-20T12:00:00.000Z"), "weeks": .array([
            .object(["weekStart": Self.s("2026-12-20"), "generatedAt": Self.s("2026-12-20T12:00:00.000Z"), "feedback": .array([]), "items": .array([
                .object(["id": Self.s("p1"), "day": Self.s("2026-12-23"), "activity": Self.s("Squats"), "sets": Self.n(3), "reps": Self.n(8), "skipped": .bool(true)])])])])])
        let state = StoreCopy.state(from: Dictionary(uniqueKeysWithValues: (Self.docs + [plan]).map { ($0.path, $0) }))
        let t = try Rules.shared.derive("training", state: state, revision: -821, today: "2026-12-23", as: TrainingWeek.self)
        let item = try #require(t.days.flatMap(\.items).first)
        #expect(item.done == false && item.skipped == true)
    }

    @Test(.enabled(if: Rules.shared.isAvailable)) func anEstimateIsCheckedAsTheWebChecksItAndSavedAsADraftKelSaved() throws {
        let answer = #"{"items":[{"name":"Pizza","quantity":"2 slices","calories":570,"p":24,"c":70,"f":20},{"name":"Total","calories":570}],"calories":570,"protein":24,"carbs":70,"fat":20,"notes":"Assumed cheese."}"#
        let checked = try Rules.shared.derive("checkEstimate", state: Self.state(), revision: -831, today: "2026-12-23", arg: answer, as: MealEstimate?.self)
        #expect(checked?.items.map { $0.name } == ["Pizza"] && checked?.notes == "Assumed cheese.")    // the total row is dropped
        let bad = try Rules.shared.derive("checkEstimate", state: Self.state(), revision: -832, today: "2026-12-23", arg: #"{"items":[],"calories":"lots"}"#, as: MealEstimate?.self)
        #expect(bad == nil)

        let raw = try JSONDecoder().decode(JSONValue.self, from: Data(answer.utf8))
        let meal = StoreCopy.Save.EstimatedMeal(description: "Pizza", date: "2026-12-23", calories: "570", protein: "24", carbs: "70", fat: "20",
                                                items: checked?.items ?? [], raw: raw, as_recipe: true, recipe_id: "rc-made-up-1")
        let (plan, _) = try Self.save(.estimatedMeal(meal))
        #expect(plan.note.hasPrefix("Meal saved, and kept as a recipe") && plan.ops.count == 2)
        #expect(plan.ops.first?.object?["path"] == Self.s("recipes/rc-made-up-1"))
        let d = plan.ops.last?.object?["data"]?.object
        #expect(d?["source"] == Self.s("ai-assisted") && d?["calories"] == Self.n(570) && d?["rawEstimate"] == raw)
        #expect(Self.list(d?["items"]).count == 1 && d?["deviceId"] == Self.s("kel-engage"))
        var noName = meal; noName.description = " "
        #expect(try Self.save(.estimatedMeal(noName)).0.problem == "Give the meal a name.")
        var later = meal; later.date = "2027-01-01"; later.as_recipe = false
        #expect(try Self.save(.estimatedMeal(later)).0.problem == "Pick a day, today or earlier.")
    }

    @Test func estimateErrorsAreSaidPlainlyAndNotSetUpLeavesTypingByHand() {
        typealias E = CompanionAPI.EstimateError
        #expect(E.from(status: 404, body: "Not found")?.notSetUp == true)
        #expect(E.from(status: 503, body: #"{"error":"estimates not set up"}"#)?.message == "Estimates aren't set up yet. Enter the meal by hand for now.")
        #expect(E.from(status: 503, body: #"{"error":"busy"}"#)?.notSetUp == false)
        #expect(E.from(status: 429, body: #"{"error":"daily limit"}"#)?.message.contains("40") == true)
        #expect(E.from(status: 502, body: #"{"error":"out of credit"}"#)?.message == "The Claude account is out of credit.")
        #expect(E.from(status: 403, body: #"{"error":"this key may not ask for estimates"}"#)?.message.contains("Full data") == true)
        #expect(E.from(status: 200, body: "{}") == nil)
    }

    @Test func aMealPhotoIsSentAtMost1568PixelsAndSmall() throws {
        let big = UIGraphicsImageRenderer(size: CGSize(width: 4032, height: 3024), format: { let f = UIGraphicsImageRendererFormat.default(); f.scale = 1; return f }())
            .image { c in UIColor.orange.setFill(); c.fill(CGRect(x: 0, y: 0, width: 4032, height: 3024)) }
        let data = try #require(MealPhoto.jpeg(big))
        let image = try #require(UIImage(data: data))
        #expect(max(image.size.width, image.size.height) == 1568 && data.base64EncodedString().count < 2_000_000)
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
