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
        try await tap("Loop made up", in: Host(pushed: RoutesView(embedded: true)).environment(store), opens: "Start Run")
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
        let view = Host(pushed: RunsView(embedded: true)).environment(HealthStore(runs: [run])).environment(UploadStore())
        try await tap("3.11 mi", in: view, opens: "Avg Pace")
    }
}
