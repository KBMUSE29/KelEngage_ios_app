import SwiftUI
import Testing
import UIKit
@testable import KelEngage_ios_app

/// Taps rows on the real Today screen (made-up lists): in build 10 the row's handler was never wired up, so a tap did
/// nothing and said nothing.
@MainActor
struct TodayTapTests {
    static func find(_ label: String, in root: NSObject, depth: Int = 0) -> NSObject? {
        guard depth < 60 else { return nil }
        if root.isAccessibilityElement, root.accessibilityLabel?.contains(label) == true { return root }
        var children = (root.accessibilityElements ?? []).compactMap { $0 as? NSObject }
        if children.isEmpty {
            let count = root.accessibilityElementCount()
            if count > 0, count < 500 { children = (0..<count).compactMap { root.accessibilityElement(at: $0) as? NSObject } }
        }
        if let view = root as? UIView { children += view.subviews }
        for child in children { if let hit = find(label, in: child, depth: depth + 1) { return hit } }
        return nil
    }

    @Test func tappingAToDoOrTrainingOnTodayRecordsIt() async throws {
        let health = Snapshot.Health(today: ISO8601.localDay(), units: "imperial", calories: .init(eaten: 0, target: 2000), weight: nil,
                                     plan: [.init(id: "p1", activity: "Plank made up", detail: "3 × 10", done: false)], recent: [])
        let snapshot = Snapshot(v: 1, at: "2026-12-24T15:00:00Z", today: ISO8601.localDay(), focus: "",
                                todos: [.init(id: "t1", title: "Call the dentist made up", minutes: 10, project: nil)],
                                groups: [], waiting: [], health: health)
        let store = TodayStore(snapshot: snapshot)
        let copy = StoreCopy(file: nil, isOn: { false }, changes: { StoreChanges(docs: [], seq: $0, more: false) })
        let view = TodayView(open: { _ in })
            .environment(store).environment(copy).environment(UploadStore()).environment(AppleCalendarStore())
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: view)
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        for title in ["Call the dentist made up", "Plank made up"] {
            var row: NSObject?
            for _ in 0..<50 where row == nil {
                try await Task.sleep(for: .milliseconds(100))
                row = Self.find(title, in: window)
            }
            #expect(try #require(row, "\(title) isn't on Today").accessibilityActivate())
            try await Task.sleep(for: .milliseconds(300))
        }
        #expect(store.isCheckedOff("t1"))
        #expect(store.isPlanDone("p1"))
    }
}

/// Taps a saved route and a run where Body opens those lists: pushed by an item destination, as `BodyPage` does. From build
/// 10 to 14 their rows were value links: a route didn't open, and a run opened and closed at once (Kel, 2026-12-26).
@MainActor
struct BodyListTapTests {
    private struct Host<Pushed: View>: View {
        let pushed: Pushed
        @State private var place: Int?
        var body: some View {
            NavigationStack {
                List { Text("Body made up") }
                    .navigationDestination(item: $place) { _ in pushed }
                    .task { place = 1 }
            }
        }
    }

