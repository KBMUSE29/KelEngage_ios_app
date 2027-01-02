#if os(iOS)
import SwiftUI

/// Touch and hold on a to-do or a step: start its timer, move it, or change it, without opening it first.
struct TaskMenu: ViewModifier {
    let id: String, title: String
    var due: String? = nil
    var minutes: Double? = nil
    var isStep = false
    var isPinned = false
    var priority: Priority? = nil
    var isOff = false
    @Environment(\.storeSave) private var save
    @State private var sheet: Sheet?

    private enum Sheet: String, Identifiable { case edit, wait; var id: String { rawValue } }

    func body(content: Content) -> some View {
        content
            .contextMenu {
                if let save, !isOff {
                    Button("Start Timer", systemImage: "timer") { FocusTimer.shared.start(id, title, minutes: minutes) }
                    let tomorrow = Days.adding(1, to: ISO8601.localDay())
                    if !isStep, due != tomorrow {
                        Button("Do Tomorrow", systemImage: "sunrise") { DayMemory.shared.move([id], on: ISO8601.localDay()); save.run(.due([id], tomorrow), undo: .overdueUndo([id: due ?? ""], movedTo: tomorrow)) }
                    }
                    Button(isPinned ? "Take Off Next Action" : "Make Next Action", systemImage: isPinned ? "star.slash" : "star") { save.run(.next(id, !isPinned), undo: .next(id, isPinned)) }
                    Button("Waiting on Someone", systemImage: "hourglass") { sheet = .wait }
                    Button("Edit", systemImage: "pencil") { sheet = .edit }
                    if let priority { PriorityMenu(priority: priority) { save.run(.taskPriority(id, $0), undo: .taskPriority(id, priority)) } }
                }
            }
            .sheet(item: $sheet) { which in
                switch which {
                case .edit: TaskEditSheet(id: id)
                case .wait: WaitSheet(id: id, title: title)
                }
            }
    }
}

/// How to use the rows, said once: the tip goes when it's closed and never comes back.
struct SwipeTip: View {
    @AppStorage("swipeTipClosed") private var isClosed = false
    @Environment(\.storeSave) private var save

    var body: some View {
        if save != nil, !isClosed {
            Section {
                HStack(alignment: .top) {
                    Label("Swipe right to check off. Touch and hold for the timer, tomorrow and more. Swipe a waiting item for Received, Nudge and Snooze.", systemImage: "hand.draw").font(.footnote).foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Button("Close Tip", systemImage: "xmark") { withAnimation { isClosed = true } }.labelStyle(.iconOnly).buttonStyle(.borderless).frame(minWidth: 32, minHeight: 32)
                }
            }
        }
    }
}

/// The one thing to do now, and why (Kel, 2027-01-02).
struct NowCard: View {
    @Environment(\.storeSave) private var save
    @Environment(\.checkedOff) private var checkedOff
    @Environment(\.isCrossedOut) private var isCrossedOut
    let item: ActionsLists.Item, why: String, canSkip: Bool
    let notNow: () -> Void
    @State private var timer = FocusTimer.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title).font(.title3.bold()).strikethrough(isCrossedOut)
                if let project = item.project, !project.isEmpty { Text(project).font(.subheadline).foregroundStyle(.secondary) }
                Text(why).font(.callout).foregroundStyle(.secondary)
            }
            .opensTask(item.id)
            ViewThatFits(in: .horizontal) {
                HStack { buttons }
                VStack { buttons }   // large text sizes
            }
            .controlSize(.large)
            .disabled(save?.isBusy == true || isCrossedOut)
        }
        .padding(.vertical, 4)
        .modifier(TaskMenu(id: item.id, title: item.title, due: item.due, minutes: item.minutes, isStep: item.project != nil, isPinned: item.pinned == true, priority: item.project == nil ? Priority(saved: item.priority) : nil, isOff: isCrossedOut))
    }

    @ViewBuilder private var buttons: some View {
        if timer.session?.id != item.id {
            Button { timer.start(item.id, item.title, minutes: item.minutes) } label: { Text("Start").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent)
        }
        Button { done() } label: { Text("Done").frame(maxWidth: .infinity) }.buttonStyle(.bordered).accessibilityLabel("Done: \(item.title)")
        if canSkip { Button { notNow() } label: { Text("Not Now").frame(maxWidth: .infinity) }.buttonStyle(.bordered).tint(.secondary) }
    }

    private func done() {
        if timer.session?.id == item.id { Task { await PhoneActions.focusDone?() }; return }
        checkedOff?(item.id)
        save?.run(.checkOff(item.id), undo: .uncheck(item.id))
    }
}

/// Today after the evening hour: what's still open, what's left before bed, and what comes first tomorrow.
struct TonightSections: View {
    @Environment(StoreCopy.self) private var copy
    @Environment(\.storeSave) private var save
    /// Due today or before, to-dos first; project steps have no day to move.
    let open: [ActionsLists.Item]
    let choices: [ActionsLists.Item]
    let practice: SoulData.Practice?
    let prompt: String?
    let calories: TodayStore.Calories
    let event: String?
    let write: (() -> Void)?
    let close: () -> Void
    @State private var memory = DayMemory.shared

    private var today: String { ISO8601.localDay() }
    private var tomorrow: String { Days.adding(1, to: today) }

