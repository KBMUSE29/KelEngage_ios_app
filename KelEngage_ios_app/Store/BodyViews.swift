import Charts
import SwiftUI

// Body (IPHONE_PLAN §10, orders 2 and 4): Logger's day, Trends, Training and Recipes, from the shared store, worked out
// by Engage web's own rules (derive-body.js). Read only: meals, weigh-ins and training still log through Today's Logger
// (the inbox), so nothing that works today changes.

// MARK: - What the rules return

struct DayLog: Decodable {
    struct Bar: Decodable, Identifiable {
        let name: String, unit: String, consumed: Double, target: Double, remaining: Double, percent: Double, exceeded: Bool
        var id: String { name }
    }
    struct Shares: Decodable { let protein: Int, carbs: Int, fat: Int }
    struct Meal: Decodable, Identifiable {
        let id: String, name: String, time: String, calories: Double, protein: Double, carbs: Double, fat: Double
        let recipe_id: String?
        var items: [StoreCopy.Save.MealItem]? = nil
    }
    struct Part: Decodable, Identifiable {
        let name: String, meals: [Meal], calories: Double, protein: Double
        var id: String { name }
    }
    struct Exercise: Decodable, Identifiable {
        let id: String, name: String, minutes: Double, calories: Double, source: String
        var note: String? = nil, distance: Double? = nil, takes_distance: Bool? = nil
    }
    struct Weight: Decodable, Identifiable { let id: String, text: String; var value: Double? = nil, note: String? = nil }

    let day: String, label: String, is_today: Bool, has_targets: Bool
    let progress: [Bar]?
    let shares: Shares?
    let food: [Part]
    let food_count: Int
    let exercise: [Exercise]
    let weights: [Weight]
    let exercise_minutes: Double, exercise_calories: Double
    var weight_unit: String? = nil, distance_unit: String? = nil
}

struct TrendsData: Decodable {
    struct WeightPoint: Decodable, Identifiable { let date: String, value: Double, trend: Double; var id: String { date } }
    struct CaloriePoint: Decodable, Identifiable { let date: String, value: Double, burned: Double; var id: String { date } }
    struct Point: Decodable, Identifiable { let date: String, value: Double; var id: String { date } }
    let range: Int, start: String, unit: String
    let weight: [WeightPoint]
    let goal: Double?
    let weight_summary: String, weight_month: String
    let calories: [CaloriePoint]
    let protein: [Point]
    let calorie_target: Double?, protein_target: Double?
    let average_calories: Double?
    let logged_days: Int
}

struct TrainingWeek: Decodable {
    struct Item: Decodable, Identifiable { let id: String, activity: String, detail: String, note: String, done: Bool; var skipped: Bool? = nil }
    struct Day: Decodable, Identifiable { let day: String, label: String, is_today: Bool, past: Bool, items: [Item]; var id: String { day } }
    struct Earlier: Decodable, Identifiable { let start: String, done: Int, total: Int; var id: String { start } }
    let has_plan: Bool
    let goals: [String]
    let schedule: String
    let days: [Day]
    let done: Int, total: Int
    let earlier: [Earlier]
}

struct RecipeList: Decodable {
    struct Recipe: Decodable, Identifiable {
        let id: String, name: String, tags: [String], calories: Double, protein: Double
        let servings: Double?
        let logged: Int
        let text: String
    }
    let tags: [String]
    let recipes: [Recipe]
}

struct RecipePage: Decodable {
    struct Macros: Decodable { let calories: Double, protein: Double, carbs: Double, fat: Double }
    struct Scaled: Decodable { let k: Double, lines: [String] }
    let id: String, name: String
    let servings: Double?
    let tags: [String]
    let notes: String, source: String
    let per_serving: Macros
    let ingredients: [String], steps: [String], items: [String]
    let suggested: Double, suggested_label: String, aim: Double, logged: Int
    let scaled: [Scaled]
}

enum Num {
    static func whole(_ v: Double) -> String { v.formatted(.number.precision(.fractionLength(0))) }
    static func one(_ v: Double) -> String { v.formatted(.number.precision(.fractionLength(0...1))) }
    static func date(_ day: String) -> Date { Days.date(day) ?? .now }
    /// The last n days up to the end of today, so a chart with one point still spans its range.
    static func lastDays(_ n: Int) -> ClosedRange<Date> {
        let today = Calendar.current.startOfDay(for: .now)
        let start = Calendar.current.date(byAdding: .day, value: -(n - 1), to: today) ?? today
        return start...(Calendar.current.date(byAdding: .day, value: 1, to: today) ?? today)
    }
}

