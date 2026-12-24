import SwiftUI
import Testing
import UIKit
@testable import KelEngage_ios_app

/// Taps rows on the real Today screen (made-up lists): in build 10 the row's handler was never wired up, so a tap did
/// nothing and said nothing.
@MainActor
struct TodayTapTests {
    private static func find(_ label: String, in root: NSObject, depth: Int = 0) -> NSObject? {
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
