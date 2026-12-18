import Foundation
import WidgetKit

/// What the watch-face complications show, saved by the app after each refresh or change into the App Group shared
/// with the complication extension (docs/watch-companion-design.md §8). The extension keeps its own copy of this
/// struct (KelEngageComplications.swift); keep the two in step.
struct ComplicationSummary: Codable, Equatable {
    var caloriesEaten: Double?
    var caloriesTarget: Double?
    var nextAction: String?
    var nextProject: String?
    var todosLeft: Int
    var asOf: Date?

    static let appGroup = "group.com.lucidape.kelengage"
    static let fileName = "complication.json"

    /// Built from the snapshot, skipping what was checked off on the watch but not yet applied on the phone.
    init(snapshot: Snapshot?, isCheckedOff: (String) -> Bool) {
        let todos = (snapshot?.todos ?? []).filter { !isCheckedOff($0.id) }
        let firstGroupItem = (snapshot?.groups ?? []).lazy.flatMap(\.items).first { !isCheckedOff($0.id) }
        let next = todos.first ?? firstGroupItem
        caloriesEaten = snapshot?.health?.calories?.eaten
        caloriesTarget = snapshot?.health?.calories?.target
        nextAction = next?.title
        nextProject = next?.project
        todosLeft = todos.count
        asOf = snapshot?.atDate
    }

    /// Saves the summary and asks WidgetKit to redraw, but only when something changed (each reload costs budget).
    func publish() {
        guard let directory = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Self.appGroup) else { return }
        let url = directory.appending(path: Self.fileName)
        if let old = try? Data(contentsOf: url), let previous = try? JSONDecoder().decode(Self.self, from: old), previous == self { return }
        guard let data = try? JSONEncoder().encode(self) else { return }
        try? data.write(to: url, options: .atomic)
        WidgetCenter.shared.reloadAllTimelines()
    }
}