// MARK: - Logger's day

struct DayLogView: View {
    @State private var day = ISO8601.localDay()

    var body: some View {
        DayLogPage(day: day, move: move)
            .id(day)
            .navigationTitle("Logger")
            .navigationBarTitleDisplayMode(.inline)
    }

    private func move(_ by: Int) {
        let today = ISO8601.localDay()
        guard let d = Days.date(day), let next = Calendar.current.date(byAdding: .day, value: by, to: d) else { return }
        let text = ISO8601.localDay(next)
        day = text > today ? today : text
    }
}

private struct DayLogPage: View {
    @Environment(\.storeSave) private var save
    @State private var model: DerivedModel<DayLog>
    @State private var editing: DayLog.Meal?
    @State private var editingWeight: DayLog.Weight?
    @State private var editingExercise: DayLog.Exercise?
    @AppStorage("loggerTab") private var tab = "food"
    let move: (Int) -> Void

    init(day: String, move: @escaping (Int) -> Void) {
        _model = State(initialValue: DerivedModel<DayLog>("day", arg: day))
        self.move = move
    }

    var body: some View {
        StoreGate(model: model) { log in
            List {
                Section {
                    HStack {
                        Button("Previous Day", systemImage: "chevron.left") { move(-1) }.labelStyle(.iconOnly)
                        Spacer()
                        Text(log.is_today ? "Today · \(DayText.short(log.day) ?? log.day)" : DayText.short(log.day) ?? log.day).font(.headline)
                        Spacer()
                        Button("Next Day", systemImage: "chevron.right") { move(1) }.labelStyle(.iconOnly).disabled(log.is_today)
                    }
                    .buttonStyle(.borderless)
                }
                if let bars = log.progress {
                    Section("Against Your Targets") {
                        ForEach(bars) { MacroBar(bar: $0) }
                        if let s = log.shares {
                            Text("Protein \(s.protein)% · Carbs \(s.carbs)% · Fat \(s.fat)%").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                } else if !log.has_targets {
                    Section { Text("Set your daily targets in Kel Engage to see the day against them.").foregroundStyle(.secondary) }
                }
                if !log.weights.isEmpty {
                    Section("Weigh-in") {
                        ForEach(log.weights) { w in
                            LabeledContent("Weight", value: w.text)
                                .editTap(save != nil) { editingWeight = w }
                                .deleteSwipe(w.id)
                        }
                    }
                }
                Section {
                    Picker("Logged", selection: $tab) {
                        Text("Food · \(log.food_count)").tag("food")
                        Text("Exercise · \(log.exercise.count)").tag("exercise")
                    }
                    .pickerStyle(.segmented)
                }
                if tab == "exercise" {
                    exercise(log)
                } else {
                    food(log)
                }
                Section {} footer: {
                    Text(save == nil ? "Log meals, weigh-ins and training from Today."
                         : "Tap an entry to change it; swipe left to delete.")
                }
                StoreFooter(saves: false)
            }
            .sheet(item: $editing) { meal in MealEditSheet(meal: meal) }
            .sheet(item: $editingWeight) { w in WeightEditSheet(weight: w, unit: log.weight_unit ?? "lb") }
            .sheet(item: $editingExercise) { e in ExerciseEditSheet(exercise: e, day: log.day, distanceUnit: log.distance_unit ?? "mi") }
        }
    }

    @ViewBuilder private func food(_ log: DayLog) -> some View {
        if log.food.isEmpty {
            Section { Text(log.is_today ? "No food logged today yet." : "No food logged this day.").foregroundStyle(.secondary) }
        }
        ForEach(log.food) { part in
            Section {
                ForEach(part.meals) { meal in
                    mealRow(meal)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .onTapGesture { if save != nil { editing = meal } }
                        .accessibilityAddTraits(save != nil ? .isButton : [])
                        .accessibilityHint(save != nil ? "Change this meal" : "")
                        .deleteSwipe(meal.id)
                }
            } header: {
                HStack {
                    Text(part.name)
                    Spacer()
                    Text("\(Num.whole(part.calories)) cal · \(Num.whole(part.protein)) g protein").monospacedDigit()
                }
            }
        }
    }

    private func mealRow(_ meal: DayLog.Meal) -> some View {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(meal.name)
                            if let id = meal.recipe_id {
                                Spacer()
                                NavigationLink("Recipe") { RecipeView(id: id) }.font(.caption).fixedSize()
                            }
                        }
                        Text([meal.time, "\(Num.whole(meal.calories)) cal", "P \(Num.whole(meal.protein))", "C \(Num.whole(meal.carbs))", "F \(Num.whole(meal.fat))"]
                            .filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
    }

    @ViewBuilder private func exercise(_ log: DayLog) -> some View {
        if log.exercise.isEmpty {
            Section { Text(log.is_today ? "No exercise logged today yet." : "No exercise logged this day.").foregroundStyle(.secondary) }
        } else {
            Section {
                ForEach(log.exercise) { e in
                    LabeledContent(e.name, value: "\(Num.whole(e.minutes)) min · \(Num.whole(e.calories)) cal")
                        .editTap(save != nil) { editingExercise = e }
                        .deleteSwipe(e.id)
                }
            } header: {
                Text("\(Num.whole(log.exercise_minutes)) min · \(Num.whole(log.exercise_calories)) cal").monospacedDigit()
            }
        }
    }
}

extension View {
    /// A Logger row that opens its edit sheet when saving is on: the whole row takes the tap.
    func editTap(_ on: Bool, _ action: @escaping () -> Void) -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { if on { action() } }
            .accessibilityAddTraits(on ? .isButton : [])
    }
    /// Swipe left to delete a Logger entry (marked deleted, as Engage web does), with Undo in the note.
    func deleteSwipe(_ id: String) -> some View { modifier(DeleteSwipe(id: id)) }
}

private struct DeleteSwipe: ViewModifier {
    @Environment(\.storeSave) private var save
    let id: String
    func body(content: Content) -> some View {
        if let save {
            content.swipeActions(edge: .trailing) {
                Button("Delete", systemImage: "trash", role: .destructive) { save.run(.deleteEntry(id), undo: .restoreEntry(id)) }
            }
        } else {
            content
        }
    }
}

/// Changes a meal as Engage web's meal edit does: its name and totals, and when it has items, each item's amount (a
/// number at the start scales it), removing one or adding one, with the totals moving by the change.
struct MealEditSheet: View {
    @Environment(StoreCopy.self) private var copy
    @Environment(\.storeSave) private var save
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    /// Calories, protein, carbs, fat as typed; read when Save is tapped, so the keyboard needn't be closed first.
    @State private var numbers: [String]
    @State private var items: [StoreCopy.Save.MealItem]
    @State private var asRecipe = false
    @State private var problem: String?
    let meal: DayLog.Meal
    private static let fields = [("Calories", "cal"), ("Protein", "g"), ("Carbs", "g"), ("Fat", "g")]
    private var hasItems: Bool { !(meal.items ?? []).isEmpty }

