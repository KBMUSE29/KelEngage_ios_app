import Foundation
import Testing
@testable import KelEngage_ios_app

private var denver: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/Denver")!
    return calendar
}

private func at(_ day: String, _ hour: Int, _ minute: Int = 0) -> Date { Days.date(day, minutes: hour * 60 + minute, calendar: denver)! }

private func snapshot(due: [Snapshot.DueItem]?, waiting: [Snapshot.Waiting]? = []) -> Snapshot {
    Snapshot(v: 1, at: nil, today: nil, focus: nil, todos: [], groups: [], waiting: waiting, health: nil, due_soon: due)
}

private func due(_ id: String, _ day: String) -> Snapshot.DueItem { .init(id: id, title: "Task \(id)", due: day, project: nil) }

struct BarcodeTests {
    @Test func shortUPCECodesBecomeFullUPCA() {
        #expect(Barcode.digits("04252614", isUPCE: true) == "042100005264")
        #expect(Barcode.digits("01234565", isUPCE: true) == "012345000065")
        #expect(Barcode.digits("04252614") == "04252614", "an EAN-8 is left alone")
    }

    @Test func onlyWholeBarcodesAreLookedUp() {
        #expect(Barcode.digits("0 41220 57628 5") == "041220576285")
        #expect(Barcode.digits("1234567") == nil)
        #expect(Barcode.digits("123456789012345") == nil)
        #expect(Barcode.digits("٠١٢٣٤٥٦٧") == nil, "only 0–9")
        #expect(Barcode.hasValidCheckDigit("4006381333931"))
        #expect(!Barcode.hasValidCheckDigit("4006381333932"))
    }

    @Test func servingsScaleTheTotals() throws {
        let json = #"{"ok":true,"data":{"items":[{"name":"Yogurt (Fage)","quantity":"1 serving (170 g)","calories":90,"p":18,"c":5,"f":0.3,"foodId":"off:1"}],"calories":90,"protein":18,"carbs":5,"fat":0.3,"notes":"x"}}"#
        let food = try #require(try JSONDecoder().decode(FoodAnswer.self, from: Data(json.utf8)).data)
        let logged = food.logged(barcode: "5201054017432", servings: 1.25, date: "2026-12-22")
        #expect(logged.calories == 113 && logged.protein == 22.5 && logged.carbs == 6.3 && logged.fat == 0.4)
        let body = Change.scannedFood(logged).body(cid: "abcd1234", from: "iphone")
        #expect(body["kind"] as? String == "scanned_food" && body["barcode"] as? String == "5201054017432" && body["from"] as? String == "iphone")
        #expect(body["servings"] as? Double == 1.25 && body["name"] as? String == "Yogurt (Fage)" && body["date"] as? String == "2026-12-22")
    }
}

struct ReminderPlanTests {
    let today = "2026-12-22"
    func plan(_ snapshot: Snapshot, links: [ReminderPlan.Link] = [], state: ReminderPlan.State = .open, checkedOff: Set<String> = []) -> [ReminderPlan.Action] {
        ReminderPlan.actions(snapshot: snapshot, isCheckedOff: checkedOff.contains, links: links, state: { _ in state }, today: today)
    }
    func link(_ key: String, _ day: String, title: String? = nil, reported: Bool = false) -> ReminderPlan.Link {
        .init(key: key, title: title ?? "Task \(key.split(separator: ":")[1])", due: day, reminderID: "r", externalID: nil, reported: reported)
    }

    @Test func dueDatesAndFollowUpsGetOneReminderEach() {
        let snap = snapshot(due: [due("a", "2026-12-21"), due("b", "2026-12-23")], waiting: [
            .init(id: "w", title: "Quote", overdue: false, person: "Sam", project: "Siding", follow_up: "2026-12-24"),
            .init(id: "x", title: "No date", overdue: false), .init(id: "y", title: "Far", overdue: false, follow_up: "2027-03-01"),
        ])
        let made = plan(snap).compactMap { if case .create(let want) = $0 { want } else { nil } }
        #expect(made.map(\.key) == ["task:b", "waiting:w"], "not for a day already past, or beyond 30 days")
        #expect(made.last?.title == "Follow up with Sam: Quote")
        #expect(plan(snap, links: [link("task:b", "2026-12-23"), link("waiting:w", "2026-12-24", title: "Follow up with Sam: Quote")]).isEmpty, "nothing to do the second time")
    }

