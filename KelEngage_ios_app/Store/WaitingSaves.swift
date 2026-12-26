import SwiftUI

/// A save kept on this iPhone and not yet known to be in the store. A new entry's ops are worked out once, when Kel taps
/// Save, and sent exactly as they are with the same cid: the store answers a repeat as it did the first time, so a lost
/// answer never makes a second entry. A check-off changes a to-do that's already there, so its ops are worked out again
/// on the latest copy just before the first try (`replay`), and never go over a newer version.
struct WaitingSave: Codable, Identifiable, Equatable {
    /// What Kel tapped, to ask the rules again when it's sent.
    struct Replay: Codable, Equatable {
        enum Kind: String, Codable { case checkOff, planDone, planWatch, checkStep }
        let kind: Kind
        let id: String
        /// The day and moment of the tap, and the log entry's id.
        let today: String
        let now: Date
        let logID: String
        /// A checklist step, and whether Kel checked or unchecked it.
        var item: String?
        var done: Bool?

        var request: StoreCopy.Save {
            switch kind {
            case .checkOff: .checkOff(id)
            case .planDone: .planDone(id)
            case .checkStep: .checkStep(task: id, item: item ?? "", done: done ?? true)
            case .planWatch: .planWatch(id, entry: UUID().uuidString.lowercased())
            }
        }
    }

    let id: String
    /// The commit's cid, when it isn't `id` (ops worked out again are another change to the store).
    var cid: String?
    var schema: Int
    var ops: [JSONValue]
    var created = Date.now
    /// It may have reached the store (sent, and no clear answer yet), so it can't simply be dropped here.
    var tried = false
    /// Why Kel Engage refused it. It stays here, never lost.
    var refusal: String?
    var label: String?
    var replay: Replay?

    /// A to-do or a checklist step: it changes a to-do that's already there.
    var isCheckOff: Bool { replay?.kind == .checkOff || replay?.kind == .checkStep }
    var isForBody: Bool { !entries.isEmpty }

    static func path(_ op: JSONValue) -> String? { if case .string(let p)? = op.object?["path"] { p } else { nil } }
    var paths: [String] { ops.compactMap(Self.path) }
    /// The new documents it makes.
    var docs: [StoreDoc] {
        ops.compactMap { op in
            guard op.object?["op"] == .string("set"), let path = Self.path(op) else { return nil }
            return StoreDoc(path: path, version: 0, data: op.object?["data"])
        }
    }
    /// The store has it: all the new documents are there (a check-off always adds a log entry; a checklist step makes none,
    /// so it's asked again: the store answers a repeat, and the rules find it already done).
    func isIn(_ stored: [String: StoreDoc]) -> Bool { !docs.isEmpty && docs.allSatisfy { stored[$0.path] != nil } }

    /// `stored` as it will be once this is saved, which is how the screens already show it.
    func applied(to stored: [String: StoreDoc], versions: [String: Int] = [:]) -> [String: StoreDoc] {
        var result = stored
        for op in ops {
            guard let path = Self.path(op), let data = op.object?["data"] else { continue }
            let old = stored[path], version = versions[path] ?? old?.version ?? 1
            if op.object?["op"] == .string("set") {
                if result[path] == nil { result[path] = StoreDoc(path: path, version: version, data: data) }
            } else if let object = result[path]?.data?.object, let change = data.object {
                result[path] = StoreDoc(path: path, version: version, data: .object(object.merging(change) { $1 }))
            }
        }
        return result
    }

    private var entries: [[String: JSONValue]] { docs.filter { $0.collection == "entries" }.compactMap { $0.data?.object } }
    var title: String {
        if let label { return label }
        let names = entries.compactMap { e -> String? in
            if case .string(let text)? = e["description"] ?? e["activity"] { text } else { nil }
        }
        return names.isEmpty ? "Entry" : names.joined(separator: ", ")
    }
    var day: String? { if case .string(let d)? = entries.first?["date"] { d } else { nil } }
}

extension StoreCopy.Save {
    /// New entries and to-dos, and check-offs: kept on this iPhone first and sent when they can be. Edits and deletes
    /// always need a connection, so they never go over a newer version (never-happen #2).
    var canWait: Bool {
        switch self {
        case .typedMeal, .estimatedMeal, .exercise, .weight, .recentMeal, .scannedFood, .planDone, .addTodo, .checkOff, .checkStep: true
        case .change(let change): change.canWait
        default: false
        }
    }

    /// What Waiting to Send calls it, where the entry itself has no name.
    func waitingLabel(_ docs: [String: StoreDoc]) -> String? {
        switch self {
        case .addTodo(let title, _): return "To-do: \(title)"
        case .weight(let value, let unit, _, _, _): return "Weight \(value.formatted(.number.precision(.fractionLength(1)))) \(unit)"
        case .checkOff(let id):
            guard case .string(let title)? = docs["tasks/" + id]?.data?.object?["title"] else { return "Done" }
            return "Done: \(title)"
        case .checkStep(let task, let item, let done):
            var words = "step"
            if case .array(let list)? = docs["tasks/" + task]?.data?.object?["checklist"],
               case .string(let text)? = list.compactMap(\.object).first(where: { $0["id"] == .string(item) })?["text"] { words = text }
            return "\(done ? "Checked" : "Unchecked"): \(words)"
        case .change(let change): return change.label
        default: return nil
        }
    }
}

/// What's saved here and not in Kel Engage yet; nothing when all is sent.
struct WaitingSavesSection: View {
    @Environment(StoreCopy.self) private var copy
    /// Body shows only meals, exercise and weigh-ins.
    var onlyBody = false

    var body: some View {
        let items = onlyBody ? copy.waiting.filter(\.isForBody) : copy.waiting
        if !items.isEmpty {
            Section {
                ForEach(items) { item in
                    HStack(alignment: .firstTextBaseline) {
                        Image(systemName: item.refusal == nil ? "clock.arrow.circlepath" : "exclamationmark.triangle")
                            .foregroundStyle(item.refusal == nil ? Color.secondary : Color.orange)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title).lineLimit(2)
                            if let day = item.day { Text(DayText.short(day) ?? day).font(.caption).foregroundStyle(.secondary) }
                            if let refusal = item.refusal { Text(refusal).font(.caption).foregroundStyle(.orange) }
                        }
                        Spacer()
                        // Once it may have reached Kel Engage, it can't be taken back here.
                        if !item.tried {
                            Button("Cancel") { copy.cancelWaiting(item.id) }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("Cancel \(item.title)")
                        }
                    }
                }
            } header: {
                Text("Waiting to Send")
            } footer: {
                Text("Saved on this iPhone and already shown here. Goes to Kel Engage by itself when there's a connection.")
            }
        }
    }
}
