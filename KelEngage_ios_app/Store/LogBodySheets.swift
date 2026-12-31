import SwiftUI

extension StoreCopy {
    /// What the rules say about a save before anything is sent: fine, something to fix, or a jump to confirm. Runs on
    /// the phone's copy only, so a sheet can stay open with the message.
    enum SaveCheck: Equatable { case ok, problem(String), confirm(String) }

    func check(_ request: Save) -> SaveCheck {
        do {
            _ = try plan(request, today: ISO8601.localDay(), now: .now)
            return .ok
        } catch SaveError.confirm(let message) {
            return .confirm(message)
        } catch {
            return .problem(error.localizedDescription)
        }
    }

    /// One call to `KEPhone.exercise` (derive-body.js).
    func exercise<T: Decodable>(_ arg: [String: Any], as type: T.Type) -> T? {
        guard isComplete, let data = try? JSONSerialization.data(withJSONObject: arg) else { return nil }
        return try? Rules.shared.derive("exercise", state: state(), revision: revision, today: ISO8601.localDay(),
                                        arg: String(decoding: data, as: UTF8.self), as: T.self)
    }
}

/// A number field's text, read the way the rules read it (a comma for a decimal point is fine).
enum Typed {
    static func number(_ text: String) -> Double? {
        Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
    }
    static func text(_ value: Double?, digits: Int = 1) -> String {
        guard let value else { return "" }
        return value.formatted(.number.precision(.fractionLength(0...digits)).grouping(.never))
    }
}

/// A labeled number field on one line: "Calories ……… 450 cal".
struct NumberRow: View {
    let label: String
    @Binding var text: String
    var unit: String = ""

    init(_ label: String, text: Binding<String>, unit: String = "") {
        self.label = label
        _text = text
        self.unit = unit
    }

    var body: some View {
        LabeledContent(label) {
            HStack(spacing: 6) {
                // The label is already beside it.
                TextField(label, text: $text, prompt: Text("–"))
                    #if os(iOS)
                    .keyboardType(.decimalPad)
                    #endif
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                if !unit.isEmpty { Text(unit).foregroundStyle(.secondary) }
            }
        }
    }
}

// MARK: - Log Exercise

/// One row of + Exercise, as `KH.exerciseRows` makes it (strings, as typed).
struct ExerciseRow: Codable, Identifiable, Equatable {
    var key: String
    var activity: String
    var kind: String
    var minutes: String
    var sets: String
    var reps: String
    var weightKg: String
    var calories: String
    var caloriesTyped: Bool
    var source: String
    var distanceKm: String?
    var watch: Bool?
    var takes_distance: Bool?
    var id: String { key }

    var json: [String: Any] {
        guard let data = try? JSONEncoder().encode(self), let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return o
    }
    var jsonValue: JSONValue? {
        (try? JSONEncoder().encode(self)).flatMap { try? JSONDecoder().decode(JSONValue.self, from: $0) }
    }
}

struct ExerciseAnswer: Decodable {
    struct Units: Decodable { let weight: String, distance: String, imperial: Bool }
    struct Hit: Decodable, Identifiable { let name: String, kind: String; var id: String { name } }
    var row: ExerciseRow? = nil
    var rows: [ExerciseRow]? = nil
    var hits: [Hit]? = nil
    var note: String? = nil
    var units: Units? = nil
    var can_save: Bool? = nil
    /// Claude's own remark about a described workout.
    var notes: String? = nil
    /// Spoken sets with nothing in them the rules know.
    var missed: [String]? = nil
}

