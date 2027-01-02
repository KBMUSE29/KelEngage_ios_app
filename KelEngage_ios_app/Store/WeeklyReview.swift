import SwiftUI

// The Weekly Review (Kel, 2026-12-26): last week in numbers and finished things, then Plan the Week, the same plan as Engage
// web's (meta/settings.week_plan), worked out by its rules (derive-week.js).

/// What `KEPhone.weekReview` returns.
struct WeekReview: Decodable {
    struct Group: Decodable, Identifiable { let name: String, items: [String]; var id: String { name } }
    struct Numbers: Decodable, Equatable {
        let workouts_done: Int, workouts_planned: Int, exercise_minutes: Int, distance: Double
        let calories: Double?, target: Double?, logged_days: Int, weight_change: Double?
        let practice: Int, journal: Int, mind: Int
    }
    struct Task: Decodable, Identifiable { let id: String, title: String, project: String?, done: Bool }
    let from: String, to: String, ends_today: Bool, count: Int, groups: [Group], recap: String
    let now: Numbers, before: Numbers, weight_unit: String, distance_unit: String, has_soul: Bool
    /// The week being planned, Monday to Sunday.
    let week: String, week_end: String, planned: Bool, plan_day: Bool
    let focus: String, projects: [String], tasks: [Task], lessons: [Lesson], updated: String
}

/// What `KEPhone.weekChoices` returns.
struct WeekChoices: Decodable {
    struct Limits: Decodable { let projects: Int, tasks: Int, lessons: Int }
    struct Item: Decodable, Identifiable { let id: String, title: String, detail: String }
    struct Group: Decodable, Identifiable { let id: String, name: String, items: [Item] }
    let max: Limits, projects: [Group], tasks: [Group]
}

struct WeekForm: Encodable, Equatable {
    var week = "", focus = "", projects: [String] = [], tasks: [String] = [], lessons: [Lesson] = []
    /// What it was opened on, so a newer plan is never written over.
    var was = "", was_focus = ""
}

extension StoreCopy.Save {
    static func week(_ form: WeekForm) -> Self { .change(.init(kind: "week_save", data: JSONValue.from(form))) }
}

struct WeeklyReviewView: View {
    @State private var model = DerivedModel<WeekReview>("weekReview")

    var body: some View {
        StoreGate(model: model) { WeeklyReviewPage(review: $0) }.navigationTitle("Weekly Review").appPage()
    }
}

private struct WeeklyReviewPage: View {
    @Environment(\.storeSave) private var save
    let review: WeekReview
    @Environment(StoreCopy.self) private var copy
    @State private var isPlanning = false
    private struct Suggestion: Decodable { let id: String, text: String, offer: String }

