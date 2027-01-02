import SwiftUI

/// What `KEPhone.search` returns: everything but Soul.
struct SearchFound: Decodable {
    struct Row: Decodable, Identifiable { let id: String, title: String, day: String, detail: String }
    let tasks: [Row], waiting: [WaitingLists.Row], projects: [Row], done: [Row], food: [Row], recipes: [Row], exercise: [Row]
    var isEmpty: Bool { tasks.isEmpty && waiting.isEmpty && projects.isEmpty && done.isEmpty && food.isEmpty && recipes.isEmpty && exercise.isEmpty }
}

/// The sections for what Kel typed, in Search and in Actions.
struct SearchSections: View {
    enum Part: String, CaseIterable { case all = "All", tasks = "Tasks", food = "Food", exercise = "Exercise" }
    @Environment(StoreCopy.self) private var copy
    @Environment(\.storeSave) private var save
    let words: String
    @State private var part = Part.all
    @State private var found: SearchFound?

    private var query: String { words.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Group {
            Section { ChipRow(options: Part.allCases.map { ($0, $0.rawValue) }, isOn: { $0 == part }, tap: { part = $0 }).listRowBackground(Color.clear).listRowInsets(EdgeInsets()) }
            if let found {
                let tasks = part == .all || part == .tasks, food = part == .all || part == .food, exercise = part == .all || part == .exercise
                if tasks {
                    section("Tasks", found.tasks) { r in HStack(spacing: 6) { CheckOffCircle(id: r.id, title: r.title); line(r).opensTask(r.id) } }
                    if !found.waiting.isEmpty { Section("Waiting") { ForEach(found.waiting) { WaitingRow(row: $0, soon: false) } } }
                    section("Projects", found.projects) { r in NavigationLink { ProjectView(id: r.id, name: r.title) } label: { line(r) } }
                }
                if food {
                    section("Food", found.food) { r in NavigationLink { DayLogView(day: r.day) } label: { line(r) } }
                    section("Recipes", found.recipes) { r in NavigationLink { RecipeView(id: r.id) } label: { line(r) } }
                }
                if exercise { section("Exercise", found.exercise) { r in NavigationLink { DayLogView(day: r.day) } label: { line(r) } } }
                if tasks { section("Done", found.done) { r in line(r).opensTask(r.id) } }
                if found.isEmpty { Text("Nothing matches “\(query)”.").foregroundStyle(.secondary) }
            }
            Section {
                if let save, !query.isEmpty {
                    Button("Add “\(query)” as a To-Do", systemImage: "plus") { save.run(.taskAdd(TaskForm(title: query), id: StoreCopy.newID("t"))) }.disabled(save.isBusy)
                }
            } footer: { Text("Your journal and the rest of Soul are never searched here.") }
        }
        .task(id: "\(query)|\(copy.revision)") {
            // A moment after the last letter, so typing stays quick.
            try? await Task.sleep(for: .milliseconds(found == nil ? 0 : 150))
            guard !Task.isCancelled else { return }
            found = copy.isComplete ? copy.ask("search", query, as: SearchFound.self) : nil
        }
    }

    @ViewBuilder private func section(_ title: String, _ rows: [SearchFound.Row], @ViewBuilder row: @escaping (SearchFound.Row) -> some View) -> some View {
        if !rows.isEmpty { Section(title) { ForEach(rows) { row($0) } } }
    }

    private func line(_ r: SearchFound.Row) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(r.title).foregroundStyle(Color.primary)
            let detail = [r.day.isEmpty ? "" : DayText.short(r.day) ?? r.day, r.detail].filter { !$0.isEmpty }.joined(separator: " · ")
            if !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Search everything, from the magnifying glass on Today.
struct SearchSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var words = ""
    @State private var isTyping = true

    var body: some View {
        NavigationStack {
            List {
                if words.trimmingCharacters(in: .whitespaces).isEmpty {
                    Text("To-dos, steps, projects, waiting, food, recipes, exercise and what's done.").foregroundStyle(.secondary)
                } else { SearchSections(words: words) }
            }
            .listSectionSpacing(.compact)
            .exitStage()
            .navigationTitle("Search").navigationBarTitleDisplayMode(.inline)
            .searchable(text: $words, isPresented: $isTyping, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search everything")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .environment(\.isInSheet, true)
        }
        .storeSaving()
    }
}