/// + Exercise, as Engage web's: search the activity list, then minutes (or sets × reps × weight) per row, with
/// calories from the MET table and the day's weigh-in unless typed (never AI, never-happen #7). Claude can fill in the
/// names, minutes and sets from a description (Kel, 2026-12-30); Kel checks the rows and saves.
struct LogExerciseSheet: View {
    @Environment(StoreCopy.self) private var copy
    @Environment(\.storeSave) private var save
    @Environment(\.dismiss) private var dismiss
    @State private var day = Date.now
    @State private var query = ""
    @State private var rows: [ExerciseRow] = []
    @State private var note = ""
    @State private var units: ExerciseAnswer.Units?
    @State private var problem: String?
    @Environment(UploadStore.self) private var uploadStore
    @State private var words = ""
    @State private var remark = ""
    /// Shown under the button, not at the end of the form where the keyboard hides it.
    @State private var askProblem: String?
    @FocusState private var isDescribing: Bool
    @State private var asking: Task<Void, Never>?
    /// A workout said to the watch: its sets are the rows, to check before Save.
    var spoken: SpokenWorkout?
    @State private var missed: Set<String> = []
    @State private var byWatch = false
    @State private var isSaving = false
    @State private var deleting = false

    init(spoken: SpokenWorkout? = nil) {
        self.spoken = spoken
        _day = State(initialValue: spoken?.started ?? .now)
    }

