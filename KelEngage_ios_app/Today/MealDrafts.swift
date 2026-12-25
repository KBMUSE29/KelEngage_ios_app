import Observation
import SwiftUI

/// Meals written down to finish later: with no signal there is no AI estimate, so the words wait on this iPhone until
/// Kel estimates them or enters the numbers. Nothing here counts or leaves the phone. Photos are never kept (never-happen #15).
@Observable
final class MealDrafts {
    struct Draft: Codable, Identifiable, Equatable {
        var id = UUID().uuidString
        var text: String
        var day: String
    }
    static let shared = MealDrafts()

    private(set) var drafts: [Draft] = []
    @ObservationIgnored private let file: URL?

    init(file: URL? = URL.applicationSupportDirectory.appending(path: "meal-drafts.json")) {
        self.file = file
        guard let file, let data = try? Data(contentsOf: file) else { return }
        if let saved = try? JSONDecoder().decode([Draft].self, from: data) {
            drafts = saved
        } else {
            // Never written over: set aside so it can still be recovered.
            try? FileManager.default.moveItem(at: file, to: file.appendingPathExtension("unread-\(Int(Date.now.timeIntervalSince1970))"))
        }
    }

    /// Adds a draft, or changes the one with its id. False when this iPhone couldn't store it.
    func keep(_ draft: Draft) -> Bool {
        var list = drafts
        if let i = list.firstIndex(where: { $0.id == draft.id }) { list[i] = draft } else { list.append(draft) }
        return set(list)
    }
    func remove(_ id: String) { _ = set(drafts.filter { $0.id != id }) }

    private func set(_ list: [Draft]) -> Bool {
        if let file {
            do {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try JSONEncoder().encode(list).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            } catch { return false }
        }
        drafts = list
        return true
    }
}

/// Meals kept for later, on Today and Body; nothing when there are none. The page opens the sheet (LogHost): one put on
/// this section never came up.
struct MealDraftsSection: View {
    @Binding var sheet: LogSheet?
    private var store: MealDrafts { .shared }

    var body: some View {
        if !store.drafts.isEmpty {
            Section {
                ForEach(store.drafts) { draft in MealDraftRow(draft: draft) { sheet = .draft(draft) } }
            } header: {
                Text("Meals to Finish")
            } footer: {
                Text("Not counted yet. Tap one to estimate it or enter its numbers.")
            }
        }
    }
}

private struct MealDraftRow: View {
    let draft: MealDrafts.Draft
    let open: () -> Void
    @State private var deleting = false

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 2) {
                Text(draft.text).lineLimit(2).foregroundStyle(Color.primary)
                Text(DayText.short(draft.day) ?? draft.day).font(.caption).foregroundStyle(Color.secondary)
            }
        }
        .swipeActions { Button("Delete", systemImage: "trash") { deleting = true }.tint(.red) }
        .confirmationDialog("Delete this meal draft?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { MealDrafts.shared.remove(draft.id) }
        }
    }
}
