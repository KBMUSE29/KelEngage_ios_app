import SwiftUI

// Lists put in order by touching and holding a row, and High or Low priority on to-dos and groceries (Kel, 2027-01-01).
// High is always above Normal, and Low below; within each, the order is Kel's. The rules (derive-tasks.js, derive-meals.js)
// work out what's saved.

/// A to-do's or grocery's priority. Normal is saved as nothing.
enum Priority: String, CaseIterable, Identifiable {
    case high, normal = "", low
    var id: String { rawValue }
    init(saved: String?) { self = Priority(rawValue: saved ?? "") ?? .normal }

    var label: String { switch self { case .high: "High"; case .normal: "Normal"; case .low: "Low" } }
    var symbol: String { switch self { case .high: "exclamationmark"; case .normal: "minus"; case .low: "arrow.down" } }
    fileprivate var level: Int { switch self { case .high: 0; case .normal: 1; case .low: 2 } }
}

/// A row dropped somewhere else in the rows that show.
struct ListMove: Equatable {
    /// The row that moved, and every shown row in its new order.
    let id: String, shown: [String]

    init?(_ rows: [String], from: IndexSet, to: Int) {
        guard let first = from.first, rows.indices.contains(first) else { return nil }
        id = rows[first]
        var moved = rows
        moved.move(fromOffsets: from, toOffset: to)
        guard moved != rows else { return nil }
        shown = moved
    }

    /// The whole list: rows that don't show keep their places.
    func whole(_ all: [String]) -> [String] {
        let moving = Set(shown)
        var queue = shown.filter(Set(all).contains)[...]
        return all.map { moving.contains($0) ? queue.popFirst() ?? $0 : $0 }
    }

    /// A row dropped among High ones becomes High, so it stays where it was put.
    func priority(_ of: (String) -> Priority) -> Priority {
        guard let at = shown.firstIndex(of: id) else { return of(id) }
        let now = of(id)
        if at > 0, case let above = of(shown[at - 1]), now.level < above.level { return above }
        if at + 1 < shown.count, case let below = of(shown[at + 1]), now.level > below.level { return below }
        return now
    }
}

extension ForEach where Content: View, ID == String {
    /// Touch and hold a row to drag it; nil `move` leaves the list as it is.
    func draggable(_ rows: [String], move: ((ListMove) -> Void)?) -> some DynamicViewContent {
        onMove(perform: move.map { move in { from, to in if let dropped = ListMove(rows, from: from, to: to) { move(dropped) } } })
    }
}

/// The order a list was just dragged into, shown until it's saved (or isn't).
@Observable final class DraggedOrder {
    private(set) var ids: [String]?

    func sorted<T: Identifiable>(_ items: [T]) -> [T] where T.ID == String {
        guard let ids else { return items }
        let place = Dictionary(ids.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        return items.enumerated().sorted { (place[$0.element.id] ?? .max, $0.offset) < (place[$1.element.id] ?? .max, $1.offset) }.map(\.element)
    }

    func save(_ order: [String], _ request: StoreCopy.Save, undo: StoreCopy.Save, with save: StoreSaveAction) {
        ids = order
        save.run(request, undo: undo) { [weak self] in withAnimation { self?.ids = nil } }
    }
}

/// Beside a title: a red mark for High, a grey arrow for Low.
struct PriorityMark: View {
    let priority: Priority
    var body: some View {
        if priority != .normal {
            Image(systemName: priority.symbol).font(.footnote.weight(.bold)).foregroundStyle(priority == .high ? Color.red : Color.secondary)
                .accessibilityLabel("\(priority.label) priority")
        }
    }
}

/// Touch and hold › Priority.
struct PriorityMenu: View {
    let priority: Priority
    let set: (Priority) -> Void
    var body: some View {
        Picker("Priority", selection: Binding(get: { priority }, set: { if $0 != priority { set($0) } })) {
            ForEach(Priority.allCases) { Label("\($0.label) Priority", systemImage: $0.symbol).tag($0) }
        }
        .pickerStyle(.inline)
    }
}

extension StoreCopy.Save {
    private static func moved(_ kind: String, _ ids: [String], was: [String], _ item: String, _ priority: Priority) -> Self {
        .change(.init(kind: kind, id: item, data: .object(["ids": .array(ids.map(JSONValue.string)), "was": .array(was.map(JSONValue.string)), "priority": .string(priority.rawValue)])))
    }
    /// The to-dos in a new order, and the moved one's priority with it.
    static func todosMoved(_ ids: [String], was: [String], item: String, priority: Priority) -> Self { moved("todos_order", ids, was: was, item, priority) }
    static func groceriesMoved(_ ids: [String], was: [String], item: String, priority: Priority) -> Self { moved("grocery_order", ids, was: was, item, priority) }
    static func taskPriority(_ id: String, _ priority: Priority) -> Self { .change(.init(kind: "task_priority", id: id, data: .object(["priority": .string(priority.rawValue)]))) }
    static func groceryPriority(_ id: String, _ priority: Priority) -> Self { .change(.init(kind: "grocery_priority", id: id, data: .object(["priority": .string(priority.rawValue)]))) }
}
