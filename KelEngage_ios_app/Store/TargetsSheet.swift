import SwiftUI

struct TargetsData: Decodable {
    struct WeighIn: Decodable { let date: String, text: String }
    struct Activity: Decodable, Identifiable { let id: String, label: String }
    let form: TargetsForm, weigh_in: WeighIn?, calc: CalorieQuestions, activities: [Activity]
}
struct CalorieSuggestion: Decodable { var calories: Double? = nil, lines: [String]? = nil, problem: String? = nil }

/// Body › Targets: calories, protein, carbs, fat, the goal weight and lb or kg.
struct TargetsSheet: View {
    @Environment(StoreCopy.self) private var copy
    @Environment(\.dismiss) private var dismiss
    @State private var data: TargetsData?
    @State private var form = TargetsForm()
    @State private var calc: CalorieQuestions?
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NumberRow("Calories", text: $form.calories, unit: "cal")
                    if let data { NavigationLink("Work It Out for Me") { CalorieCalculator(data: data, form: $form, calc: $calc) } }
                } footer: { Text("Exercise you log adds to this for the day.") }
                Section {
                    NumberRow("Protein", text: $form.protein, unit: "g")
                    NumberRow("Carbs", text: $form.carbs, unit: "g")
                    NumberRow("Fat", text: $form.fat, unit: "g")
                }
                Section {
                    Picker("Weight in", selection: Binding(get: { form.units }, set: { change(to: $0) })) { Text("lb").tag("imperial"); Text("kg").tag("metric") }.pickerStyle(.segmented)
                    NumberRow("Goal weight (optional)", text: $form.goal, unit: form.units == "imperial" ? "lb" : "kg")
                }
                if let problem { Text(problem).foregroundStyle(.red) }
            }
            .navigationTitle("Daily Targets").navigationBarTitleDisplayMode(.inline)
            .keyboardDoneButton()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    SaveFormButton(problem: $problem) { .targets(form, was: data?.form ?? form, calc: calc) } done: { _ in dismiss() }
                        .disabled(data == nil || (form == data?.form && calc == nil))
                }
            }
            .onAppear {
                guard data == nil else { return }
                data = copy.ask("targets", as: TargetsData.self)
                form = data?.form ?? form
            }
        }
        .interactiveDismissDisabled(data.map { $0.form != form } ?? false)
    }

    private func change(to units: String) {
        guard units != form.units else { return }
        let arg = JSONValue.object(["goal": .string(form.goal), "from": .string(form.units), "to": .string(units)])
        if units == data?.form.units, let was = data?.form.goal, !was.isEmpty, form.goal == converted(was, from: units, to: form.units) { form.goal = was }
        else { form.goal = copy.ask("goalIn", json: arg, as: String.self) ?? form.goal }
        form.units = units
    }
    private func converted(_ goal: String, from: String, to: String) -> String? {
        copy.ask("goalIn", json: .object(["goal": .string(goal), "from": .string(from), "to": .string(to)]), as: String.self)
    }
}

/// A suggested calorie target from the latest weigh-in; nothing is saved until Kel saves the targets.
private struct CalorieCalculator: View {
    @Environment(StoreCopy.self) private var copy
    @Environment(\.dismiss) private var dismiss
    let data: TargetsData
    @Binding var form: TargetsForm
    @Binding var calc: CalorieQuestions?
    @State private var q = CalorieQuestions()
    @State private var goal = ""
    @State private var answer: CalorieSuggestion?

    private var imperial: Bool { form.units == "imperial" }

    var body: some View {
        Form {
            if let weighIn = data.weigh_in {
                Section {
                    NumberRow("Height", text: $q.height, unit: imperial ? "in" : "cm")
                    NumberRow("Age", text: $q.age)
                    Picker("Sex (for the formula)", selection: $q.sex) { Text("Choose").tag(""); Text("Female").tag("female"); Text("Male").tag("male") }
                    Picker("Activity", selection: $q.activity) { Text("Choose").tag(""); ForEach(data.activities) { Text($0.label).tag($0.id) } }
                    NumberRow("Goal weight", text: $goal, unit: imperial ? "lb" : "kg")
                    NumberRow("In how many weeks", text: $q.weeks)
                } header: { Text("From your weigh-in on \(DayText.short(weighIn.date) ?? weighIn.date): \(weighIn.text)").textCase(nil) }
                footer: { Text("Activity is what you do outside the exercise you log.") }
                Section {
                    Button("Work It Out") { answer = copy.ask("suggestCalories", json: .from(asked) ?? .null, as: CalorieSuggestion.self) }
                    if let calories = answer?.calories {
                        Text("Suggested: \(Num.whole(calories)) calories a day").font(.headline)
                        ForEach(answer?.lines ?? [], id: \.self) { Text($0).font(.callout).foregroundStyle(.secondary) }
                        Button("Use It") {
                            form.calories = String(Int(calories))
                            form.goal = goal
                            calc = asked
                            dismiss()
                        }
                        .bold()
                    }
                    if let problem = answer?.problem { Text(problem).foregroundStyle(.red) }
                } footer: { Text("Mifflin-St Jeor with a standard activity factor. A suggestion, not medical advice.") }
            } else {
                ContentUnavailableView("Log a Weight First", systemImage: "scalemass", description: Text("The calculator starts from your latest weigh-in."))
            }
        }
        .navigationTitle("Calorie Target").navigationBarTitleDisplayMode(.inline)
        .onChange(of: q) { answer = nil }
        .onChange(of: goal) { answer = nil }
        .onAppear {
            q = calc ?? data.calc
            goal = form.goal
            if calc == nil, form.units != data.form.units, let n = Typed.number(q.height) { q.height = Typed.text(imperial ? n / 2.54 : n * 2.54) }
        }
    }