    init(meal: DayLog.Meal) {
        self.meal = meal
        _name = State(initialValue: meal.name)
        _numbers = State(initialValue: [meal.calories, meal.protein, meal.carbs, meal.fat].map { Typed.text($0) })
        _items = State(initialValue: meal.items ?? [])
    }

    private var values: [Double]? {
        let v = numbers.map { Typed.number($0) ?? -1 }
        return v.allSatisfy { $0 >= 0 } ? v : nil
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $name)
                if hasItems { MealItemsEditor(items: $items, numbers: $numbers, problem: $problem) }
                Section {
                    ForEach(Self.fields.indices, id: \.self) { i in NumberRow(Self.fields[i].0, text: $numbers[i], unit: Self.fields[i].1) }
                } header: {
                    Text("Totals")
                } footer: {
                    Text(values == nil ? "Each number has to be 0 or more."
                         : hasItems ? "Totals move with the items; a total you type keeps your change." : "Changing the numbers replaces the meal's items with one line for the whole meal.")
                }
                if hasItems && !items.isEmpty {
                    Toggle(isOn: $asRecipe) {
                        Text("Also Save as a Recipe")
                        Text("Under its name in Recipes, to log again with amounts you can change.")
                    }
                }
                if let problem { Section { Text(problem).foregroundStyle(.red) } }
            }
            .navigationTitle("Change Meal")
            .keyboardDoneButton()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { submit() }
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || values == nil || save == nil)
                }
            }
        }
        .presentationDetents([.large])
    }

    private func submit() {
        guard let save, let v = values else { return }
        let request = StoreCopy.Save.editMeal(meal.id, .init(description: name.trimmingCharacters(in: .whitespacesAndNewlines),
                                                             calories: v[0], protein: v[1], carbs: v[2], fat: v[3],
                                                             items: hasItems ? items : nil, as_recipe: asRecipe))
        if case .problem(let message) = copy.check(request) { problem = message; return }
        save.run(request)
        dismiss()
    }
}

