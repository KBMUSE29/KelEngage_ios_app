import SwiftUI

/// Weights and meals sent from the watch or the work page, waiting for Kel (never-happen #5): Save, or Estimate for a
/// meal in words. The item leaves the Companion only after the entry is safe on this iPhone or in the store.
struct FromWatchSection: View {
    @Environment(TodayStore.self) private var store
    @Environment(\.storeSave) private var storeSave
    @Binding var sheet: LogSheet?

    var body: some View {
        let items = storeSave == nil ? [] : store.toConfirm
        if !items.isEmpty {
            Section {
                ForEach(items) { FromWatchRow(item: $0, sheet: $sheet) }
            } header: {
                Text("To Confirm")
            } footer: {
                Text("Sent from your watch or the work page. Not counted until you save it.")
            }
        }
    }
}

private struct FromWatchRow: View {
    let item: InboxItem
    @Binding var sheet: LogSheet?
    @Environment(TodayStore.self) private var store
    @Environment(StoreCopy.self) private var copy
    @State private var isSaving = false
    @State private var jump: String?
    @State private var problem: String?

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(FromWatch.title(item)).lineLimit(3)
                Text(FromWatch.detail(item)).font(.caption).foregroundStyle(.secondary)
                if let problem { Text(problem).font(.caption).foregroundStyle(.red) }
            }
            Spacer()
            Button(item.kind == "meal_note" ? "Estimate" : "Save") { confirm() }
                .buttonStyle(.bordered)
                .disabled(isSaving)
        }
        .swipeActions { Button("Dismiss", systemImage: "xmark") { store.finish(item.id) }.tint(.red) }
        .contextMenu { Button("Dismiss", systemImage: "xmark", role: .destructive) { store.finish(item.id) } }
        .confirmationDialog(jump ?? "", isPresented: Binding(get: { jump != nil }, set: { if !$0 { jump = nil } }), titleVisibility: .visible) {
            Button("Save Anyway") { save(anyway: true) }
        }
    }

    private func confirm() {
        guard item.kind == "meal_note" else { save(anyway: false); return }
        // The words are kept here first, under Meals to Finish, so Cancel in the sheet loses nothing.
        let draft = MealDrafts.Draft(id: "in-" + item.id, text: item.text ?? "", day: item.date ?? ISO8601.localDay())
        guard MealDrafts.shared.keep(draft) else { problem = "This iPhone couldn't store it. Free up some space and try again."; return }
        store.finish(item.id)
        sheet = .draft(draft)
    }

    private func save(anyway: Bool) {
        guard !isSaving, let request = FromWatch.save(item, anyway: anyway) else { return }
        isSaving = true
        problem = nil
        Task {
            defer { isSaving = false }
            do {
                _ = try await copy.save(request)
                store.finish(item.id)
            } catch StoreCopy.SaveError.confirm(let message) {
                jump = message
            } catch StoreCopy.SaveError.refused(let why) {
                // Kept in Waiting to Send, with the reason: saving it again here would make two.
                store.finish(item.id)
                problem = why
            } catch {
                problem = error.localizedDescription
            }
        }
    }
}

/// What an item says and saves.
enum FromWatch {
    static func title(_ item: InboxItem) -> String {
        switch item.kind {
        case "meal_note": item.text ?? "Meal"
        case "recent_meal": item.name ?? "Meal"
        default: item.title ?? "Weight"
        }
    }

    static func detail(_ item: InboxItem, today: String = ISO8601.localDay()) -> String {
        let day = item.date == today ? "Today" : item.date.flatMap(DayText.short) ?? ""
        let what = item.kind == "meal_note" ? "Meal note" : item.kind == "weight" ? "Weigh-in" : item.calories.map { "\(Int($0.rounded())) cal" } ?? "Meal"
        return [day, what].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// nil for a meal note, which needs an estimate or numbers first.
    static func save(_ item: InboxItem, anyway: Bool) -> StoreCopy.Save? {
        guard let date = item.date else { return nil }
        if item.kind == "weight", let kg = item.kg { return .weight(value: kg, unit: "kg", date: date, confirm: anyway) }
        if item.kind == "recent_meal", let key = item.key { return .recentMeal(key: key, date: date) }
        return nil
    }
}