    var body: some View {
        List {
            Section {
                if !review.focus.isEmpty { Label(review.focus, systemImage: "scope") }
                ForEach(review.tasks) { task in
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(task.title).strikethrough(task.done).foregroundStyle(task.done ? .secondary : .primary)
                            if let project = task.project { Text(project).font(.caption).foregroundStyle(.secondary) }
                        }
                    } icon: {
                        Image(systemName: task.done ? "checkmark.circle.fill" : "circle").foregroundStyle(task.done ? .green : .secondary)
                    }
                    .accessibilityElement(children: .combine).accessibilityValue(task.done ? "Done" : "Not done")
                }
                if save != nil {
                    Button(review.planned ? "Change the Plan" : "Plan the Week", systemImage: "calendar.badge.plus") { isPlanning = true }.bold(!review.planned)
                }
            } header: {
                HStack {
                    Text(review.week <= ISO8601.localDay() ? "This Week" : "Week of \(DayText.short(review.week) ?? review.week)")
                    if !review.tasks.isEmpty { Spacer(); Text("\(review.tasks.filter(\.done).count) of \(review.tasks.count) done") }
                }
            }
            Section {
                if review.now.workouts_planned > 0 {
                    row("Workouts", "figure.run", "\(review.now.workouts_done) of \(review.now.workouts_planned)", was: review.before.workouts_planned > 0 ? "\(review.before.workouts_done) of \(review.before.workouts_planned)" : nil)
                }
                row("Exercise", "timer", "\(review.now.exercise_minutes) min", was: "\(review.before.exercise_minutes) min")
                if review.now.distance > 0 || review.before.distance > 0 {
                    row("Distance", "point.topleft.down.to.point.bottomright.curvepath", "\(Num.one(review.now.distance)) \(review.distance_unit)", was: "\(Num.one(review.before.distance)) \(review.distance_unit)")
                }
                if let calories = review.now.calories {
                    row("Calories a Day", "fork.knife", Num.whole(calories) + (review.now.target.map { " of \(Num.whole($0))" } ?? ""), was: review.before.calories.map(Num.whole))
                }
                row("Days With Meals Logged", "list.bullet", "\(review.now.logged_days) of 7", was: "\(review.before.logged_days)")
                if let change = review.now.weight_change { row("Weight", "scalemass", signed(change), was: review.before.weight_change.map(signed)) }
                DisclosureGroup("Practice, Journal and Mind Games") {
                    if review.has_soul {
                        row("Practice", "leaf", days(review.now.practice), was: "\(review.before.practice)")
                        row("Journal", "square.and.pencil", days(review.now.journal), was: "\(review.before.journal)")
                    }
                    row("Mind Games", "brain.head.profile", days(review.now.mind), was: "\(review.before.mind)")
                }
                if !review.recap.isEmpty { Text(review.recap) }
                NavigationLink("Everything Done") { HistoryView() }
                NavigationLink("Patterns") { PatternsView() }
            } header: {
                Text("Last Week · \(review.count == 1 ? "1 Thing" : "\(review.count) Things") Done")
            } footer: {
                Text("\(DayText.short(review.from) ?? review.from) to \(DayText.short(review.to) ?? review.to). \(review.ends_today ? "Today still counts. " : "")The smaller number is the week before.")
            }
            if let save, let s = copy.ask("weekSuggestion", as: Suggestion?.self) ?? nil {
                Section("One Suggestion") {
                    Text(s.text)
                    Button(s.offer, systemImage: "star") { save.run(.next(s.id, true), undo: .next(s.id, false)) }.disabled(save.isBusy)
                }
            }
        }
        .sheet(isPresented: $isPlanning) { PlanWeekSheet(review: review) }
    }

    private func days(_ n: Int) -> String { n == 1 ? "1 day" : "\(n) days" }
    private func signed(_ v: Double) -> String { v == 0 ? "No change" : "\(v > 0 ? "+" : "−")\(Num.one(abs(v))) \(review.weight_unit)" }

    private func row(_ title: String, _ image: String, _ value: String, was: String?) -> some View {
        LabeledContent {
            VStack(alignment: .trailing, spacing: 0) {
                Text(value).monospacedDigit().foregroundStyle(.primary)
                if let was { Text(was).font(.caption.monospacedDigit()).foregroundStyle(.secondary).accessibilityLabel("Week before: \(was)") }
            }
        } label: {
            Label(title, systemImage: image)
        }
    }
}

/// Focus, projects, tasks in order, and up to three lessons to come back to. Nothing changes until Save.
struct PlanWeekSheet: View {
    @Environment(StoreCopy.self) private var copy
    @Environment(\.dismiss) private var dismiss
    let review: WeekReview
    @State private var form: WeekForm
    @State private var opened: WeekForm
    @State private var problem: String?
    @State private var pool: [Lesson]?
    @State private var isReading = false
    @State private var google = GoogleAccount.shared

    init(review: WeekReview) {
        self.review = review
        let form = WeekForm(week: review.week, focus: review.focus, projects: review.projects, tasks: review.tasks.filter { !$0.done }.map(\.id),
                            lessons: review.lessons, was: review.updated, was_focus: review.focus)
        _form = State(initialValue: form)
        _opened = State(initialValue: form)
    }

    private var choices: WeekChoices? {
        try? Rules.shared.derive("weekChoices", state: copy.state(), revision: copy.revision, today: ISO8601.localDay(),
                                 arg: String(decoding: (try? JSONEncoder().encode(form.projects)) ?? Data("[]".utf8), as: UTF8.self), as: WeekChoices.self)
    }