    @Test func completingATodoChecksItOffOnce() {
        let snap = snapshot(due: [due("b", "2026-12-23")])
        #expect(plan(snap, links: [link("task:b", "2026-12-23")], state: .completed) == [.checkOff(taskID: "b", title: "Task b", key: "task:b")])
        #expect(plan(snap, links: [link("task:b", "2026-12-23", reported: true)], state: .completed).isEmpty)
        #expect(plan(snap, links: [link("task:b", "2026-12-23")], state: .completed, checkedOff: ["b"]).isEmpty)
    }

    @Test func completingAFollowUpMarksNothingDone() {
        let waiting = Snapshot.Waiting(id: "w", title: "Quote", overdue: false, follow_up: "2026-12-23")
        let old = link("waiting:w", "2026-12-23", title: "Follow up: Quote")
        #expect(plan(snapshot(due: [], waiting: [waiting]), links: [old], state: .completed).isEmpty)
        var moved = waiting; moved.follow_up = "2026-12-30"
        let actions = plan(snapshot(due: [], waiting: [moved]), links: [old], state: .completed)
        #expect(actions.count == 2 && actions.first == .forget(old), "a new follow-up date gets a new reminder")
    }

    @Test func aMovedDateMovesTheReminderAndADeletedOneStaysDeleted() {
        let old = link("task:b", "2026-12-23")
        let moved = plan(snapshot(due: [due("b", "2026-12-28")]), links: [old])
        guard case .update(_, let want)? = moved.first else { Issue.record("expected an update"); return }
        #expect(want.due == "2026-12-28")
        #expect(plan(snapshot(due: [due("b", "2026-12-23")]), links: [old], state: .missing).isEmpty)
        #expect(plan(snapshot(due: [due("b", "2026-12-28")]), links: [old], state: .missing).count == 2)
    }

    @Test func doneItemsLoseTheirReminderButMissingListsRemoveNothing() {
        let old = link("task:b", "2026-12-23")
        #expect(plan(snapshot(due: []), links: [old]) == [.remove(old)])
        #expect(plan(snapshot(due: []), links: [old], state: .completed) == [.forget(old)])
        #expect(plan(snapshot(due: nil), links: [old]).isEmpty)
        #expect(plan(snapshot(due: [], waiting: nil), links: [link("waiting:w", "2026-12-23")]).isEmpty)
        #expect(plan(snapshot(due: [due("b", "2026-12-23")]), links: [old], checkedOff: ["b"]) == [.remove(old)])
        let full = (0..<64).map { due("t\($0)", "2026-12-23") }
        #expect(!plan(snapshot(due: full), links: [link("task:late", "2026-12-30")]).contains(.remove(link("task:late", "2026-12-30"))), "a cut-off list doesn't mean done")
    }

    @Test func overdueRemindersStayTwoWeeks() {
        #expect(plan(snapshot(due: []), links: [link("task:b", "2026-12-15")]).isEmpty)
        #expect(plan(snapshot(due: []), links: [link("task:b", "2026-12-01")]) == [.remove(link("task:b", "2026-12-01"))])
    }
}

struct NoticePlanTests {
    let all = NoticeSettings(weekAhead: true, dueTomorrow: true, importantDates: true)
    // 2026-12-22 is a Tuesday.
    func notices(_ snapshot: Snapshot?, dates: [ImportantDate] = [], settings: NoticeSettings? = nil, now: Date = at("2026-12-22", 12), checkedOff: Set<String> = []) -> [NoticePlan.Notice] {
        NoticePlan.notices(snapshot: snapshot, isCheckedOff: checkedOff.contains, dates: dates, settings: settings ?? all, now: now, calendar: denver)
    }

    @Test func theEveningBeforeADueDate() {
        let found = notices(snapshot(due: [due("a", "2026-12-23"), due("b", "2026-12-23"), due("c", "2026-12-24")]))
        #expect(found.map(\.id) == ["kel.due.2026-12-23", "kel.due.2026-12-24"])
        #expect(found[0].title == "Due tomorrow: 2" && found[0].body == "Task a\nTask b" && found[0].fire == at("2026-12-22", 18))
        #expect(found[1].title == "Due tomorrow" && found[1].body == "Task c")
        // Only a notice about one thing has buttons.
        #expect(found[0].task == nil && found[1].task == "c" && found[1].canMove)
        #expect(notices(snapshot(due: [due("a", "2026-12-23")]), now: at("2026-12-22", 19)).isEmpty, "not after its time")
        #expect(notices(snapshot(due: [due("a", "2026-12-23")]), checkedOff: ["a"]).isEmpty)
    }

