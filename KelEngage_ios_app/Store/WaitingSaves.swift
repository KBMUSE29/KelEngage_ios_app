import SwiftUI

/// A new entry saved on this iPhone and not yet known to be in the store. Its ops are worked out once, when Kel taps
/// Save, and sent exactly as they are with the same cid: the store answers a repeat as it did the first time, so a lost
/// answer never makes a second entry.
struct WaitingSave: Codable, Identifiable, Equatable {
    /// The commit's cid.
    let id: String
    let schema: Int
    var ops: [JSONValue]
    var created = Date.now
    /// It may have reached the store (sent, and no clear answer yet), so it can't simply be dropped here.
    var tried = false
    /// Why Kel Engage refused it. It stays here, never lost.
    var refusal: String?

    static func path(_ op: JSONValue) -> String? { if case .string(let p)? = op.object?["path"] { p } else { nil } }
    var paths: [String] { ops.compactMap(Self.path) }
    /// The documents as the screens should already show them.
    var docs: [StoreDoc] { ops.compactMap { op in Self.path(op).map { StoreDoc(path: $0, version: 0, data: op.object?["data"]) } } }

    private var entries: [[String: JSONValue]] { docs.filter { $0.collection == "entries" }.compactMap { $0.data?.object } }
    var title: String {
        let names = entries.compactMap { e -> String? in
            if case .string(let text)? = e["description"] ?? e["activity"] { text } else { nil }
        }
        return names.isEmpty ? "Entry" : names.joined(separator: ", ")
    }
    var day: String? { if case .string(let d)? = entries.first?["date"] { d } else { nil } }
}

extension StoreCopy.Save {
    /// New entries Kel typed: kept on this iPhone first and sent when they can be. Edits and deletes always need a
    /// connection, so they never go over a newer version (never-happen #2).
    var canWait: Bool {
        switch self {
        case .typedMeal, .estimatedMeal, .exercise: true
        default: false
        }
    }
}

/// What's saved here and not in Kel Engage yet; nothing when all is sent.
struct WaitingSavesSection: View {
    @Environment(StoreCopy.self) private var copy

    var body: some View {
        if !copy.waiting.isEmpty {
            Section {
                ForEach(copy.waiting) { item in
                    HStack(alignment: .firstTextBaseline) {
                        Image(systemName: item.refusal == nil ? "clock.arrow.circlepath" : "exclamationmark.triangle")
                            .foregroundStyle(item.refusal == nil ? Color.secondary : Color.orange)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title).lineLimit(2)
                            if let day = item.day { Text(DayText.short(day) ?? day).font(.caption).foregroundStyle(.secondary) }
                            if let refusal = item.refusal { Text(refusal).font(.caption).foregroundStyle(.orange) }
                        }
                    }
                }
            } header: {
                Text("Waiting to Send")
            } footer: {
                Text("Saved on this iPhone and counted in your totals. Goes to Kel Engage by itself when there's a connection.")
            }
        }
    }
}