/// A meal's items, as Engage web's items editor: tap one to change its amount (a number at the start scales it), swipe to
/// remove it, or add one; `numbers` (calories, protein, carbs, fat as typed) move by the change (KEPhone.mealItems).
struct MealItemsEditor: View {
    @Environment(StoreCopy.self) private var copy
    @Binding var items: [StoreCopy.Save.MealItem]
    @Binding var numbers: [String]
    @Binding var problem: String?
    var title = "What's in It"
    @State private var amountOf: Int?
    @State private var amount = ""
    @State private var adding = false
    @State private var newItem = ["", "", "", "", "", ""]

    var body: some View {
        itemsSection
            .alert("Amount of \(amountOf.map { items.indices.contains($0) ? items[$0].name : "" } ?? "")",
                   isPresented: Binding(get: { amountOf != nil }, set: { if !$0 { amountOf = nil } })) {
                TextField("Amount", text: $amount)
                Button("Cancel", role: .cancel) { amountOf = nil }
                Button("Done") { if let i = amountOf { change(["op": "amount", "i": i, "quantity": amount]) }; amountOf = nil }
            } message: {
                Text("A number at the start scales this item's calories and macros.")
            }
    }

    @ViewBuilder private var itemsSection: some View {
        Section {
            let total = items.reduce(0.0) { $0 + max(0, $1.calories ?? 0) }
            ForEach(items.indices, id: \.self) { i in
                let it = items[i]
                Button {
                    amount = it.quantity
                    amountOf = i
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(it.name).foregroundStyle(.primary)
                            Text(it.quantity.isEmpty ? "Add amount" : it.quantity).font(.caption).foregroundStyle(Color.accentColor)
                        }
                        Spacer()
                        if let cal = it.calories {
                            Text("\(Num.whole(cal)) cal" + (items.count > 1 && total > 0 ? " · \(Int((max(0, cal) * 100 / total).rounded()))%" : ""))
                                .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Changes the amount")
                .swipeActions {
                    Button("Remove", systemImage: "trash", role: .destructive) { change(["op": "remove", "i": i]) }
                }
            }
            if adding {
                TextField("Item", text: $newItem[0])
                TextField("Amount (1 cup)", text: $newItem[1])
                NumberRow("Calories", text: $newItem[2], unit: "cal")
                NumberRow("Protein", text: $newItem[3], unit: "g")
                NumberRow("Carbs", text: $newItem[4], unit: "g")
                NumberRow("Fat", text: $newItem[5], unit: "g")
                HStack {
                    Button("Cancel") { adding = false }
                    Spacer()
                    Button("Add Item") { addItem() }.bold().disabled(newItem[0].trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .buttonStyle(.borderless)
            } else {
                Button("Add Item", systemImage: "plus") { newItem = ["", "", "", "", "", ""]; adding = true }
            }
        } header: {
            Text(title)
        } footer: {
            Text("Tap an item to change its amount; swipe left to remove it.")
        }
    }

    private struct Changed: Decodable {
        struct Totals: Decodable { let calories: Double, protein: Double, carbs: Double, fat: Double }
        let items: [StoreCopy.Save.MealItem]
        let totals: Totals
    }

    private func change(_ arg: [String: Any]) {
        var a = arg
        a["items"] = items.map { i -> [String: Any] in
            var o: [String: Any] = ["name": i.name, "quantity": i.quantity]
            if let v = i.calories { o["calories"] = v }
            if let v = i.p { o["p"] = v }
            if let v = i.c { o["c"] = v }
            if let v = i.f { o["f"] = v }
            if let v = i.foodId { o["foodId"] = v }
            return o
        }
        let t = numbers.map { Typed.number($0) ?? 0 }
        a["totals"] = ["calories": t[0], "protein": t[1], "carbs": t[2], "fat": t[3]]
        guard let data = try? JSONSerialization.data(withJSONObject: a) else { return }
        do {
            let r = try Rules.shared.derive("mealItems", state: copy.state(), revision: copy.revision, today: ISO8601.localDay(),
                                            arg: String(decoding: data, as: UTF8.self), as: Changed.self)
            items = r.items
            numbers = [Typed.text(r.totals.calories, digits: 0), Typed.text(r.totals.protein), Typed.text(r.totals.carbs), Typed.text(r.totals.fat)]
            problem = nil
        } catch {
            problem = (error as? Rules.RulesError)?.message ?? error.localizedDescription
        }
    }

    private func addItem() {
        var item: [String: Any] = ["name": newItem[0], "quantity": newItem[1]]
        for (k, i) in [("calories", 2), ("p", 3), ("c", 4), ("f", 5)] { if let v = Typed.number(newItem[i]) { item[k] = v } }
        change(["op": "add", "item": item])
        adding = false
    }

}

struct MacroBar: View {
    let bar: DayLog.Bar

    var body: some View {
        let unit = bar.unit.isEmpty ? "" : " \(bar.unit)"
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(bar.name)
                Spacer()
                Text("\(Num.whole(bar.consumed)) / \(Num.whole(bar.target))\(unit)").monospacedDigit().foregroundStyle(.secondary)
            }
            ProgressView(value: min(max(bar.percent, 0), 100), total: 100).tint(bar.exceeded ? .orange : .green)
            Text(bar.exceeded ? "\(Num.whole(bar.consumed - bar.target))\(unit) over" : "\(Num.whole(bar.remaining))\(unit) left")
                .font(.caption).foregroundStyle(bar.exceeded ? .orange : .secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Trends

struct TrendsView: View {
    @AppStorage("trendsRange") private var range = 30

    var body: some View {
        TrendsPage(range: range, pick: $range)
            .id(range)
            .navigationTitle("Trends")
    }
}

private struct TrendsPage: View {
    @State private var model: DerivedModel<TrendsData>
    @Binding var pick: Int

    init(range: Int, pick: Binding<Int>) {
        _model = State(initialValue: DerivedModel<TrendsData>("trends", arg: String(range)))
        _pick = pick
    }

    var body: some View {
        StoreGate(model: model) { t in
            List {
                Section {
                    Picker("Range", selection: $pick) {
                        Text("30 Days").tag(30)
                        Text("90 Days").tag(90)
                    }
                    .pickerStyle(.segmented)
                }
                Section {
                    if t.weight.isEmpty {
                        Text("No weigh-ins in these \(t.range) days.").foregroundStyle(.secondary)
                    } else {
                        if !t.weight_month.isEmpty { Text(t.weight_month).font(.headline) }
                        Text(t.weight_summary).font(.subheadline).foregroundStyle(.secondary)
                        Chart {
                            ForEach(t.weight) { p in
                                PointMark(x: .value("Day", Num.date(p.date)), y: .value(t.unit, p.value))
                                    .foregroundStyle(.secondary).symbolSize(20)
                                LineMark(x: .value("Day", Num.date(p.date)), y: .value("Trend", p.trend))
                                    .interpolationMethod(.monotone)
                            }
                            if let goal = t.goal {
                                RuleMark(y: .value("Goal", goal))
                                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4])).foregroundStyle(.green)
                                    .annotation(position: .top, alignment: .trailing) { Text("Goal \(Num.one(goal)) \(t.unit)").font(.caption2) }
                            }
                        }
                        .chartYScale(domain: .automatic(includesZero: false))
                        .chartXScale(domain: Num.lastDays(t.range))
                        .frame(height: 200)
                        .accessibilityLabel("Weight over the last \(t.range) days, with the 7-entry trend")
                    }
                } header: { Text("Weight") }
                Section {
                    if t.calories.isEmpty {
                        Text("No meals logged in these \(t.range) days.").foregroundStyle(.secondary)
                    } else {
                        if let avg = t.average_calories {
                            Text("Average \(Num.whole(avg)) cal over \(t.logged_days) logged days").font(.subheadline).foregroundStyle(.secondary)
                        }
                        Chart {
                            ForEach(t.calories) { p in
                                BarMark(x: .value("Day", Num.date(p.date), unit: .day), y: .value("Calories", p.value))
                                    .foregroundStyle(over(p, t) ? Color.orange : Color.accentColor)
                            }
                            if let target = t.calorie_target {
                                RuleMark(y: .value("Target", target))
                                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                                    .annotation(position: .top, alignment: .trailing) { Text("Target \(Num.whole(target))").font(.caption2) }
                            }
                        }
                        .frame(height: 200)
                        Text("A bar is orange when the day went over its target plus that day's exercise.").font(.caption).foregroundStyle(.secondary)
                    }
                } header: { Text("Calories") }
                if !t.protein.isEmpty {
                    Section("Protein") {
                        Chart {
                            ForEach(t.protein) { p in BarMark(x: .value("Day", Num.date(p.date), unit: .day), y: .value("Protein", p.value)) }
                            if let target = t.protein_target {
                                RuleMark(y: .value("Target", target)).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                            }
                        }
                        .frame(height: 160)
                    }
                }
                StoreFooter(saves: false)
            }
        }
    }

    private func over(_ p: TrendsData.CaloriePoint, _ t: TrendsData) -> Bool {
        guard let target = t.calorie_target else { return false }
        return p.value > target + p.burned
    }
}

// MARK: - Training

struct TrainingView: View {
    @State private var model = DerivedModel<TrainingWeek>("training")

    var body: some View {
        StoreGate(model: model) { w in
            List {
                if !w.goals.isEmpty || !w.schedule.isEmpty {
                    Section("Goals") {
                        ForEach(w.goals, id: \.self) { Text($0) }
                        if !w.schedule.isEmpty { Text(w.schedule).foregroundStyle(.secondary) }
                    }
                }
                if w.days.isEmpty {
                    Section {
                        Text(w.has_plan ? "No plan for this week yet. Plan the week in Kel Engage." : "No training plan yet. Set one up in Kel Engage › Body › Training.")
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Section { LabeledContent("This week", value: "\(w.done) of \(w.total) done") }
                    ForEach(w.days) { day in
                        Section {
                            if day.items.isEmpty {
                                Text("Rest day").foregroundStyle(.secondary)
                            }
                            ForEach(day.items) { item in
                                HStack(alignment: .firstTextBaseline) {
                                    Image(systemName: item.done ? "checkmark.circle.fill" : item.skipped == true ? "forward.circle" : "circle")
                                        .foregroundStyle(item.done ? Color.green : item.skipped == true ? Color.secondary : day.past ? Color.orange : Color.secondary)
                                        .accessibilityLabel(item.done ? "Done" : item.skipped == true ? "Skipped" : day.past ? "Missed" : "Not done yet")
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.activity).strikethrough(item.done).foregroundStyle(item.done ? .secondary : .primary)
                                        let detail = [item.detail, item.note, item.skipped == true ? "Skipped" : ""].filter { !$0.isEmpty }.joined(separator: " · ")
                                        if !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(.secondary) }
                                    }
                                }
                            }
                        } header: {
                            Text(day.is_today ? "Today · \(DayText.short(day.day) ?? day.day)" : DayText.short(day.day) ?? day.day).foregroundStyle(day.is_today ? Color.accentColor : .secondary)
                        }
                    }
                }
                if !w.earlier.isEmpty {
                    Section("Earlier Weeks") {
                        ForEach(w.earlier) { e in
                            LabeledContent("Week of \(DayText.short(e.start) ?? e.start)", value: "\(e.done) of \(e.total) done")
                        }
                    }
                }
                Section {} footer: {
                    Text("Mark training done from Today's Training. Plans are general guidance, not medical advice. If something hurts, ease off and ask a professional.")
                }
                StoreFooter(saves: false)
            }
        }
        .navigationTitle("Training")
    }
}