    @Test func theWeekAheadOnSundays() {
        let waiting = Snapshot.Waiting(id: "w", title: "Quote", overdue: false, follow_up: "2026-12-29")
        let snap = snapshot(due: [due("a", "2026-12-26"), due("b", "2026-12-28"), due("c", "2027-01-02"), due("d", "2027-01-03")], waiting: [waiting])
        let weeks = notices(snap, settings: NoticeSettings(weekAhead: true))
        #expect(weeks.map(\.id) == ["kel.week.2026-12-27", "kel.week.2027-01-03"])
        #expect(weeks[0].title == "This week: 3 due" && weeks[0].fire == at("2026-12-27", 17))
        #expect(weeks[0].body == "Mon: Task b\nTue: Follow up: Quote\nSat: Task c")
    }

    @Test func importantDatesAWeekBefore() {
        let mom = ImportantDate(title: "Mom’s birthday", day: "2027-01-04")
        let found = notices(nil, dates: [mom, mom])
        #expect(found.count == 1, "a birthday in both Contacts and a calendar is told once")
        #expect(found.first?.body == "Mom’s birthday is next Monday (Jan 4)." && found.first?.fire == at("2026-12-28", 9))
        #expect(NoticePlan.nextOccurrence(month: 12, day: 21, from: "2026-12-22", calendar: denver) == "2027-12-21")
        #expect(NoticePlan.nextOccurrence(month: 12, day: 22, from: "2026-12-22", calendar: denver) == "2026-12-22")
        #expect(NoticePlan.nextOccurrence(month: 2, day: 29, from: "2026-12-22", calendar: denver) == "2027-02-28")
    }

    @Test func neverMoreThanIOSKeepsAndNothingWhenOff() {
        let dates = (0..<100).map { ImportantDate(title: "Date \($0)", day: "2027-01-10") }
        #expect(notices(nil, dates: dates).count == NoticePlan.limit)
        #expect(notices(snapshot(due: [due("a", "2026-12-23")]), settings: NoticeSettings()).isEmpty)
    }
}

struct CalendarMirrorTests {
    func event(_ day: String, _ hour: Int = 9, id: String = "e") -> CalendarMirror.Event {
        .init(id: id, calendar: "c", title: "Visit", start: at(day, hour), end: at(day, hour + 1), allDay: false, location: nil, in: denver)
    }

    @Test func timesCarryTheLocalOffsetAndAllDayEndsAreNotIncluded() {
        #expect(event("2026-12-23").start == "2026-12-23T09:00:00-07:00" && event("2026-12-23").end == "2026-12-23T10:00:00-07:00")
        let within = CalendarMirror.Event(id: "a", calendar: "c", title: "Trip", start: at("2026-12-23", 0), end: at("2026-12-24", 23, 59), allDay: true, location: "", in: denver)
        #expect(within.start == "2026-12-23" && within.end == "2026-12-25" && within.location == nil)
        let midnight = CalendarMirror.Event(id: "a", calendar: "c", title: "Trip", start: at("2026-12-23", 0), end: at("2026-12-25", 0), allDay: true, location: nil, in: denver)
        #expect(midnight.end == "2026-12-25")
    }

    @Test func aRepeatingEventHasADifferentIDEachDay() {
        #expect(event("2026-12-23").id != event("2026-12-30").id)
    }

    @Test func tooManyEventsShortenTheRangeInsteadOfHidingBusyDays() throws {
        let events = (0..<40).map { event(Days.adding($0 / 4, to: "2026-12-20"), 8 + $0 % 4, id: "e\($0)") }
        let fitted = try CalendarMirror.fitted(from: "2026-12-20", to: "2027-01-31", calendars: [], events: events, maxEvents: 30)
        #expect(fitted.mirror.events.count == 28 && fitted.mirror.to == "2026-12-26", "whole days only")
        #expect(try CalendarMirror.fitted(from: "2026-12-20", to: "2027-01-31", calendars: [], events: events).mirror.to == "2027-01-31")
        #expect(try CalendarMirror.fitted(from: "2026-12-20", to: "2027-01-31", calendars: [], events: events, maxBytes: 2000).json.count <= 2000)
    }

