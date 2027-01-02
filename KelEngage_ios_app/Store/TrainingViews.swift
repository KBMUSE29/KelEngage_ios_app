import SwiftUI

/// Body › Training: this week's plan, the goals and the weekly schedule, changed as Engage web changes them
/// (derive-plan.js), and planned or adjusted with Claude (AIDrafts.swift).
struct TrainingView: View {
    @State private var model = DerivedModel<TrainingWeek>("trainingPlan")

    var body: some View {
        StoreGate(model: model) { TrainingPage(week: $0) }
            .navigationTitle("Training")
            .appPage()
    }
}

private struct TrainingPage: View {
    @Environment(\.storeSave) private var save
    let week: TrainingWeek
    @State private var sheet: Sheet?
    @AppStorage("trainingPastOpen") private var pastOpen = false
    @State private var goalsOpen = false

    private enum Sheet: Identifiable {
        case ai(adjust: Bool), item(PlanDraft), add(day: String), goal(GoalForm, new: Bool), schedule(ScheduleForm), intervals(IntervalWorkout, new: Bool)
        var id: String {
            switch self {
            case .ai: "ai"
            case .item(let d): "item" + d.id
            case .add(let day): "add" + day
            case .goal(let g, _): "goal" + g.id
            case .schedule: "schedule"
            case .intervals(let w, _): "intervals" + w.id
            }
        }
    }

    private var isPlanned: Bool { week.days.contains { !$0.items.isEmpty } }
    private var canEdit: Bool { save != nil && week.can_edit == true }