// MARK: - Recipes

struct RecipesView: View {
    @AppStorage("recipesSort") private var sort = "logged"

    var body: some View {
        RecipesPage(sort: sort, pick: $sort).id(sort).navigationTitle("Recipes")
    }
}

private struct RecipesPage: View {
    @State private var model: DerivedModel<RecipeList>
    @State private var query = ""
    @State private var tag: String?
    @Binding var pick: String

    init(sort: String, pick: Binding<String>) {
        _model = State(initialValue: DerivedModel<RecipeList>("recipes", arg: sort == "az" ? "az" : nil))
        _pick = pick
    }

    var body: some View {
        StoreGate(model: model) { list in
            let words = query.lowercased().split(separator: " ").map(String.init)
            let shown = list.recipes.filter { r in
                (tag.map { t in r.tags.contains { $0.caseInsensitiveCompare(t) == .orderedSame } } ?? true) && words.allSatisfy { r.text.contains($0) }
            }
            List {
                Section {
                    Picker("Sort", selection: $pick) {
                        Text("Most Logged").tag("logged")
                        Text("A to Z").tag("az")
                    }
                    .pickerStyle(.segmented)
                    if !list.tags.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack {
                                ForEach(list.tags, id: \.self) { t in
                                    Button(t) { tag = tag == t ? nil : t }
                                        .buttonStyle(.bordered).tint(tag == t ? .accentColor : .secondary)
                                }
                            }
                        }
                    }
                }
                Section {
                    if shown.isEmpty {
                        Text(list.recipes.isEmpty ? "No recipes yet. Add them in Kel Engage › Body › Recipes." : "No recipes match.").foregroundStyle(.secondary)
                    }
                    ForEach(shown) { r in
                        NavigationLink { RecipeView(id: r.id) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(r.name)
                                Text(["\(Num.whole(r.calories)) cal · \(Num.whole(r.protein)) g protein a serving",
                                      r.logged > 0 ? "logged \(r.logged)×" : nil].compactMap { $0 }.joined(separator: " · "))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                StoreFooter(saves: false)
            }
            .searchable(text: $query, prompt: "Search recipes")
        }
    }
}

struct RecipeView: View {
    @State private var model: DerivedModel<RecipePage?>
    @State private var scale = 1.0