    @Test func requestsUseThePhonesOwnTime() throws {
        let json = #"{"items":[{"id":"wabc123","at":"2026-12-22T18:00:00.000Z","kind":"create_event","title":"Dentist","start":"2026-12-23T07:00:00","end":"2026-12-23T08:00:00","location":"Main St"},{"id":"wabc124","at":"x","kind":"create_event","title":"Trip","start":"2026-12-24T00:00:00","end":"2026-12-26T00:00:00","allDay":true},{"id":"wabc125","at":"x","kind":"create_reminder","title":"Call","due":"2026-12-24"}]}"#
        let items = try JSONDecoder().decode(DeviceRequest.List.self, from: Data(json.utf8)).items
        let visit = try #require(items[0].eventDates(calendar: denver)), trip = try #require(items[1].eventDates(calendar: denver))
        #expect(visit.start == at("2026-12-23", 7) && visit.end == at("2026-12-23", 8))
        #expect(Days.string(trip.end, calendar: denver) == "2026-12-25", "ends within its last day")
        #expect(items[2].due == "2026-12-24")
        #expect(DeviceRequest.localDate("2026-02-30T07:00:00", calendar: denver) == nil)
    }
}

struct TodayStoreTests {
    let today = "2026-12-22"
    func food(_ calories: Double, _ date: String) -> Change {
        .scannedFood(.init(barcode: "12345670", name: "Bar", quantity: nil, servings: 1, calories: calories, protein: 0, carbs: 0, fat: 0, date: date))
    }
    func snap(_ day: String) -> Snapshot {
        Snapshot(v: 1, at: nil, today: day, focus: nil, todos: [], groups: [], waiting: nil,
                 health: .init(today: day, units: nil, calories: .init(eaten: 1200, target: 2000), weight: nil, plan: [.init(id: "p", activity: "Jog", detail: nil, done: false)], recent: nil))
    }

    @Test func scannedFoodCountsBeforeKelEngagePicksItUp() {
        let queue = [
            TodayStore.Pending(cid: "a", change: food(200, today), created: .now, nextTry: .now, serverID: "w1"),
            TodayStore.Pending(cid: "b", change: food(999, "2026-12-21"), created: .now, nextTry: .now),
        ]
        let inbox = [
            InboxItem(id: "w1", at: nil, kind: "scanned_food", title: nil, task_id: nil, item_id: nil, date: today, calories: 200),
            InboxItem(id: "w2", at: nil, kind: "scanned_food", title: nil, task_id: nil, item_id: nil, date: today, calories: 50),
        ]
        let calories = TodayStore(snapshot: snap(today), inbox: inbox, queue: queue).calories(today: today)
        #expect(calories.logged == 1200 && calories.onTheWay == 250 && calories.left == 550 && !calories.isFromEarlierDay)
    }

    @Test func yesterdaysNumbersAreNotShownAsTodays() {
        let store = TodayStore(snapshot: snap("2026-12-21"))
        #expect(store.calories(today: today).logged == 0 && store.calories(today: today).isFromEarlierDay && store.calories(today: today).target == 2000)
        #expect(store.plan(today: today).isEmpty)
    }

    @Test func aChangeLeavesTheListOnlyOnceItWasApplied() {
        let now = Date.now
        func sent(_ id: String, _ ago: TimeInterval) -> TodayStore.Pending {
            .init(cid: id, change: .checkOff(taskID: id, title: id), created: now, nextTry: now, serverID: id, sentAt: now.addingTimeInterval(-ago))
        }
        let queue = [sent("listed", 900), sent("applied", 900), sent("justsent", 20), .init(cid: "unsent", change: food(1, today), created: now, nextTry: now)]
        let inbox = [InboxItem(id: "listed", at: nil, kind: "check_off", title: nil, task_id: "listed", item_id: nil)]
        #expect(TodayStore.stillWaiting(queue, inbox: inbox, asked: now).map(\.cid) == ["listed", "justsent", "unsent"])
    }

