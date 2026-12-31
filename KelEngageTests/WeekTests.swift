import Foundation
import Testing
@testable import KelEngage_ios_app

/// The Weekly Review and the Siri shortcuts. Made-up lists only.
@MainActor
@Suite(.serialized, .enabled(if: Rules.shared.isAvailable)) struct WeekTests {
    private static func s(_ v: String) -> JSONValue { .string(v) }
    private static func doc(_ path: String, _ data: [String: JSONValue]) -> (String, StoreDoc) {
        (path, StoreDoc(path: path, version: 1, data: .object(data.merging(["id": s(String(path.split(separator: "/")[1]))]) { a, _ in a })))
    }
    /// Sat 2026-12-26: the week that ended is Dec 14 to 20.
    private static func docs(plan: JSONValue? = nil, focus: JSONValue? = nil) -> [String: StoreDoc] {
        var meta: [String: JSONValue] = ["schema_version": .number(2), "store": .object(["switched": s("2026-12-23T00:00:00Z")])]
        meta["week_plan"] = plan
        meta["week_focus"] = focus
        return Dictionary(uniqueKeysWithValues: [
            ("meta/settings", StoreDoc(path: "meta/settings", version: 4, data: .object(meta))),
            doc("groups/g1", ["name": s("Home"), "order": .number(1)]),
            doc("projects/p1", ["name": s("Shed"), "group_id": s("g1"), "status": s("active"), "priority": .number(1)]),
            doc("tasks/t1", ["title": s("Buy hinges"), "status": s("next"), "project_id": s("p1"), "order": .number(1)]),
            doc("tasks/t2", ["title": s("Call the vet"), "status": s("next"), "project_id": .null, "due": s("2026-12-26")]),
            doc("log/l1", ["kind": s("done"), "ts": s("2026-12-16T18:00:00Z"), "project_id": s("p1"), "text": s("Shed: Measure the door")]),
            doc("log/l2", ["kind": s("done"), "ts": s("2026-12-24T18:00:00Z"), "project_id": .null, "text": s("This week, not last")]),
            doc("entries/e1", ["type": s("exercise"), "date": s("2026-12-15"), "activity": s("Running"), "durationMin": .number(30), "caloriesBurned": .number(300), "distanceKm": .number(5)]),
            doc("entries/e2", ["type": s("meal"), "date": s("2026-12-15"), "description": s("Soup"), "items": .array([]), "calories": .number(1800), "protein": .number(1), "carbs": .number(1), "fat": .number(1)]),
            doc("entries/e3", ["type": s("meal"), "date": s("2026-12-16"), "description": s("Soup"), "items": .array([]), "calories": .number(2000), "protein": .number(1), "carbs": .number(1), "fat": .number(1)]),
            doc("entries/w1", ["type": s("weight"), "date": s("2026-12-12"), "kg": .number(100)]),
            doc("entries/w2", ["type": s("weight"), "date": s("2026-12-19"), "kg": .number(99)]),
        ])
    }
    private func review(_ docs: [String: StoreDoc], _ revision: Int, today: String = "2026-12-26") throws -> WeekReview {
        try Rules.shared.derive("weekReview", state: StoreCopy.state(from: docs), revision: revision, today: today, as: WeekReview.self)
    }
    private func plan(_ save: StoreCopy.Save, _ docs: [String: StoreDoc]) throws -> StoreCopy.SavePlan {
        let copy = StoreCopy(file: nil, isOn: { true }, changes: { StoreChanges(docs: [], seq: $0, more: false) })
        return try StoreCopy.plan(save, state: StoreCopy.state(from: docs), revision: copy.revision, today: "2026-12-26", now: Date(timeIntervalSince1970: 1_798_300_000))
    }

    @Test func lastWeekInNumbersAndThingsDone() throws {
        let r = try review(Self.docs(), -951)
        #expect(r.from == "2026-12-14" && r.to == "2026-12-20" && r.week == "2026-12-21" && !r.planned && !r.ends_today)
        #expect(r.count == 1 && r.groups.first?.name == "Shed" && r.groups.first?.items == ["Measure the door"])
        #expect(r.now.exercise_minutes == 30 && r.now.distance == 3.1 && r.now.logged_days == 2 && r.now.calories == 1900)
        #expect(r.now.weight_change == -2.2 && r.weight_unit == "lb" && r.before.logged_days == 0 && r.before.weight_change == nil)
        // On a Sunday the week that ends today is the one looked back on.
        let sunday = try review(Self.docs(), -951, today: "2026-12-27")
        #expect(sunday.to == "2026-12-27" && sunday.ends_today && sunday.week == "2026-12-28" && sunday.plan_day && sunday.groups.first?.name == "To-dos")
    }

    /// Kel, 2026-12-27: ten exercises on five days are five workouts.
    @Test func aDayIsOneWorkoutHoweverManyExercises() throws {
        func item(_ id: String, _ day: String, skipped: Bool = false) -> JSONValue {
            .object(["id": Self.s(id), "day": Self.s(day), "activity": Self.s("Squats"), "sets": .number(3), "reps": .number(10)].merging(skipped ? ["skipped": .bool(true)] : [:]) { $1 })
        }
        var docs = Self.docs()
        let week = JSONValue.object(["weekStart": Self.s("2026-12-13"), "generatedAt": Self.s("2026-12-13T12:00:00Z"), "notes": Self.s(""), "feedback": .array([]),
                                     "items": .array([item("a", "2026-12-15"), item("b", "2026-12-15"), item("c", "2026-12-15"), item("d", "2026-12-17"), item("e", "2026-12-17"), item("f", "2026-12-18", skipped: true)])])
        docs["plan/current"] = Self.doc("plan/current", ["schemaVersion": .number(1), "updatedAt": Self.s("2026-12-13T12:00:00Z"), "weeks": .array([week])]).1
        docs["entries/x1"] = Self.doc("entries/x1", ["type": Self.s("exercise"), "date": Self.s("2026-12-15"), "activity": Self.s("Squats"), "planItemId": Self.s("a"), "durationMin": .number(5), "caloriesBurned": .number(20)]).1
        let r = try review(docs, -952)
        #expect(r.now.workouts_planned == 2 && r.now.workouts_done == 1)
        let training = try Rules.shared.derive("training", state: StoreCopy.state(from: docs), revision: -953, today: "2026-12-18", as: TrainingWeek.self)
        #expect(training.total == 2 && training.done == 1)
    }

    @Test func theWeekIsPlannedAsEngageWebDoes() throws {
        let form = WeekForm(week: "2026-12-21", focus: " Finish the shed ", projects: ["p1"], tasks: ["t2", "t1"], lessons: [Lesson(section: "Home", trigger: "T", move: "M", source: "B")])
        let ops = try plan(.week(form), Self.docs()).ops
        #expect(ops.count == 1 && WaitingSave.path(ops[0]) == "meta/settings")
        let data = try #require(ops[0].object?["data"]?.object)
        #expect(data["week_plan"]?.object?["tasks"] == .array([Self.s("t2"), Self.s("t1")]) && data["next_five"]?.object?["ids"] == .array([Self.s("t2"), Self.s("t1")]))
        #expect(data["week_focus"]?.object?["text"] == Self.s("Finish the shed"))
    }

    @Test func aNewerPlanOrFocusIsNeverWrittenOver() throws {
        let newer = JSONValue.object(["week": Self.s("2026-12-21"), "projects": .array([]), "tasks": .array([]), "updated": Self.s("2026-12-26T09:00:00Z")])
        let form = WeekForm(week: "2026-12-21", tasks: ["t1"])
        #expect(try plan(.week(form), Self.docs(plan: newer)).problem != nil)
        #expect(try plan(.week(form), Self.docs(focus: .object(["week": Self.s("2026-12-21"), "text": Self.s("From the web")]))).problem != nil)
        #expect(try plan(.week(WeekForm(week: "2026-12-14")), Self.docs()).problem != nil)
        var opened = form
        opened.was = "2026-12-26T09:00:00Z"
        #expect(try plan(.week(opened), Self.docs(plan: newer)).ops.count == 1)
    }

    @Test func stepsComeFromThePickedProjects() throws {
        func choices(_ ids: String) throws -> WeekChoices {
            try Rules.shared.derive("weekChoices", state: StoreCopy.state(from: Self.docs()), revision: -951, today: "2026-12-26", arg: ids, as: WeekChoices.self)
        }
        #expect(try choices("[]").tasks.flatMap { $0.items.map(\.id) } == ["t2"])
        #expect(try Set(choices(#"["p1"]"#).tasks.flatMap { $0.items.map(\.id) }) == ["t1", "t2"])
        #expect(try choices("[]").projects.first?.items.first?.detail == "Next: Buy hinges")
    }

    /// One entry a day, never lowered, never back after Kel removed it, and no day counted twice.
    @Test func activeCaloriesKeepOneTotalADay() throws {
        func daily(_ id: String, _ date: String, _ kcal: Double, deleted: Bool = false) -> (String, StoreDoc) {
            Self.doc("entries/\(id)", ["type": Self.s("exercise"), "date": Self.s(date), "activity": Self.s("Daily activity"), "source": Self.s("health-sync"), "durationMin": .number(0), "caloriesBurned": .number(kcal), "deleted": .bool(deleted)])
        }
        func ops(_ days: [(String, Double)], _ more: [(String, StoreDoc)] = []) throws -> [[String: JSONValue]] {
            let p = try plan(.dailyActivity(days.map { .init(date: $0.0, kcal: $0.1) }), Self.docs().merging(more) { $1 })
            #expect(p.problem == nil)
            return p.ops.compactMap(\.object)
        }
        let new = try ops([("2026-12-26", 512)])
        #expect(new.count == 1 && new[0]["data"]?.object?["caloriesBurned"] == .number(512) && new[0]["data"]?.object?["source"] == Self.s("health-sync"))
        let more = try ops([("2026-12-26", 600)], [daily("d1", "2026-12-26", 512)])
        #expect(more.count == 1 && more[0]["path"] == Self.s("entries/d1") && more[0]["data"]?.object?["caloriesBurned"] == .number(600))
        #expect(try ops([("2026-12-26", 400)], [daily("d1", "2026-12-26", 512)]).isEmpty)
        #expect(try ops([("2026-12-26", 400)], [daily("d1", "2026-12-26", 300, deleted: true)]).isEmpty)
        #expect(try ops([("2026-12-27", 400), ("2026-12-01", 400), ("2026-12-26", 0)]).isEmpty)
        // Yesterday's run was logged with its calories by hand.
        let run = Self.doc("entries/r1", ["type": Self.s("exercise"), "date": Self.s("2026-12-25"), "activity": Self.s("Running, general"), "source": Self.s("plan"), "durationMin": .number(150), "caloriesBurned": .number(2075)])
        #expect(try ops([("2026-12-25", 2600)], [run]).isEmpty)
        #expect(try ops([("2026-12-25", 500)]).count == 1)
    }

    @Test func overEightHundredCountsThePlannedWorkoutOnce() throws {
        let week = JSONValue.object(["weekStart": Self.s("2026-12-20"), "generatedAt": Self.s("2026-12-20T12:00:00Z"), "notes": Self.s(""), "feedback": .array([]),
                                     "items": .array([.object(["id": Self.s("a"), "day": Self.s("2026-12-26"), "activity": Self.s("Running, general"), "durationMin": .number(60)])])])
        var docs = Self.docs()
        docs["plan/current"] = Self.doc("plan/current", ["schemaVersion": .number(1), "updatedAt": Self.s("2026-12-20T12:00:00Z"), "weeks": .array([week])]).1
        let first = try plan(.dailyActivity([.init(date: "2026-12-26", kcal: 900)]), docs)
        #expect(first.ops.count == 2 && first.ops[1].object?["data"]?.object?["caloriesBurned"] == .number(0))
        let after = WaitingSave(id: "w", schema: 2, ops: first.ops).applied(to: docs)
        #expect(try plan(.dailyActivity([.init(date: "2026-12-26", kcal: 950)]), after).ops.count == 1)
        #expect(try plan(.dailyActivity([.init(date: "2026-12-26", kcal: 700)]), docs).ops.count == 1)
    }

    /// Kel, 2026-12-31: a workout finished on the Watch is logged by itself, once, and is the day's workout.
    @Test func aFinishedIntervalWorkoutIsLoggedOnce() throws {
        let workout = IntervalWorkout(name: "Garage circuit", work: 45, rest: 15, rounds: 4, exercises: ["Squats", "Push-ups", "Made up move"])
        let finish = IntervalFinish(workout: workout, date: "2026-12-26")
        let week = JSONValue.object(["weekStart": Self.s("2026-12-20"), "generatedAt": Self.s("2026-12-20T12:00:00Z"), "notes": Self.s(""), "feedback": .array([]),
                                     "items": .array([.object(["id": Self.s("a"), "day": Self.s("2026-12-26"), "activity": Self.s("Circuit training, moderate"), "durationMin": .number(30)])])])
        var docs = Self.docs()
        docs["plan/current"] = Self.doc("plan/current", ["schemaVersion": .number(1), "updatedAt": Self.s("2026-12-20T12:00:00Z"), "weeks": .array([week])]).1
        let p = try plan(.intervals(finish), docs), entries = p.ops.compactMap { $0.object?["data"]?.object }
        #expect(p.problem == nil && entries.map { $0["activity"] } == [Self.s("Squats"), Self.s("Push-ups"), Self.s("Made up move")])
        // Squats twice: 45 + 15 + 45 seconds. MET 5 at 99 kg.
        #expect(entries.first?["durationMin"] == .number(1.8) && entries.first?["caloriesBurned"] == .number(16) && entries.first?["note"] == Self.s("Garage circuit: 2 rounds"))
        #expect(entries.allSatisfy { if case .number(let kcal)? = $0["caloriesBurned"] { kcal > 0 } else { false } })
        let after = WaitingSave(id: "w", schema: 2, ops: p.ops).applied(to: docs)
        #expect(try plan(.intervals(finish), after).ops.isEmpty, "the same finish again")
        #expect(try plan(.intervals(IntervalFinish(workout: workout, date: "2026-12-26")), after).ops.count == 3, "done a second time")
        func planned(_ docs: [String: StoreDoc]) throws -> Bool? {
            try Rules.shared.derive("snapshot", state: StoreCopy.state(from: docs), revision: .random(in: -99_999 ... -10_000), today: "2026-12-26", as: Snapshot.self).health?.plan?.first?.done
        }
        #expect(try planned(docs) != true)
        #expect(try planned(after) == true)
        var counted = workout
        counted.countedByWatch = true
        let zero = try plan(.intervals(IntervalFinish(workout: counted, date: "2026-12-26")), docs).ops.compactMap { $0.object?["data"]?.object?["caloriesBurned"] }
        #expect(zero == [.number(0), .number(0), .number(0)])
    }

    @Test func aFinishedWorkoutWaitsUntilItIsLogged() async {
        let name = "test-" + UUID().uuidString, finish = IntervalFinish(workout: IntervalWorkout(name: "Made up", exercises: ["Squats"]), date: "2026-12-26")
        defer { Files.remove(name + "-finished.json"); Files.remove(name + "-workouts.json") }
        let book = IntervalBook(prefix: name)
        book.receive(finish)
        book.receive(finish)
        await book.log { _ in throw StoreCopy.SaveError.notLoaded }
        #expect(book.unlogged == [finish] && book.problem != nil)
        let reopened = IntervalBook(prefix: name)
        var saved: [StoreCopy.Save] = []
        await reopened.log { saved.append($0) }
        #expect(saved == [.intervals(finish)] && reopened.unlogged.isEmpty && IntervalBook(prefix: name).unlogged.isEmpty)
        book.save(finish.workout)
        #expect(IntervalBook(prefix: name).workouts == [finish.workout])
    }

    /// Kel, 2026-12-27: what's told to Siri goes to Engage with its day, and nothing said is lost.
    @Test func whatSiriHearsBecomesATodo() throws {
        let t = SiriTodo(title: "Call the plumber", note: "Ask about the valve", urls: [URL(string: "https://example.com/a")!], due: DateComponents(year: 2026, month: 12, day: 29, hour: 15), recurrence: Calendar.RecurrenceRule(calendar: .current, frequency: .weekly, interval: 2), place: ("Home", false))
        #expect(t.due == "2026-12-29" && t.notes.hasPrefix("Ask about the valve\nAt 3:00") && t.notes.contains("arriving at Home") && t.leftOut != nil)
        let save = StoreCopy.Save.siriTodo(t), p = try plan(save, Self.docs())
        let d = try #require(p.ops.first?.object?["data"]?.object)
        #expect(save.canWait && p.ops.count == 1 && WaitingSave.path(p.ops[0])?.hasPrefix("tasks/t-") == true)
        #expect(d["title"] == Self.s("Call the plumber") && d["due"] == Self.s("2026-12-29") && d["link"] == Self.s("https://example.com/a") && d["project_id"] == .null)
        #expect(d["repeat"] == .object(["every": .number(2), "unit": Self.s("weeks")]))
        #expect(SiriTodo(title: "Milk").leftOut == nil && SiriTodo(title: "Milk").due == nil && SiriTodo(title: "Milk").notes.isEmpty)
        #expect(SiriList.named("my grocery list") == SiriList.groceries && SiriList.named("Engage to-dos") == SiriList.todos && SiriList.named("Work") == nil)
    }

    @Test func siriReadsWhatsNext() throws {
        let next = try Rules.shared.derive("whatsNext", state: StoreCopy.state(from: Self.docs()), revision: -951, today: "2026-12-26", as: WhatsNextIntent.Next.self)
        #expect(next.titles.first == "Call the vet")
        #expect(WhatsNextIntent.words(.init(titles: [], more: 0)) == "Nothing is due. Enjoy the day.")
        #expect(WhatsNextIntent.words(.init(titles: ["A", "B"], more: 2)).hasSuffix(", and 2 more."))
    }
}