    private var date: String { ISO8601.localDay(day) }
    private var described: String { words.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var hits: [ExerciseAnswer.Hit] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return [] }
        return copy.exercise(["op": "search", "q": q], as: ExerciseAnswer.self)?.hits ?? []
    }

    var body: some View {
        NavigationStack {
            Form {
                DatePicker("Day", selection: $day, in: ...Date.now, displayedComponents: .date)
                if let spoken { folded; said(spoken) }
                Section {
                    TextField(spoken == nil ? "Search activities" : "Add another exercise", text: $query).autocorrectionDisabled()
                    ForEach(hits) { hit in
                        Button { add(["op": "pick", "name": hit.name, "date": date]) } label: {
                            HStack {
                                Text(hit.name).foregroundStyle(.primary)
                                Spacer()
                                Text(hit.kind == "strength" ? "Sets × reps" : "Minutes").font(.caption).foregroundStyle(.secondary)
                                Image(systemName: "plus.circle.fill")
                            }
                            .contentShape(.rect)
                        }
                    }
                    if !query.trimmingCharacters(in: .whitespaces).isEmpty && hits.isEmpty {
                        Text("Nothing on the list matches. Use Add Your Own to name it yourself.").font(.callout).foregroundStyle(.secondary)
                    }
                    Button("Add Your Own", systemImage: "plus") { add(["op": "blank", "date": date]) }
                }
                if spoken == nil {
                    Section {
                        TextField("Or describe it: 20 min bike, then 3 sets of 10 squats at 95 lb", text: $words, axis: .vertical).lineLimit(2...5).focused($isDescribing)
                        Button("Fill In with AI", systemImage: "sparkles") { fillIn() }.disabled(described.isEmpty || described.count > 500 || asking != nil)
                        if let askProblem { Text(askProblem).foregroundStyle(.red) }
                        else if described.count > 500 { Text("Keep it under 500 characters.").foregroundStyle(.red) }
                    } footer: {
                        Text(remark.isEmpty ? "What you write goes to Claude, which fills in the exercises. Calories are still worked out here." : "Claude: \(remark)")
                    }
                }
                if spoken == nil { ForEach($rows) { $row in
                    Section {
                        ExerciseRowFields(row: $row, units: units, date: date)
                    } header: {
                        HStack {
                            Text(row.activity.isEmpty ? "Exercise" : row.activity)
                            Spacer()
                            Button("Remove", systemImage: "xmark.circle.fill") { rows.removeAll { $0.key == row.key } }
                                .labelStyle(.iconOnly).foregroundStyle(.secondary)
                        }
                    }
                } }
                if !rows.isEmpty {
                    Section {} footer: { Text(note) }
                }
                if let problem {
                    Section { Text(problem).foregroundStyle(.red) }
                }
                if spoken != nil { Button("Delete Workout", role: .destructive) { deleting = true } }
            }
            .modifier(ThinkingOverlay(words: asking == nil ? nil : "Claude is reading it…"))
            .interactiveDismissDisabled(asking != nil)
            .navigationTitle(spoken == nil ? "Log Exercise" : "Check Your Workout")
            .navigationBarTitleDisplayMode(.inline)
            .keyboardDoneButton()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { asking?.cancel(); dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { submit() }.disabled(rows.isEmpty || save == nil || isSaving) }
            }
            .onChange(of: date) { recompute() }
            .onAppear { if let spoken, rows.isEmpty { fillIn(spoken) } }
            .confirmationDialog("Delete this workout?", isPresented: $deleting, titleVisibility: .visible) {
                Button("Delete", role: .destructive) { if let spoken { VoiceBook.shared.remove(spoken.id) }; dismiss() }
            } message: {
                Text("What you said is deleted and nothing is logged.")
            }
        }
    }

    /// A spoken workout can be long: one line an exercise, opened to change it.
    private var folded: some View {
        Section {
            ForEach($rows) { $row in
                DisclosureGroup {
                    ExerciseRowFields(row: $row, units: units, date: date)
                    Button("Remove", role: .destructive) { rows.removeAll { $0.key == row.key } }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.activity.isEmpty ? "Exercise" : row.activity)
                        Text(summary(row)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if rows.isEmpty { Text("No exercises yet. Add them below.").foregroundStyle(.secondary) }
        } header: {
            Text("Exercises")
        } footer: {
            Text("Tap one to change it, then Save. Nothing is logged until you do.")
        }
    }

    private func summary(_ row: ExerciseRow) -> String {
        var parts: [String] = []
        if row.kind == "strength" {
            parts.append(row.reps.isEmpty ? (row.sets == "1" ? "1 set" : "\(row.sets) sets") : "\(row.sets) × \(row.reps)")
            if let kg = Typed.number(row.weightKg), kg > 0 { parts.append("\(Typed.text(units?.imperial == true ? kg / 0.45359237 : kg)) \(units?.weight ?? "")") }
        }
        if let minutes = Typed.number(row.minutes), minutes > 0 { parts.append(minutes < 1 ? "\(Int((minutes * 60).rounded())) sec" : "\(Typed.text(minutes)) min") }
        parts.append(row.watch == true ? "0 cal" : row.calories.isEmpty ? "no calories yet" : "\(row.calories) cal")
        return parts.joined(separator: " · ")
    }

    @ViewBuilder private func said(_ spoken: SpokenWorkout) -> some View {
        Section {
            ForEach(spoken.sets) { set in
                LabeledContent {
                    Text(set.at, format: .dateTime.hour().minute())
                } label: {
                    Text(set.shown)
                    if let text = set.text, missed.contains(text) { Text("Not understood. Add it below.").foregroundStyle(.orange) }
                }
            }
        } header: {
            Text("What You Said")
        }
        Section {
            Toggle("Counted by Apple Watch", isOn: $byWatch).onChange(of: byWatch) {
                for i in rows.indices { rows[i].watch = byWatch }
            }
        } footer: {
            Text(byWatch ? "Saved with 0 calories, because your Watch's active calories for the day already have it."
                 : "The calories are added to your Watch's active calories, which may already have part of them.")
        }
    }

    private func fillIn(_ spoken: SpokenWorkout) {
        guard let read = copy.spokenSets(spoken.phrases, date: date) else { problem = "Your lists aren't on this iPhone yet. Close this and try again in a moment."; return }
        rows = read.rows ?? []
        note = read.note ?? ""
        units = read.units
        missed = Set(read.missed ?? [])
    }

    private func add(_ arg: [String: Any]) {
        guard let answer = copy.exercise(arg, as: ExerciseAnswer.self), var row = answer.row else { return }
        row.watch = byWatch ? true : row.watch
        rows.append(row)
        note = answer.note ?? ""
        units = answer.units
        query = ""
        problem = nil
    }

    /// Asked once per tap (it costs money); the rows are added for Kel to check, and nothing is saved.
    private func fillIn() {
        guard let api = uploadStore.companion else { askProblem = uploadStore.configurationProblem ?? "Set up the Companion in Settings."; return }
        askProblem = nil
        remark = ""
        isDescribing = false
        let text = described
        asking = Task {
            defer { asking = nil }
            do {
                let answer = try await api.draft("exercise", ["text": text], field: "exercise")
                guard !Task.isCancelled else { return }
                guard let read = copy.ask("exerciseFromWords", json: .object(["answer": answer, "date": .string(date)]), as: ExerciseAnswer.self), let made = read.rows, !made.isEmpty else {
                    askProblem = "Claude's answer couldn't be used. Try again, or search the list."
                    return
                }
                rows += made
                note = read.note ?? note
                units = read.units ?? units
                remark = read.notes ?? ""
                words = ""
            } catch {
                if !Task.isCancelled { askProblem = error.localizedDescription }
            }
        }
    }

    /// A new day can mean a different weigh-in, so calories are worked out again.
    private func recompute() {
        guard !rows.isEmpty, let answer = copy.exercise(["op": "rows", "rows": rows.map(\.json), "date": date], as: ExerciseAnswer.self) else { return }
        rows = answer.rows ?? rows
        note = answer.note ?? note
    }

    private func submit() {
        guard let save else { return }
        let request = StoreCopy.Save.exercise(date: date, rows: rows.compactMap(\.jsonValue))
        if case .problem(let message) = copy.check(request) { problem = message; return }
        guard let spoken else { save.run(request); dismiss(); return }
        // What was said is only let go once its entries are safe.
        isSaving = true
        Task {
            defer { isSaving = false }
            do {
                _ = try await copy.save(request)
            } catch StoreCopy.SaveError.refused {
                // It's in Waiting to Send, with the reason.
            } catch {
                problem = error.localizedDescription
                return
            }
            VoiceBook.shared.remove(spoken.id)
            dismiss()
        }
    }
}

/// One exercise row's fields. Each change goes through `KH.exerciseRows.updateRow`, so calories follow as on the web.
private struct ExerciseRowFields: View {
    @Environment(StoreCopy.self) private var copy
    @Binding var row: ExerciseRow
    let units: ExerciseAnswer.Units?
    let date: String

    var body: some View {
        if row.activity.isEmpty || row.source == "manual" {
            TextField("Exercise", text: field("activity", \.activity))
        }
        if row.kind == "strength" {
            NumberRow("Sets", text: field("sets", \.sets))
            NumberRow("Reps", text: field("reps", \.reps))
            NumberRow("Weight", text: weight, unit: units?.weight ?? "")
        }
        NumberRow(row.kind == "strength" ? "Minutes (optional)" : "Minutes", text: field("minutes", \.minutes), unit: "min")
        HStack {
            ForEach([15, 30, 45, 60], id: \.self) { m in
                Button("\(m)") { change(["minutes": String(m)]) }
                    .buttonStyle(.bordered)
                    .tint(row.minutes.trimmingCharacters(in: .whitespaces) == String(m) ? .accentColor : .secondary)
                    .accessibilityLabel("\(m) minutes")
            }
        }
        if row.takes_distance == true {
            NumberRow("Distance", text: distance, unit: units?.distance ?? "")
        }
        if row.kind != "strength" {
            Toggle(isOn: Binding(get: { row.watch ?? false }, set: { change(["watch": $0]) })) {
                Text("Counted by Apple Watch")
                Text("Its calories come in with Daily activity, so this saves 0 cal.")
            }
        }
        if row.watch != true {
            NumberRow("Calories", text: field("calories", \.calories), unit: "cal")
        }
    }

    private func field(_ key: String, _ path: KeyPath<ExerciseRow, String>) -> Binding<String> {
        Binding(get: { row[keyPath: path] }, set: { change([key: $0]) })
    }

    private var weight: Binding<String> {
        Binding(get: {
            guard let kg = Typed.number(row.weightKg), !row.weightKg.isEmpty else { return "" }
            return Typed.text(units?.imperial == true ? kg / 0.45359237 : kg)
        }, set: { change(["weight": $0]) })
    }

    private var distance: Binding<String> {
        Binding(get: {
            guard let km = Typed.number(row.distanceKm ?? ""), km > 0 else { return "" }
            return Typed.text(units?.imperial == true ? km / 1.609344 : km, digits: 2)
        }, set: { change(["distance": $0]) })
    }

    private func change(_ patch: [String: Any]) {
        if let next = copy.exercise(["op": "update", "row": row.json, "patch": patch, "date": date], as: ExerciseAnswer.self)?.row {
            row = next
        }
    }
}

// MARK: - Logger edits

/// Changes a weigh-in, with + Weight's checks against the other weigh-ins (a big jump asks for Save Anyway).
struct WeightEditSheet: View {
    @Environment(StoreCopy.self) private var copy
    @Environment(\.storeSave) private var save
    @Environment(\.dismiss) private var dismiss
    let weight: DayLog.Weight
    let unit: String
    @State private var value: String
    @State private var note: String
    @State private var problem: String?
    @State private var confirming = false

    init(weight: DayLog.Weight, unit: String) {
        self.weight = weight
        self.unit = unit
        _value = State(initialValue: Typed.text(weight.value))
        _note = State(initialValue: weight.note ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                NumberRow("Weight", text: $value, unit: unit)
                    .onChange(of: value) { confirming = false; problem = nil }
                TextField("Note (optional)", text: $note)
                if let problem { Section { Text(problem).foregroundStyle(confirming ? .orange : .red) } }
            }
            .navigationTitle("Change Weigh-In")
            .navigationBarTitleDisplayMode(.inline)
            .keyboardDoneButton()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(confirming ? "Save Anyway" : "Save") { submit() }.disabled(save == nil || Typed.number(value) == nil)
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func submit() {
        guard let save else { return }
        let request = StoreCopy.Save.editWeight(weight.id, value: value, note: note, confirm: confirming)
        switch copy.check(request) {
        case .ok:
            save.run(request)
            dismiss()
        case .problem(let message): problem = message
        case .confirm(let message): problem = message; confirming = true
        }
    }
}

/// Changes a logged exercise as Engage web does: activity, minutes, calories (worked out again from the MET table
/// until calories are typed), a run's distance and a note.
struct ExerciseEditSheet: View {
    @Environment(StoreCopy.self) private var copy
    @Environment(\.storeSave) private var save
    @Environment(\.dismiss) private var dismiss
    let exercise: DayLog.Exercise
    let day: String
    let distanceUnit: String
    @State private var edit: StoreCopy.Save.ExerciseEdit
    @State private var caloriesTyped = false
    @State private var problem: String?

    init(exercise: DayLog.Exercise, day: String, distanceUnit: String) {
        self.exercise = exercise
        self.day = day
        self.distanceUnit = distanceUnit
        _edit = State(initialValue: .init(activity: exercise.name, minutes: Typed.text(exercise.minutes), calories: Typed.text(exercise.calories, digits: 0),
                                          distance: Typed.text(exercise.distance, digits: 2), note: exercise.note ?? ""))
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Activity", text: $edit.activity)
                NumberRow("Minutes", text: $edit.minutes, unit: "min")
                if exercise.takes_distance == true || !edit.distance.isEmpty {
                    NumberRow("Distance", text: $edit.distance, unit: distanceUnit)
                }
                Section {
                    NumberRow("Calories", text: Binding(get: { edit.calories }, set: { edit.calories = $0; caloriesTyped = true }), unit: "cal")
                } footer: {
                    Text(caloriesTyped ? "Your calories are kept." : "Calories follow the MET table and your weigh-in until you type them.")
                }
                TextField("Note (optional)", text: $edit.note)
                if let problem { Section { Text(problem).foregroundStyle(.red) } }
            }
            .navigationTitle("Change Exercise")
            .navigationBarTitleDisplayMode(.inline)
            .keyboardDoneButton()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { submit() }.disabled(save == nil) }
            }
            .onChange(of: edit.activity) { suggest() }
            .onChange(of: edit.minutes) { suggest() }
        }
        .presentationDetents([.medium, .large])
    }

    private struct Suggested: Decodable { let calories: Double? }

    private func suggest() {
        guard !caloriesTyped,
              let c = copy.exercise(["op": "edit_calories", "activity": edit.activity, "minutes": edit.minutes, "date": day], as: Suggested.self)?.calories
        else { return }
        edit.calories = Typed.text(c, digits: 0)
    }

    private func submit() {
        guard let save else { return }
        let request = StoreCopy.Save.editExercise(exercise.id, edit)
        if case .problem(let message) = copy.check(request) { problem = message; return }
        save.run(request)
        dismiss()
    }
}