    init(id: String) { _model = State(initialValue: DerivedModel<RecipePage?>("recipe", arg: id)) }

    var body: some View {
        StoreGate(model: model) { page in
            if let r = page {
                List {
                    Section {
                        LabeledContent("A serving", value: "\(Num.whole(r.per_serving.calories)) cal")
                        Text("P \(Num.whole(r.per_serving.protein)) g · C \(Num.whole(r.per_serving.carbs)) g · F \(Num.whole(r.per_serving.fat)) g")
                            .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                        if let s = r.servings { LabeledContent("Makes", value: Num.one(s) == "1" ? "1 serving" : "\(Num.one(s)) servings") }
                        LabeledContent("For a meal now", value: r.suggested_label)
                        if !r.tags.isEmpty { Text(r.tags.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary) }
                    }
                    if !r.ingredients.isEmpty {
                        Section {
                            let lines = r.scaled.first { $0.k == scale }?.lines ?? r.ingredients
                            ForEach(Array(lines.enumerated()), id: \.offset) { Text($0.element) }
                        } header: {
                            HStack {
                                Text("Ingredients")
                                Spacer()
                                Picker("Scale", selection: $scale) {
                                    ForEach(r.scaled.map(\.k), id: \.self) { Text("× \(Num.one($0))").tag($0) }
                                }
                                .pickerStyle(.menu)
                                .textCase(nil)
                            }
                        }
                    } else if !r.items.isEmpty {
                        Section("Items") { ForEach(Array(r.items.enumerated()), id: \.offset) { Text($0.element) } }
                    }
                    if !r.steps.isEmpty {
                        Section("Steps") {
                            ForEach(Array(r.steps.enumerated()), id: \.offset) { i, step in
                                HStack(alignment: .firstTextBaseline) {
                                    Text("\(i + 1)").monospacedDigit().foregroundStyle(.secondary)
                                    Text(step)
                                }
                            }
                        }
                    }
                    if !r.notes.isEmpty { Section("Notes") { Text(r.notes) } }
                    Section {} footer: { Text("Log a portion in Kel Engage › Recipes, or as a meal from Today.") }
                }
                .navigationTitle(r.name)
            } else {
                ContentUnavailableView("Recipe Not Found", systemImage: "book.closed", description: Text("It may have been removed in Kel Engage."))
            }
        }
    }
}