    var body: some View {
        List {
            if week.can_edit == false {
                Section { Label("This iPhone can't read the whole plan, so change it in Kel Engage.", systemImage: "exclamationmark.triangle").foregroundStyle(.secondary) }
            }
            if week.days.isEmpty {
                Section {
                    Text("No plan for this week yet.").foregroundStyle(.secondary)
                    planButton
                }
            } else {
                ForEach(week.days.filter { !$0.past }) { daySection($0) }
                if canEdit { Section {} footer: { Text("Touch and hold a workout, then drag it to another day.") } }
            }
            Section {
                IntervalWorkoutRows { sheet = .intervals($0, new: $1) }
            } header: {
                Text("Interval Workouts")
            } footer: {
                Text("Start them on your Watch: Health, then Intervals. A finished one is logged here by itself and counts as the day's workout.")
            }
            let past = week.days.filter(\.past)
            Section("Change the Plan") {
                if !week.days.isEmpty { planButton }
                goals
                Button { if canEdit, let form = week.schedule_form { sheet = .schedule(form) } } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Weekly Schedule").foregroundStyle(.primary)
                        Text(week.schedule).font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                }
                .disabled(!canEdit)
                if !past.isEmpty || !week.earlier.isEmpty {
                    Button { withAnimation { pastOpen.toggle() } } label: {
                        HStack {
                            Text("Earlier Days and Weeks").foregroundStyle(Color.primary)
                            Spacer()
                            Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.tertiary).rotationEffect(.degrees(pastOpen ? 90 : 0))
                        }
                        .contentShape(.rect)
                    }
                    .accessibilityValue(pastOpen ? "Open" : "Closed")
                }
            }
            // This week's missed workouts, to drag onto a day above, then the weeks before.
            if pastOpen { ForEach(past) { daySection($0) } }
            if pastOpen, !week.earlier.isEmpty {
                Section("Earlier Weeks") {
                    ForEach(week.earlier) { e in
                        DisclosureGroup {
                            ForEach(e.items ?? []) { WorkoutRow(item: $0, past: true, canEdit: canEdit, edit: nil) }
                        } label: {
                            LabeledContent("Week of \(DayText.short(e.start) ?? e.start)", value: "\(e.done) of \(e.total) done")
                        }
                    }
                }
            }
            Section {} footer: {
                Text("Plans are general guidance, not medical advice. If something hurts, ease off and ask a professional.")
            }
            StoreFooter(saves: false)
        }
        .listSectionSpacing(.compact)
        .reorderContainer(for: Slot.self, in: String.self, isEnabled: canEdit) { change in
            for id in change.sources { moved(id, to: change.destination.collectionID) }
        }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .ai(let adjust): PlanWithAISheet(adjust: adjust)
            case .item(let draft): PlanItemSheet(draft: draft, was: draft)
            case .add(let day):
                PlanItemSheet(draft: .init(id: UUID().uuidString.lowercased(), day: day, activity: "", minutes: "", sets: "", reps: "", note: ""), was: nil)
            case .goal(let goal, let new): GoalSheet(goal: goal, was: new ? nil : goal)
            case .schedule(let form): ScheduleSheet(form: form)
            case .intervals(let workout, let new): IntervalWorkoutSheet(workout: workout, isNew: new)
            }
        }
    }

    @ViewBuilder private var planButton: some View {
        if canEdit { Button(isPlanned ? "Adjust This Week with AI" : "Plan This Week with AI", systemImage: "sparkles") { sheet = .ai(adjust: isPlanned) } }
    }

    /// A day's rows for dragging. iOS won't drop onto a day with no rows, so a rest day has one of its own.
    private struct Slot: Identifiable {
        let id: String
        let item: TrainingWeek.Item?
        static func of(_ day: TrainingWeek.Day) -> [Slot] {
            day.items.isEmpty ? [Slot(id: "rest-" + day.day, item: nil)] : day.items.map { Slot(id: $0.id, item: $0) }
        }
    }

    /// Every day takes a dropped workout, so a missed one can move to a later day.
    private func daySection(_ day: TrainingWeek.Day) -> some View {
        Section {
            ForEach(Slot.of(day)) { slot in
                if let item = slot.item { row(item, day) } else { Text("Rest day").foregroundStyle(.secondary) }
            }
            .reorderable(collectionID: day.day)
            if canEdit, !day.past { Button("Add Workout", systemImage: "plus") { sheet = .add(day: day.day) }.font(.callout) }
        } header: {
            HStack {
                Text(day.is_today ? "Today · \(DayText.short(day.day) ?? day.day)" : DayText.short(day.day) ?? day.day)
                    .foregroundStyle(day.is_today ? Color.accentColor : .secondary)
                if day.is_today { Spacer(); Text("\(week.done) of \(week.total) this week") }
            }
        }
    }

    private func row(_ item: TrainingWeek.Item, _ day: TrainingWeek.Day) -> some View {
        WorkoutRow(item: item, past: day.past || day.is_today, canEdit: canEdit) {
            if let draft = item.draft { sheet = .item(draft) }
        }
    }

    /// A workout dropped on another day moves there. A finished one, or one dropped on its own day, stays where it was.
    private func moved(_ id: String, to day: String) {
        guard canEdit, save?.isBusy != true, let item = week.days.flatMap(\.items).first(where: { $0.id == id }),
              !item.done, let from = item.draft?.day, from != day else { return }
        save?.run(.planMove(id, to: day), undo: .planMove(id, to: from))
    }

    private var goals: some View {
        let list = week.goal_items ?? []
        return DisclosureGroup(isExpanded: $goalsOpen) {
            if list.isEmpty {
                Text("No goals yet. Add each thing you're working toward: a race, a build-up, strength, weight or a trip.").foregroundStyle(.secondary)
            }
            ForEach(list) { goal in
                let words = VStack(alignment: .leading, spacing: 2) {
                    Text(goal.type_label).font(.caption).foregroundStyle(.secondary)
                    Text(goal.summary).foregroundStyle(.primary)
                }
                if goal.form.type == "race" {
                    NavigationLink { RaceView(goal: goal.form, canEdit: canEdit) } label: { words }
                } else {
                    Button { if canEdit { sheet = .goal(goal.form, new: false) } } label: { words }.disabled(!canEdit)
                }
            }
            if canEdit, list.count < week.max_goals ?? 12 {
                Button("Add Goal", systemImage: "plus") {
                    sheet = .goal(.init(id: "goal-" + UUID().uuidString.lowercased().prefix(8), name: "", type: "race", date: "", detail: ""), new: true)
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text("Goals")
                if !goalsOpen, let first = list.first { Text(first.summary + (list.count > 1 ? " and \(list.count - 1) more" : "")).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
        }
    }
}

/// One workout: the circle marks it done, a tap edits it, and the menu has the rest.
private struct WorkoutRow: View {
    @Environment(\.storeSave) private var save
    let item: TrainingWeek.Item
    /// Today or earlier: it can be done, counted or skipped.
    let past: Bool
    let canEdit: Bool
    let edit: (() -> Void)?

    private var skipped: Bool { item.skipped == true }
    /// Earlier weeks' workouts only offer Watch Counted It, as on the web.
    private var thisWeek: Bool { edit != nil }

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            if canEdit, thisWeek, past, !item.done, !skipped {
                Button { save?.run(.planDone(item.id), undo: .planUndone(item.id)) } label: { icon }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Mark \(item.activity) done")
            } else if canEdit, thisWeek, item.done {
                Button { save?.run(.planUndone(item.id)) } label: { icon }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Mark \(item.activity) not done")
            } else {
                icon.accessibilityLabel(item.done ? "Done" : skipped ? "Skipped" : "Not done")
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(item.activity).strikethrough(item.done).foregroundStyle(item.done || skipped ? .secondary : .primary)
                let detail = [item.detail, item.kcal.map { "about \(Num.whole($0)) cal" } ?? "", item.note, skipped ? "Skipped" : ""].filter { !$0.isEmpty }
                if !detail.isEmpty { Text(detail.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary) }
            }
            .editTap(canEdit && thisWeek && !item.done) { edit?() }
            if canEdit, !item.done {
                Menu { actions } label: { Image(systemName: "ellipsis").frame(width: 44, height: 44).contentShape(.rect) }
                    .padding(.trailing, -11).padding(.vertical, -8)
                    .accessibilityLabel("More for \(item.activity)")
            }
        }
        .disabled(save?.isBusy == true)
        // Dragging, for VoiceOver.
        .accessibilityActions {
            if canEdit, thisWeek, !item.done, let draft = item.draft {
                ForEach(item.other_days ?? [], id: \.self) { day in
                    Button("Move to \(DayText.short(day) ?? day)") { save?.run(.planMove(item.id, to: day), undo: .planMove(item.id, to: draft.day)) }
                }
            }
        }
    }

    private var icon: some View {
        Image(systemName: item.done ? "checkmark.circle.fill" : skipped ? "forward.circle" : "circle").font(.title3)
            .foregroundStyle(item.done ? Color.green : .secondary)
            .frame(width: 44, height: 44).contentShape(.rect)
            .padding(.leading, -11).padding(.vertical, -8)
    }

    @ViewBuilder private var actions: some View {
        if past, !skipped {
            Button("Watch Counted It", systemImage: "applewatch") {
                let entry = UUID().uuidString.lowercased()
                save?.run(.planWatch(item.id, entry: entry), undo: .deleteEntry(entry))
            }
        }
        if thisWeek, let draft = item.draft {
            if past || skipped {
                Button(skipped ? "Unskip" : "Skip", systemImage: skipped ? "arrow.uturn.backward" : "forward") {
                    save?.run(.planSkip(item.id, !skipped), undo: .planSkip(item.id, skipped))
                }
            }
            let days = item.other_days ?? []
            if !days.isEmpty {
                Menu("Copy to", systemImage: "plus.square.on.square") {
                    ForEach(days, id: \.self) { day in
                        Button(DayText.short(day) ?? day) {
                            let copy = UUID().uuidString.lowercased()
                            save?.run(.planCopy(item.id, to: day, copy: copy), undo: .planRemove(copy))
                        }
                    }
                }
            }
            Button("Edit", systemImage: "pencil") { edit?() }
            Button("Remove", systemImage: "trash", role: .destructive) { save?.run(.planRemove(item.id), undo: .planRestore(draft)) }
        }
    }
}