    private func tap(_ row: String, in view: some View, opens detail: String) async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: view)
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        func wait(_ label: String) async throws -> NSObject? {
            for _ in 0..<50 {
                try await Task.sleep(for: .milliseconds(100))
                if let hit = TodayTapTests.find(label, in: window) { return hit }
            }
            return nil
        }
        let hit = try #require(try await wait(row), "\(row) isn't in the list")
        try await Task.sleep(for: .milliseconds(600))   // the push has finished
        _ = hit.accessibilityActivate()
        // It has to stay open: a run's page used to show for a moment and then drop back to the list.
        _ = try #require(try await wait(detail), "tapping \(row) didn't open it")
        try await Task.sleep(for: .seconds(2))
        #expect(TodayTapTests.find(detail, in: window) != nil, "\(row) opened, then closed again")
    }

    @Test func tappingASavedRouteOpensItToRun() async throws {
        let store = RouteStore(fileName: "routes-tap-test.json")
        let route = SavedRoute(name: "Loop made up", mode: .freehand, points: [GeoPoint(lat: 39.7, lon: -105), GeoPoint(lat: 39.71, lon: -105)])
        store.save(route)
        defer { store.delete(route.id); store.markSynced(deleted: route.id) }
        try await tap("Loop made up", in: Host(pushed: RunningView(section: .routes)).environment(store), opens: "Start Run")
    }

    @Test func aRunsAveragePaceIsPerMileWithoutPauses() {
        let start = Date(timeIntervalSince1970: 1_798_000_000)
        func run(_ meters: Double?) -> Run {   // half an hour of running in 40 minutes, with a pause
            Run(id: UUID(), start: start, end: start + 2400, duration: 1800, distance: meters, avgHeartRate: nil, maxHeartRate: nil)
        }
        #expect(RunFormat.pace(run(5000)) == "9:39 /mi")
        #expect(RunFormat.pace(run(nil)) == "—:— /mi")
    }

    @Test func tappingARunOpensIt() async throws {
        let start = Date(timeIntervalSince1970: 1_798_000_000)
        let run = Run(id: UUID(), start: start, end: start + 1800, duration: 1800, distance: 5000, avgHeartRate: 140, maxHeartRate: 160)
        let view = Host(pushed: RunningView(section: .runs)).environment(HealthStore(runs: [run])).environment(UploadStore()).environment(StoreCopy.preview)
        try await tap("3.11 mi", in: view, opens: "Avg Pace")
    }
}

/// A project's step is checked off by its circle, and the rest of the row still opens its details (fb-imyacapbyfdfae).
@MainActor
struct StepTapTests {
    @Test func aStepsCircleChecksItOffOnTheProjectPage() async throws {
        let step = ProjectPage.Step(id: "s1", n: 1, title: "Measure made up", status: "next", minutes: nil, places: "", checklist: "", took: "")
        var asked: [StoreCopy.Save] = []
        let view = List { StepRow(step: step) }
            .environment(StoreCopy(file: nil, isOn: { false }, changes: { StoreChanges(docs: [], seq: $0, more: false) })).environment(UploadStore())
            .environment(\.storeSave, StoreSaveAction(save: { request, _, _ in asked.append(request) }, isBusy: false))
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: view)
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        var circle: NSObject?
        for _ in 0..<50 where circle == nil {
            try await Task.sleep(for: .milliseconds(100))
            circle = TodayTapTests.find("Check off", in: window) ?? TodayTapTests.find("Done", in: window)
        }
        #expect(try #require(circle, "no circle on the step").accessibilityActivate())
        for _ in 0..<40 where asked.isEmpty { try await Task.sleep(for: .milliseconds(100)) }
        #expect(asked.count == 1)
    }
}

/// The streaks and run stats show in a List, and show nothing without data (in build 26's first try they never appeared).
@MainActor
struct BodySectionTests {
    @Test func streaksAndRunStatsShowInAList() async throws {
        let run = RunStats.Run(id: "r", name: "Running", day: "2026-12-20", distance: "5 km", time: "30 min", pace: "6:00 /km", versus: "")
        let stats = RunStats(week: "5 km", last_week: "0 km", month: "5 km", month_runs: 1, month_pace: "", last_month: "0 km", last_month_runs: 0, count: 1, total: "5 km",
                             best_pace: "6:00 /km", average_pace: "6:00 /km", longest: "5 km", longest_day: "2026-12-20", runs: [run])
        let streaks = StreaksData(day: "2026-12-20", done: false, complete: true, rest: false, current: 2, best: 4, training: .init(current: 3, best: 3, next: 7))
        let view = NavigationStack { List { DoneLoggingSection(streaks: streaks); RunStatsSection(stats: stats) } }
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: view)
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        for label in ["2-day streak · best 4", "Average pace", "All Run Stats"] {
            var row: NSObject?
            for _ in 0..<50 where row == nil {
                row = TodayTapTests.find(label, in: window)
                if row == nil { try await Task.sleep(for: .milliseconds(100)) }
            }
            #expect(row != nil, "\(label) isn't shown")
        }
    }
}