    var body: some View {
        NavigationStack {
            Form {
                if let problem { Text(problem).foregroundStyle(.red) }
                Section("Focus") { TextField("The week in one line", text: $form.focus, axis: .vertical) }
                if let choices {
                    pick("Projects", choices.projects, $form.projects, max: choices.max.projects, footer: "Marked This Week in Actions.")
                    pick("Tasks", choices.tasks, $form.tasks, max: choices.max.tasks, numbered: true, footer: "Most important first. The first five also become your Next Action list, which Today shows.")
                    lessons(max: choices.max.lessons)
                }
            }
            .navigationTitle("Plan the Week").navigationBarTitleDisplayMode(.inline)
            .keyboardDoneButton()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { SaveFormButton(problem: $problem) { .week(form) } done: { _ in dismiss() } }
            }
        }
        .interactiveDismissDisabled(form != opened)
        .onChange(of: form.projects) { _, now in
            // A step of a project no longer picked leaves the list, as in Engage web.
            let left = Set(choices?.tasks.flatMap { $0.items.map(\.id) } ?? form.tasks)
            form.tasks.removeAll { !left.contains($0) }
        }
    }

    private func pick(_ title: String, _ groups: [WeekChoices.Group], _ ids: Binding<[String]>, max: Int, numbered: Bool = false, footer: String) -> some View {
        Section {
            if groups.isEmpty { Text("Nothing open to pick.").foregroundStyle(.secondary) }
            ForEach(groups) { group in
                DisclosureGroup {
                    ForEach(group.items) { item in
                        let n = ids.wrappedValue.firstIndex(of: item.id)
                        PickRow(title: item.title, detail: item.detail, number: numbered ? n.map { $0 + 1 } : nil, isOn: n != nil) {
                            if let n { ids.wrappedValue.remove(at: n) } else { ids.wrappedValue.append(item.id) }
                        }
                        .disabled(n == nil && ids.wrappedValue.count >= max)
                    }
                } label: {
                    let n = group.items.filter { ids.wrappedValue.contains($0.id) }.count
                    LabeledContent(group.name, value: n > 0 ? "\(n) picked" : "\(group.items.count)")
                }
            }
        } header: {
            Text("\(title) · \(ids.wrappedValue.count) of up to \(max)")
        } footer: {
            Text(footer)
        }
    }

    private func lessons(max: Int) -> some View {
        Section {
            ForEach(form.lessons + (pool ?? []).filter { !form.lessons.contains($0) }, id: \.self) { lesson in
                let n = form.lessons.firstIndex(of: lesson)
                PickRow(title: lesson.trigger, detail: "→ " + lesson.move, isOn: n != nil) {
                    if let n { form.lessons.remove(at: n) } else { form.lessons.append(lesson) }
                }
                .disabled(n == nil && form.lessons.count >= max)
            }
            if isReading { ProgressView() } else if google.isSignedIn {
                Button(pool == nil ? "Pick Lessons" : "Show Others", systemImage: "book") { read() }
            }
        } header: {
            Text("Lessons to Come Back To · \(form.lessons.count) of up to \(max)")
        } footer: {
            Text(google.isSignedIn ? "From your Audible Lessons doc, without the work sections. They show in Soul." : "Sign in under Settings › Google Drive to pick from your Audible Lessons doc.")
        }
    }

    private func read() {
        isReading = true
        problem = nil
        Task {
            defer { isReading = false }
            do { pool = Array(try copy.lessons(fromDoc: await LessonsDoc(account: google).json()).shuffled().prefix(6)) } catch {
                problem = (error as? Rules.RulesError)?.plain ?? error.localizedDescription
            }
        }
    }
}

struct PickRow: View {
    let title: String, detail: String
    var number: Int? = nil
    let isOn: Bool
    let tap: () -> Void

    var body: some View {
        Button(action: tap) {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: number.map { "\($0).circle.fill" } ?? (isOn ? "checkmark.circle.fill" : "circle")).foregroundStyle(isOn ? Color.accentColor : .secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(.primary)
                    if !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(.secondary) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
    }
}
