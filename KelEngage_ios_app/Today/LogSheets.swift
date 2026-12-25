import SwiftUI

/// Log Meal: Estimate with AI, or Enter by Hand with Kel's own numbers, saved as Engage web saves them. With no signal,
/// Keep for Later leaves the words on this iPhone (MealDrafts) until he finishes the meal.
struct LogMealSheet: View {
    @Environment(StoreCopy.self) private var copy
    @Environment(\.storeSave) private var save
    @Environment(\.dismiss) private var dismiss
    private let draft: MealDrafts.Draft?
    /// After the meal is saved or kept, so the scanner behind closes too.
    private let done: () -> Void
    @State private var text: String
    @State private var day: Date
    @State private var byHand = false
    @State private var numbers = ["", "", "", ""]
    @State private var problem: String?
    @State private var estimating = false
    @FocusState private var isFocused: Bool

    init(draft: MealDrafts.Draft? = nil, done: @escaping () -> Void = {}) {
        self.draft = draft
        self.done = done
        _text = State(initialValue: draft?.text ?? "")
        _day = State(initialValue: draft.flatMap { Days.date($0.day) } ?? .now)
    }

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var date: String { ISO8601.localDay(day) }
    private static let fields = [("Calories", "cal"), ("Protein", "g"), ("Carbs", "g"), ("Fat", "g")]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("What did you eat?", text: $text, axis: .vertical)
                        .lineLimit(3...8)
                        .focused($isFocused)
                } footer: {
                    Text("Tap the microphone on the keyboard to dictate.")
                }
                if save != nil {
                    Section {
                        Button("Estimate with AI", systemImage: "sparkles") { estimating = true }.bold()
                    } footer: {
                        Text("Claude estimates the calories from your words, a photo or both. You check it before it's saved.")
                    }
                    Section {
                        Toggle("Enter by Hand", isOn: $byHand.animation())
                        if byHand {
                            ForEach(Self.fields.indices, id: \.self) { i in NumberRow(Self.fields[i].0, text: $numbers[i], unit: Self.fields[i].1) }
                        }
                    } footer: {
                        if byHand { Text("Leave a macro blank if you don't know it; it counts as 0.") }
                    }
                } else {
                    Section { Text("This iPhone can't save meals yet. Keep it for later, and finish it once your lists have loaded.").foregroundStyle(.secondary) }
                }
                LogDayRow(day: $day)
                Section {
                    Button("Keep for Later", systemImage: "tray.and.arrow.down") { keep() }.disabled(trimmed.isEmpty)
                } footer: {
                    Text("No connection? Your words stay on this iPhone, under Meals to Finish. They don't count until you finish the meal.")
                }
                if let problem { Section { Text(problem).foregroundStyle(.red) } }
            }
            .navigationTitle("Log Meal")
            .navigationBarTitleDisplayMode(.inline)
            .keyboardDoneButton()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if byHand { Button("Save") { submit() }.disabled(trimmed.isEmpty || save == nil) }
                }
            }
            .onAppear { isFocused = draft == nil }
            .sheet(isPresented: $estimating) {
                EstimateMealSheet(text: trimmed, day: day, keep: keepDraft) { finish() }
            }
        }
        .presentationDetents([.large])
    }

    private func finish() {
        if let draft { MealDrafts.shared.remove(draft.id) }
        dismiss()
        done()
    }

    /// False when it couldn't be stored.
    private func keepDraft(_ words: String, _ day: Date) -> Bool {
        var kept = draft ?? .init(text: "", day: "")
        kept.text = words
        kept.day = ISO8601.localDay(day)
        guard MealDrafts.shared.keep(kept) else { return false }
        dismiss()
        done()
        return true
    }

    private func keep() {
        if !keepDraft(trimmed, day) { problem = "This iPhone couldn't store it. Free up some space and try again." }
    }

    private func submit() {
        guard let save else { return }
        let request = StoreCopy.Save.typedMeal(.init(description: trimmed, calories: numbers[0], protein: numbers[1], carbs: numbers[2], fat: numbers[3],
                                                     date: date))
        if case .problem(let message) = copy.check(request) { problem = message; return }
        save.run(request)
        finish()
    }
}

struct WeighInSheet: View {
    let health: Snapshot.Health?
    let log: (Change) -> Void
    /// Set after the switch: the weigh-in is saved straight to Kel Engage, with nothing to confirm there.
    @Environment(\.storeSave) private var storeSave
    @Environment(StoreCopy.self) private var copy
    @Environment(\.dismiss) private var dismiss
    @State private var value: Double?
    @State private var jump: String?
    @FocusState private var isFocused: Bool

