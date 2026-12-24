import SwiftUI

/// A meal in Kel's words (typed or dictated). Kel Engage estimates its calories; nothing is logged until he saves it there.
struct MealNoteSheet: View {
    let log: (Change) -> Void
    @State private var text = ""
    @FocusState private var isFocused: Bool

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("What did you eat?", text: $text, axis: .vertical)
                        .lineLimit(3...8)
                        .focused($isFocused)
                } footer: {
                    Text("Tap the microphone on the keyboard to dictate. In Kel Engage, tap Estimate on this meal to work out its calories.")
                }
            }
            .navigationTitle("Log Meal")
            .sheetButtons(confirm: "Send", isDisabled: trimmed.isEmpty) {
                log(.mealNote(text: String(trimmed.prefix(500)), date: ISO8601.localDay()))
            }
            .onAppear { isFocused = true }
        }
        .presentationDetents([.medium, .large])
    }
}

struct WeighInSheet: View {
    let health: Snapshot.Health?
    let log: (Change) -> Void
    /// Set after the switch: the weigh-in is saved straight to Kel Engage, with nothing to confirm there.
    @Environment(\.storeSave) private var storeSave
    @State private var value: Double?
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
            }
            .navigationTitle("Weigh In")
            .sheetButtons(confirm: storeSave == nil ? "Send" : "Save", isDisabled: !isPlausible) {
                if let value { log(.weight(value: (value * 10).rounded() / 10, unit: unit, date: ISO8601.localDay())) }
            }
            .onAppear { isFocused = true }
        }
        .presentationDetents([.medium])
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

    var body: some View {
        List {
            Section {
                ForEach(meals) { meal in
                    Button {
                        log(.recentMeal(key: meal.key, name: meal.name, calories: meal.calories, date: ISO8601.localDay()))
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