    private var asked: CalorieQuestions { var a = q; a.goal = goal; a.units = form.units; return a }
}

struct StreaksData: Decodable {
    struct Training: Decodable { let current: Int, best: Int, next: Int }
    let day: String, done: Bool, complete: Bool, rest: Bool, current: Int, best: Int, training: Training?
}

/// The logging streak with Done Logging, and the training streak. The page loads the data: an empty section in a List
/// is never shown, so it can't load its own.
struct StreakSection: View {
    @Environment(\.storeSave) private var save
    let streaks: StreaksData?
    var showsTraining = false

    var body: some View {
        if let s = streaks {
            Section {
                if showsTraining, let t = s.training {
                    LabeledContent("Training streak") { Text(t.current == 1 ? "1 day" : "\(t.current) days") + Text(t.best > t.current ? " · best \(t.best)" : "").foregroundStyle(.secondary) }
                }
                LabeledContent("Logging streak") { Text(s.current == 1 ? "1 day" : "\(s.current) days") + Text(s.best > s.current ? " · best \(s.best)" : "").foregroundStyle(.secondary) }
                if let save {
                    let isToday = s.day == ISO8601.localDay()
                    if s.done {
                        HStack {
                            Label(isToday ? "Today is logged" : "This day is logged", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                            Spacer()
                            Button("Undo") { save.run(.dayDone(s.day, false)) }.buttonStyle(.borderless)
                        }
                    } else {
                        Button(isToday ? "Done Logging Today" : "Done Logging This Day", systemImage: "checkmark.circle") { save.run(.dayDone(s.day, true)) }.disabled(!s.complete)
                    }
                }
            }
            footer: {
                if !s.done, !s.complete { Text("Log a meal and an exercise\(s.rest ? "" : " (or have a rest day in your plan)") to finish the day.") }
            }
        }
    }
}

struct RunStats: Decodable {
    struct Run: Decodable, Identifiable { let id: String, name: String, day: String, distance: String, time: String, pace: String, versus: String }
    let week: String, last_week: String, month: String, month_runs: Int, month_pace: String, last_month: String, last_month_runs: Int
    let count: Int, total: String, best_pace: String, average_pace: String, longest: String, longest_day: String, runs: [Run]
}

/// Body › Exercise › Running: the last 90 days, and each run against the one before.
struct RunStatsSection: View {
    let stats: RunStats?

    var body: some View {
        if let s = stats {
            Section("Running, Last 90 Days") {
                LabeledContent("This week", value: "\(s.week) · last week \(s.last_week)")
                LabeledContent("Longest run", value: "\(s.longest) · \(DayText.short(s.longest_day) ?? s.longest_day)")
                if !s.average_pace.isEmpty { LabeledContent("Average pace", value: s.average_pace) }
                NavigationLink("All Run Stats") { RunStatsView(stats: s) }
            }
        }
    }
}

struct RunStatsView: View {
    let stats: RunStats

    var body: some View {
        List {
            Section("Last 90 Days") {
                LabeledContent("Runs", value: "\(stats.count)")
                LabeledContent("Distance", value: stats.total)
                LabeledContent("Longest", value: "\(stats.longest) · \(DayText.short(stats.longest_day) ?? stats.longest_day)")
                LabeledContent("Average pace", value: stats.average_pace)
                LabeledContent("Best pace", value: stats.best_pace)
            }
            Section("This Month") {
                LabeledContent("Distance", value: stats.month)
                LabeledContent("Runs", value: "\(stats.month_runs)")
                if !stats.month_pace.isEmpty { LabeledContent("Average pace", value: stats.month_pace) }
                LabeledContent("Last month", value: "\(stats.last_month) · \(stats.last_month_runs) \(stats.last_month_runs == 1 ? "run" : "runs")")
            }
            Section {
                ForEach(stats.runs) { run in
                    VStack(alignment: .leading, spacing: 2) {
                        LabeledContent(DayText.short(run.day) ?? run.day, value: run.distance)
                        Text("\(run.name) · \(run.time) · \(run.pace)").font(.caption).foregroundStyle(.secondary)
                        if !run.versus.isEmpty {
                            Text(run.versus).font(.caption).foregroundStyle(run.versus.contains("faster") ? .green : run.versus.contains("slower") ? .orange : .secondary)
                        }
                    }
                }
            } header: { Text("Each Run") } footer: { Text("Compared with the run before it. From the runs logged in Kel Engage.") }
        }
        .navigationTitle("Run Stats").navigationBarTitleDisplayMode(.inline)
        .appPage()
    }
}