    private var usesPounds: Bool { health?.usesPounds ?? true }
    private var unit: String { usesPounds ? "lb" : "kg" }
    /// What the Companion accepts, so a typo is caught here.
    private var isPlausible: Bool { value.map { (usesPounds ? 80...500 : 36...227).contains($0) } ?? false }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        TextField("Weight", value: $value, format: .number.precision(.fractionLength(0...1)))
                            #if os(iOS)
                            .keyboardType(.decimalPad)
                            #endif
                            .font(.title.monospacedDigit())
                            .focused($isFocused)
                        Text(unit).foregroundStyle(.secondary)
                    }
                } footer: {
                    if let last = health?.weight {
                        let shown = usesPounds ? last.kg / 0.45359237 : last.kg
                        Text("Last: \(shown.formatted(.number.precision(.fractionLength(1)))) \(unit) on \(last.date).\(storeSave == nil ? " Confirm this one in Kel Engage." : "")")
                    } else if storeSave == nil {
                        Text("Confirm it in Kel Engage.")
                    }
                }
                if let jump { Section { Text(jump).foregroundStyle(.orange) } }
            }
            .navigationTitle("Weigh In")
            .navigationBarTitleDisplayMode(.inline)
            .keyboardDoneButton()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(storeSave == nil ? "Send" : jump == nil ? "Save" : "Save Anyway") { submit() }.disabled(!isPlausible)
                }
            }
            .onChange(of: value) { jump = nil }
            .onAppear { isFocused = true }
        }
        .presentationDetents([.medium])
    }

    /// After the switch, a big jump from the nearest weigh-in is shown first, as Engage web's + Weight does.
    private func submit() {
        guard let value else { return }
        let rounded = (value * 10).rounded() / 10, day = ISO8601.localDay()
        if storeSave != nil, jump == nil, case .confirm(let message) = copy.check(.weight(value: rounded, unit: unit, date: day)) {
            jump = message
            return
        }
        log(.weight(value: rounded, unit: unit, date: day))
        dismiss()
    }
}

struct AddTodoSheet: View {
    let log: (Change) -> Void
    @State private var title = ""
    @State private var isTop = false
    @FocusState private var isFocused: Bool

    private var trimmed: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                TextField("To-do", text: $title).focused($isFocused)
                Toggle("Top of the list", isOn: $isTop)
            }
            .navigationTitle("Add To-Do")
            .sheetButtons(confirm: "Add", isDisabled: trimmed.isEmpty) { log(.addTodo(title: String(trimmed.prefix(200)), top: isTop)) }
            .onAppear { isFocused = true }
        }
        .presentationDetents([.medium])
    }
}

struct RecentMealsView: View {
    let meals: [Snapshot.Health.RecentMeal]
    let log: (Change) -> Void
    @Environment(\.storeSave) private var storeSave
    @State private var sent: Set<String> = []
    @State private var day = Date.now

    var body: some View {
        List {
            LogDayRow(day: $day)
            Section {
                ForEach(meals) { meal in
                    Button {
                        log(.recentMeal(key: meal.key, name: meal.name, calories: meal.calories, date: ISO8601.localDay(day)))
                        sent.insert(meal.key)
                    } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(meal.name)
                                if let calories = meal.calories { Text("\(Int(calories)) cal").font(.caption).foregroundStyle(.secondary) }
                            }
                            Spacer()
                            if sent.contains(meal.key) { Image(systemName: "checkmark").foregroundStyle(.green).accessibilityLabel("Logged") }
                        }
                        .contentShape(Rectangle())   // the whole row takes the tap, not only the name
                    }
                    .buttonStyle(.plain)
                    // One tap, one meal: a second helping is logged after coming back to this screen.
                    .disabled(sent.contains(meal.key))
                }
            } footer: {
                Text(storeSave == nil ? "Tap what you ate today. It waits in Kel Engage for you to confirm."
                     : "Tap what you ate today to log it, with the numbers you usually log for it.")
            }
        }
        .navigationTitle("Recent Meals")
    }
}

extension View {
    /// Cancel and a confirm button that runs the action, then closes the sheet.
    func sheetButtons(confirm: String, isDisabled: Bool, action: @escaping () -> Void) -> some View {
        modifier(SheetButtons(confirm: confirm, isDisabled: isDisabled, action: action))
    }
}

private struct SheetButtons: ViewModifier {
    let confirm: String
    let isDisabled: Bool
    let action: () -> Void
    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        content
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(confirm) { action(); dismiss() }.disabled(isDisabled)
                }
            }
    }
}

/// The day a meal goes on, today or earlier, as Engage web's Log Meal lets Kel pick (a meal he forgot yesterday).
struct LogDayRow: View {
    @Binding var day: Date

    var body: some View {
        Section {
            DatePicker("Day", selection: $day, in: ...Date.now, displayedComponents: .date)
        } footer: {
            if !Calendar.current.isDateInToday(day) { Text("This meal goes on \(day.formatted(.dateTime.weekday(.wide).month().day())).") }
        }
    }
}