    var body: some View {
        Section("Still Open") {
            if open.isEmpty { Text("Nothing else is due today.").foregroundStyle(.secondary) }
            LeavingForEach(items: open) { item in
                HStack {
                    ActionRow(item: item)
                    Button("Tomorrow") { move([item]) }.buttonStyle(.bordered).controlSize(.small).disabled(save?.isBusy == true).accessibilityLabel("Move \(item.title) to tomorrow")
                }
            }
            if open.count > 1 { Button(open.count == 2 ? "Move Both to Tomorrow" : "Move All \(open.count) to Tomorrow", systemImage: "sunrise") { move(open) }.disabled(save?.isBusy == true) }
        }
        Section("Before Bed") {
            if let practice {
                CheckRow(title: practice.text, detail: "Soul practice", isDone: practice.done) { save?.run(.practice(!practice.done)) }.disabled(save == nil || save?.isBusy == true)
            }
            let streaks = copy.ask("streaks", today, as: StreaksData.self), logged = streaks?.done == true
            CheckRow(title: "Done logging food", detail: "\(Num.whole(calories.total))" + (calories.target.map { " of \(Num.whole($0))" } ?? "") + " cal" + (logged || streaks?.complete != false ? "" : " · log a meal and an exercise first"), isDone: logged) { save?.run(.dayDone(today, !logged)) }
                .disabled(save == nil || save?.isBusy == true || (!logged && streaks?.complete == false))
            if let write { LinkRow(title: "Write in Your Journal", detail: prompt, systemImage: "square.and.pencil", action: write) }
        }
        Section("Tomorrow") {
            if let event { Label(event, systemImage: "calendar") }
            let first = memory.first(tomorrow).flatMap { id in choices.first { $0.id == id } }
            Menu {
                ForEach(choices.prefix(15)) { item in Button(item.title) { memory.setFirst(item.id, for: tomorrow) } }
                if first != nil { Button("Let the App Pick", systemImage: "sparkle") { memory.setFirst(nil, for: tomorrow) } }
            } label: {
                HStack {
                    Label(first.map { "First thing: \($0.title)" } ?? "Pick Your First Thing", systemImage: "1.circle").multilineTextAlignment(.leading)
                    Spacer()
                    if first != nil { Text("Change").foregroundStyle(.tint) }
                }
                .contentShape(.rect)
            }
            .disabled(choices.isEmpty)
        }
        Section {
            Button("Close the Day", systemImage: "moon.stars", action: close).bold()
        } footer: { Text("Nothing is changed or checked off. What's still open stays on your list.") }
    }

    private func move(_ items: [ActionsLists.Item]) {
        DayMemory.shared.move(items.map(\.id), on: ISO8601.localDay())
        save?.run(.due(items.map(\.id), tomorrow), undo: .overdueUndo(Dictionary(items.map { ($0.id, $0.due ?? "") }, uniquingKeysWith: { a, _ in a }), movedTo: tomorrow))
    }
}

/// What's left today, and the recipes that fit it. No AI: the numbers are the recipes' own.
struct WhatFitsSheet: View {
    struct Fits: Decodable {
        struct Recipe: Decodable, Identifiable { let id: String, name: String, calories: Double, protein: Double, leaves: Double, planned: String? }
        let has_target: Bool, calories: Double, protein: Double, recipes: [Recipe]
    }
    @Environment(StoreCopy.self) private var copy
    @Environment(\.dismiss) private var dismiss
    @State private var logging: Logging?
    private struct Logging: Identifiable { let recipe: RecipePage; var id: String { recipe.id } }

    var body: some View {
        NavigationStack {
            List {
                if let fits = copy.ask("whatFits", as: Fits.self), fits.has_target {
                    Section("Left Today") {
                        LabeledContent("Calories", value: fits.calories >= 0 ? "\(Num.whole(fits.calories)) cal" : "\(Num.whole(-fits.calories)) cal over")
                        LabeledContent("Protein", value: fits.protein > 0 ? "\(Num.whole(fits.protein)) g" : "Target reached")
                    }
                    Section {
                        if fits.recipes.isEmpty { Text("None of your recipes fit in what's left.").foregroundStyle(.secondary) }
                        ForEach(fits.recipes) { r in
                            Button { if let page = copy.ask("recipe", r.id, as: RecipePage?.self) ?? nil { logging = .init(recipe: page) } } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(r.name).foregroundStyle(Color.primary)
                                    Text("\(Num.whole(r.calories)) cal · \(Num.whole(r.protein)) g protein").font(.callout).foregroundStyle(.secondary)
                                    Text(["Leaves \(Num.whole(r.leaves)) cal", r.planned.map { $0 == ISO8601.localDay() ? "on the plan for today" : "on the plan for \(DayText.short($0) ?? $0)" }].compactMap { $0 }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                            }
                            .tint(.primary)   // Otherwise the gray lines turn blue.
                        }
                    } header: { Text("Recipes That Fit") } footer: { Text("One serving each, most protein first. Tap one to log it.") }
                } else {
                    ContentUnavailableView("No Calorie Target", systemImage: "target", description: Text("Set your daily targets in Body to see what fits."))
                }
            }
            .navigationTitle("What Fits").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .sheet(item: $logging) { LogRecipeSheet(recipe: $0.recipe) }
        }
        .storeSaving()
    }
}
#endif