    @Test func theSnapshotDecodesWithDueDates() throws {
        let json = #"{"snapshot":{"v":1,"todos":[{"id":"t","title":"Pay","due":"2026-12-23"}],"groups":[],"waiting":[{"id":"w","title":"Quote","project":"Siding","person":"Sam","follow_up":"2026-12-24","overdue":false}],"due_soon":[{"id":"t","title":"Pay","due":"2026-12-23","project":null}]},"inbox":[{"id":"w1","kind":"scanned_food","calories":120,"date":"2026-12-22"}]}"#
        let state = try JSONDecoder().decode(StateResponse.self, from: Data(json.utf8))
        #expect(state.snapshot?.due_soon?.first?.due == "2026-12-23" && state.snapshot?.todos.first?.due == "2026-12-23")
        #expect(state.snapshot?.waiting?.first?.person == "Sam" && state.inbox.first?.calories == 120)
    }
}

struct SoulAndRouteTests {
    @Test func theSoulCardDecodesAsTheCompanionSendsIt() throws {
        let json = #"{"card":{"v":1,"at":"2026-12-22T18:00:00.000Z","today":"2026-12-22","lesson":{"title":"Pause","move":"Breathe.","practice":"One pause.","prompt":"When?","done":true},"week":{"practice":2,"journal":1},"prompt":"When?","working_on":["Patience"],"journaled_today":false}}"#
        struct Answer: Decodable { let card: SoulCard? }
        let card = try #require(try JSONDecoder().decode(Answer.self, from: Data(json.utf8)).card)
        #expect(card.lesson?.done == true && card.week.practice == 2 && card.working_on == ["Patience"])
        let none = try JSONDecoder().decode(Answer.self, from: Data(#"{"card":null}"#.utf8))
        #expect(none.card == nil)
        let noLesson = #"{"v":1,"at":"x","today":"2026-12-22","lesson":null,"week":{"practice":0,"journal":0},"prompt":null,"working_on":[],"journaled_today":false}"#
        #expect(try JSONDecoder().decode(SoulCard.self, from: Data(noLesson.utf8)).lesson == nil)
    }

    @Test func aRouteIsSentInTheCompanionsShape() throws {
        var route = SavedRoute(name: "Arizona loop", mode: .snapped, points: [GeoPoint(lat: 33.4000012, lon: -111.9), GeoPoint(lat: 33.41, lon: -111.91)])
        route.created = Date(timeIntervalSince1970: 1_766_000_000)
        let body = try #require(try JSONSerialization.jsonObject(with: RouteUpload.encoder.encode(RouteUpload(route, updated: Date(timeIntervalSince1970: 1_766_100_000)))) as? [String: Any])
        #expect(body["id"] as? String == route.id.uuidString.lowercased())
        #expect(body["mode"] as? String == "snapped" && body["name"] as? String == "Arizona loop")
        #expect((body["points"] as? [[Double]])?.first == [33.4, -111.9])
        #expect((body["created"] as? String)?.hasSuffix("Z") == true && Set(body.keys) == ["id", "name", "distance", "mode", "points", "created", "updated"])
    }
}

struct RunCueTests {
    @Test func aCueSentToTheWatchArrivesWholeAndGoesStale() {
        let note = RunCueNote(cue: .offLeft, meters: 40, at: Date(timeIntervalSince1970: 1000))
        #expect(RunCueNote(note.message) == note)
        #expect(RunCueNote(RunCueNote(cue: .start, at: note.at).message)?.meters == nil)
        #expect(RunCueNote(["push": Data()]) == nil && RunCueNote(["cue": "sideways", "at": 1000.0]) == nil)
        #expect(note.isFresh(at: note.at + 5) && !note.isFresh(at: note.at + 60))
    }

    @Test func turnsAndOffRouteBecomeSymbolsWithoutWords() {
        #expect(RunCue.turn(-70) == .left && RunCue.turn(80) == .right)
        #expect(RunCue.turn(-120) == .sharpLeft && RunCue.turn(150) == .uTurn)
        #expect(RunCue.offRoute(side: "left") == .offLeft && RunCue.offRoute(side: "behind you") == .offBehind && RunCue.offRoute(side: "") == .off)
        for cue in RunCue.allCases {
            #expect(cue.glyph.rangeOfCharacter(from: .letters) == nil, "\(cue) has no words")
        }
    }

    @Test func theWatchPushCarriesTheSnapshot() throws {
        let snap = Snapshot(v: 1, at: "2026-12-22T19:00:00Z", today: "2026-12-22", focus: nil, todos: [], groups: [], waiting: nil, health: nil)
        let back = try JSONDecoder().decode(WatchPush.self, from: JSONEncoder().encode(WatchPush(host: "c.example", snapshot: snap, inbox: [])))
        #expect(back.snapshot == snap && back.host == "c.example")
    }
}