private struct PlanItemSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State var draft: PlanDraft
    let was: PlanDraft?
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Activity", text: $draft.activity)
                    NumberRow("Minutes", text: $draft.minutes, unit: "min")
                    NumberRow("Sets", text: $draft.sets)
                    NumberRow("Reps", text: $draft.reps)
                    TextField("Note", text: $draft.note, axis: .vertical)
                } header: {
                    Text(DayText.short(draft.day) ?? draft.day)
                }
                if let problem { Section { Text(problem).foregroundStyle(.red) } }
            }
            .navigationTitle(was == nil ? "Add Workout" : "Edit Workout")
            .navigationBarTitleDisplayMode(.inline)
            .keyboardDoneButton()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    SaveFormButton(problem: $problem) { .planItem(draft, was: was) } done: { _ in dismiss() }
                }
            }
        }
    }
}

struct GoalSheet: View {
    @Environment(\.storeSave) private var save
    @Environment(\.dismiss) private var dismiss
    @State var goal: GoalForm
    let was: GoalForm?
    @State private var problem: String?
    @State private var removing = false
    private static let types = [("race", "Race"), ("build", "Build-up"), ("strength", "Strength"), ("weight", "Weight"), ("trip", "Trip"), ("other", "Other")]

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name (half marathon)", text: $goal.name)
                Picker("Type", selection: $goal.type) { ForEach(Self.types, id: \.0) { Text($0.1).tag($0.0) } }
                Section {
                    Toggle("Has a Day", isOn: Binding(get: { !goal.date.isEmpty }, set: { goal.date = $0 ? ISO8601.localDay() : "" }))
                    if !goal.date.isEmpty {
                        DatePicker("Day", selection: Binding(get: { Days.date(goal.date) ?? .now }, set: { goal.date = ISO8601.localDay($0) }), displayedComponents: .date)
                    }
                }
                Section {
                    TextField("One line of detail", text: $goal.detail, axis: .vertical)
                } footer: {
                    Text("Keep it short; add another goal for anything else. Nothing from work.")
                }
                if let problem { Section { Text(problem).foregroundStyle(.red) } }
                if was != nil {
                    Section { Button("Remove Goal", role: .destructive) { removing = true } }
                }
            }
            .confirmationDialog("Remove this goal?", isPresented: $removing, titleVisibility: .visible) {
                Button("Remove", role: .destructive) { save?.run(.goalRemove(goal.id)); dismiss() }
            }
            .navigationTitle(was == nil ? "New Goal" : "Goal")
            .navigationBarTitleDisplayMode(.inline)
            .keyboardDoneButton()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    SaveFormButton(problem: $problem) { .goal(goal, was: was) } done: { _ in dismiss() }
                }
            }
        }
    }
}

private struct ScheduleSheet: View {
    @Environment(\.dismiss) private var dismiss
    private let was: ScheduleForm
    @State private var form: ScheduleForm
    @State private var problem: String?

    init(form: ScheduleForm) {
        was = form
        _form = State(initialValue: form)
    }

    var body: some View {
        NavigationStack {
            Form {
                NumberRow("Days a week", text: $form.days)
                NumberRow("Minutes a session", text: $form.minutes, unit: "min")
                Section {
                    TextField("Sunday: strength training", text: $form.pattern, axis: .vertical).lineLimit(4...10)
                } header: {
                    Text("Weekly Pattern (Optional)")
                } footer: {
                    Text("One line a day, Sunday first. Each week follows it, a little harder each week.")
                }
                if !was.notes.isEmpty {
                    Section {
                        TextField("Notes", text: $form.notes, axis: .vertical).lineLimit(2...8)
                    } header: {
                        Text("Notes for the Planner")
                    } footer: {
                        Text("Better as goals: move each part into its own goal and clear this.")
                    }
                }
                if let problem { Section { Text(problem).foregroundStyle(.red) } }
            }
            .navigationTitle("Weekly Schedule")
            .navigationBarTitleDisplayMode(.inline)
            .keyboardDoneButton()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    SaveFormButton(problem: $problem) { .schedule(form, was: was) } done: { _ in dismiss() }
                }
            }
        }
    }
}
