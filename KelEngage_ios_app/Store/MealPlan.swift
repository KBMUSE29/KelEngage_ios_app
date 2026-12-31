import SwiftUI

// The meal plan (Kel, 2026-12-26): what's for dinner for the next seven days from Kel's recipes, Kel's own calories against
// the day's target, one tap to log a meal, and Claude to suggest a week. Worked out by derive-meals.js.

/// What `KEPhone.mealPlan` returns.
struct MealPlan: Decodable {
    struct Meal: Decodable, Identifiable {
        let id: String, date: String, name: String, recipe_id: String?, calories: Double?, protein: Double?
        /// Servings to cook for everyone, and how many of them Kel eats.
        let make: Double, eat: Double, logged: Bool, shopped: Bool
    }
    struct Day: Decodable, Identifiable { let day: String, meals: [Meal], calories: Double; var id: String { day } }
    let target: Double?, days: [Day], earlier: [Meal], later: [Meal], to_shop: Int, groceries: Int
}

/// What `KEPhone.mealsPreview` returns; it goes back as it is when Kel saves.
struct DinnerDraft: Codable, Identifiable, Equatable {
    let day: String, name: String, recipe_id: String?, form: RecipeForm?, calories: Double, protein: Double, ingredients: [String], steps: [String]
    var id: String { day }
}

extension StoreCopy.Save {
    static func planMeal(date: String, recipe: String?, name: String, make: Double, eat: Double) -> Self {
        .change(.init(kind: "meal_plan_add", id: StoreCopy.newID("pm"), data: .object(["date": .string(date), "recipe_id": recipe.map(JSONValue.string) ?? .null, "name": .string(name), "make": .number(make), "eat": .number(eat)]), canWait: true, label: "Planned: \(name)"))
    }
    static func plannedMeal(_ id: String, date: String, make: Double, eat: Double) -> Self {
        .change(.init(kind: "meal_plan_edit", id: id, data: .object(["date": .string(date), "make": .number(make), "eat": .number(eat)])))
    }
    static func plannedMealRemove(_ id: String) -> Self { .change(.init(kind: "meal_plan_remove", id: id)) }
    static func plannedMealLog(_ id: String) -> Self { .change(.init(kind: "meal_plan_log", id: id, newID: UUID().uuidString.lowercased())) }
    static func dinners(_ drafts: [DinnerDraft], make: Double, id: String) -> Self {
        .change(.init(kind: "meal_plan_draft", id: id, data: .object(["meals": JSONValue.from(drafts) ?? .array([]), "make": .number(make), "eat": .number(1)])))
    }
}

/// How many people a family dinner is for; kept on this iPhone.
enum Family { static let key = "familySize", usual = 4 }

struct MealPlanView: View {
    @State private var model = DerivedModel<MealPlan>("mealPlan")
    var body: some View { StoreGate(model: model) { MealPlanPage(plan: $0) }.navigationTitle("Meal Plan").appPage() }
}

private struct MealPlanPage: View {
    @Environment(\.storeSave) private var save
    let plan: MealPlan
    private struct Place: Identifiable { let day: String; var id: String { day } }
    @State private var adding: Place?
    @State private var editing: MealPlan.Meal?
    @State private var asking = false
    @State private var shopping = false
    /// What comes after the page that's closing: the review after new dinners, the list after the review.
    @State private var reviewNext = false
    @State private var listNext = false
    @State private var showsList = false
    @State private var opensList = false

    var body: some View {
        List {
            if !plan.earlier.isEmpty { Section("Still to Log") { ForEach(plan.earlier) { row($0, showsDay: true) } } }
            ForEach(plan.days) { day in
                Section {
                    ForEach(day.meals) { row($0) }
                    if save != nil { Button("Add a Meal", systemImage: "plus") { adding = Place(day: day.day) }.font(.callout).accessibilityLabel("Add a meal on \(DayText.short(day.day) ?? day.day)") }
                } header: {
                    HStack {
                        Text(day.day == ISO8601.localDay() ? "Today" : DayText.short(day.day) ?? day.day)
                        if day.calories > 0 { Spacer(); Text("\(Num.whole(day.calories))\(plan.target.map { " of \(Num.whole($0))" } ?? "") cal").monospacedDigit() }
                    }
                }
            }
            if !plan.later.isEmpty { Section("Later") { ForEach(plan.later) { row($0, showsDay: true) } } }
            if save != nil {
                Section("Plan and Shop") {
                    Button("Plan Dinners with Claude", systemImage: "sparkles") { asking = true }
                    if plan.to_shop > 0 { Button("Shop for \(plan.to_shop == 1 ? "1 Meal" : "\(plan.to_shop) Meals")", systemImage: "cart.badge.plus") { shopping = true } }
                }
            }
            Section {} footer: { Text("Calories are for what you'll eat, not the whole family. A planned meal isn't counted until you log it.") }
        }
        .listSectionSpacing(.compact)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Grocery List", systemImage: "cart") { opensList = true }.accessibilityValue(plan.groceries > 0 ? "\(plan.groceries) to get" : "") } }
        .navigationDestination(isPresented: $opensList) { GroceriesView() }
        .sheet(item: $adding) { AddPlannedMealSheet(day: $0.day) }
        .sheet(item: $editing) { EditPlannedMealSheet(meal: $0) }
        .sheet(isPresented: $asking, onDismiss: { if reviewNext { reviewNext = false; shopping = true } }) { PlanDinnersSheet(plan: plan) { reviewNext = true } }
        .sheet(isPresented: $shopping, onDismiss: { if listNext { listNext = false; showsList = true } }) { AddToGroceriesSheet { listNext = true } }
        .navigationDestination(isPresented: $showsList) { GroceriesView(goesToKroger: true) }
    }

    private func row(_ meal: MealPlan.Meal, showsDay: Bool = false) -> some View {
        HStack {
            Button { editing = meal } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(meal.name).foregroundStyle(.primary)
                    Text([showsDay ? DayText.short(meal.date) : nil, meal.calories.map { "\(Num.whole($0 * meal.eat)) cal" }, "makes \(Num.one(meal.make))", meal.shopped ? "on the grocery list" : nil].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
            }
            .buttonStyle(.plain).disabled(save == nil)
            if meal.logged {
                Label("Logged", systemImage: "checkmark").font(.caption).foregroundStyle(.green)
            } else if meal.recipe_id != nil, meal.date <= ISO8601.localDay(), let save {
                Button("Log") { save.run(.plannedMealLog(meal.id)) }.buttonStyle(.bordered).accessibilityLabel("Log \(meal.name)")
            }
        }
        .swipeActions { if let save { Button("Remove", role: .destructive) { save.run(.plannedMealRemove(meal.id)) } } }
    }
}

private struct ServingsRows: View {
    @Binding var make: Double
    @Binding var eat: Double
    var body: some View {
        Stepper(value: $make, in: 1...40, step: 1) { LabeledContent("Make", value: make == 1 ? "1 serving" : "\(Num.one(make)) servings") }
        Stepper(value: $eat, in: 0.5...10, step: 0.5) { LabeledContent("You Eat", value: eat == 1 ? "1 serving" : "\(Num.one(eat)) servings") }
    }
}

struct AddPlannedMealSheet: View {
    @Environment(StoreCopy.self) private var copy
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Family.key) private var family = Family.usual
    let day: String
    @State private var name = ""
    @State private var recipe: String?
    @State private var make = 0.0
    @State private var eat = 1.0
    @State private var problem: String?
    @State private var recipes = DerivedModel<RecipeList>("recipes")

    private var typed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                if let problem { Text(problem).foregroundStyle(.red) }
                Section { TextField("Search recipes, or type a meal", text: $name).onChange(of: name) { if name != picked { recipe = nil } } } footer: {
                    Text(recipe == nil ? "A meal that isn't one of your recipes, like leftovers, has no calories or ingredients." : "")
                }
                Section { ServingsRows(make: $make, eat: $eat) }
                Section("Recipes") {
                    let shown = (recipes.lists?.recipes ?? []).filter { recipe != nil || typed.isEmpty || $0.name.localizedCaseInsensitiveContains(typed) }
                    if shown.isEmpty { Text("No recipes match.").foregroundStyle(.secondary) }
                    ForEach(shown) { r in
                        PickRow(title: r.name, detail: "\(Num.whole(r.calories)) cal · \(Num.whole(r.protein)) g protein a serving", isOn: recipe == r.id) { recipe = r.id; name = r.name }
                    }
                }
            }
            .navigationTitle(DayText.short(day) ?? day).navigationBarTitleDisplayMode(.inline).keyboardDoneButton()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    SaveFormButton(title: "Add", problem: $problem) { .planMeal(date: day, recipe: recipe, name: typed, make: make, eat: eat) } done: { _ in dismiss() }.disabled(typed.isEmpty)
                }
            }
        }
        .onAppear { recipes.update(copy: copy); if make == 0 { make = Double(family) } }
    }
    private var picked: String? { recipes.lists?.recipes.first { $0.id == recipe }?.name }
}

private struct EditPlannedMealSheet: View {
    @Environment(\.dismiss) private var dismiss
    let meal: MealPlan.Meal
    @State private var day: Date
    @State private var make: Double
    @State private var eat: Double
    @State private var problem: String?

    init(meal: MealPlan.Meal) {
        self.meal = meal
        _day = State(initialValue: DayText.date(meal.date) ?? .now)
        _make = State(initialValue: meal.make)
        _eat = State(initialValue: meal.eat)
    }

    var body: some View {
        NavigationStack {
            Form {
                if let problem { Text(problem).foregroundStyle(.red) }
                Section { DatePicker("Day", selection: $day, displayedComponents: .date); ServingsRows(make: $make, eat: $eat) } footer: {
                    if meal.shopped { Text("Its ingredients are already on the grocery list, for the servings it had then. Change them there.") }
                }
                if let id = meal.recipe_id { Section { NavigationLink("Recipe") { RecipeView(id: id) } } }
                Section {
                    SaveFormButton(title: "Take Off the Plan", problem: $problem) { .plannedMealRemove(meal.id) } done: { _ in dismiss() }.foregroundStyle(.red)
                } footer: { if meal.shopped { Text("What's on the grocery list for it stays there.") } }
            }
            .navigationTitle(meal.name).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { SaveFormButton(problem: $problem) { .plannedMeal(meal.id, date: ISO8601.localDay(day), make: make, eat: eat) } done: { _ in dismiss() } }
            }
        }
    }
}

/// Claude suggests a dinner for each picked day, from Kel's recipes or new ones. Kel keeps the ones to save.
struct PlanDinnersSheet: View {
    @Environment(StoreCopy.self) private var copy
    @Environment(UploadStore.self) private var uploadStore
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Family.key) private var family = Family.usual
    let plan: MealPlan
    let saved: () -> Void
    @State private var days: Set<String> = []
    @State private var words = ""
    @State private var drafts: [DinnerDraft]?
    @State private var kept: Set<String> = []
    @State private var saveID = StoreCopy.newID("pm")
    @State private var problem: String?
    @State private var task: Task<Void, Never>?
    @State private var isAsking = false

    private struct Ask: Decodable { let aim: Double, recipes: [Known], planned: [String]; struct Known: Codable { let id: String, name: String } }
    private struct Body_: Encodable { let days: [String], people: Int, ask: String, aim: Double, recipes: [Ask.Known], planned: [String] }

    var body: some View {
        NavigationStack {
            Form {
                if let problem { Text(problem).foregroundStyle(.red) }
                if let drafts { review(drafts) } else { form }
            }
            .modifier(ThinkingOverlay(words: isAsking ? "Claude is planning dinners…" : nil))
            .navigationTitle(drafts == nil ? "Plan Dinners" : "Check the Dinners").navigationBarTitleDisplayMode(.inline).keyboardDoneButton()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { task?.cancel(); dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if let drafts {
                        SaveFormButton(problem: $problem) { .dinners(drafts.filter { kept.contains($0.id) }, make: Double(family), id: saveID) } done: { _ in saved(); dismiss() }.disabled(kept.isEmpty)
                    } else { Button("Plan") { ask() }.disabled(isAsking || days.isEmpty) }
                }
            }
        }
        .interactiveDismissDisabled(isAsking || drafts != nil)
        .onAppear { if days.isEmpty { days = Set(plan.days.filter(\.meals.isEmpty).map(\.day)) } }
    }

    @ViewBuilder private var form: some View {
        Section { Stepper(value: $family, in: 1...12) { LabeledContent("People", value: "\(family)") } }
        Section("Days") {
            ForEach(plan.days) { day in
                PickRow(title: day.day == ISO8601.localDay() ? "Today" : DayText.short(day.day) ?? day.day, detail: day.meals.map(\.name).joined(separator: ", "), isOn: days.contains(day.day)) {
                    if days.remove(day.day) == nil { days.insert(day.day) }
                }
            }
        }
        Section {
            TextField("Quick on Tuesday, tacos one night, no mushrooms", text: $words, axis: .vertical).lineLimit(2...6)
        } header: { Text("Anything to Plan Around?") } footer: {
            Text("Your recipe names, one serving's calories and what's written here go to Claude. Nothing is saved until you tap Save.")
        }
    }

    @ViewBuilder private func review(_ drafts: [DinnerDraft]) -> some View {
        Section {
            ForEach(drafts) { d in
                PickRow(title: d.name, detail: "\(DayText.short(d.day) ?? d.day) · \(Num.whole(d.calories)) cal · \(Num.whole(d.protein)) g protein a serving · \(d.form == nil ? "your recipe" : "new recipe")", isOn: kept.contains(d.id)) {
                    if kept.remove(d.id) == nil { kept.insert(d.id) }
                }
                DisclosureGroup("Recipe") {
                    ForEach(Array((d.ingredients.map { "• \($0)" } + d.steps.enumerated().map { "\($0.offset + 1). \($0.element)" }).enumerated()), id: \.offset) { Text($0.element).font(.callout) }
                }
                .font(.callout).accessibilityLabel("Recipe for \(d.name)")
            }
        } footer: { Text("Each makes \(family) \(family == 1 ? "serving" : "servings"). New recipes you keep are saved to Recipes too. Calories are Claude's estimate.") }
        Section { Button("Ask Again", systemImage: "arrow.counterclockwise") { self.drafts = nil; problem = nil } }
    }

    private func ask() {
        guard let api = uploadStore.companion else { problem = uploadStore.configurationProblem ?? "Set up the Companion in Settings."; return }
        problem = nil
        isAsking = true
        let days = days.sorted(), words = String(words.trimmingCharacters(in: .whitespacesAndNewlines).prefix(500))
        task = Task {
            defer { isAsking = false }
            do {
                let known = try derive("mealsAsk", days, as: Ask.self)
                let answer = try await api.draft("meals", Body_(days: days, people: family, ask: words, aim: known.aim, recipes: known.recipes, planned: known.planned), field: "meals")
                guard !Task.isCancelled else { return }
                let made = try derive("mealsPreview", answer, as: [DinnerDraft].self)
                guard !made.isEmpty else { throw CompanionAPI.DraftError(message: "Claude's answer couldn't be used. Try again, or say it differently.") }
                kept = Set(made.map(\.id))
                saveID = StoreCopy.newID("pm")
                drafts = made
            } catch {
                if !Task.isCancelled { problem = (error as? Rules.RulesError)?.plain ?? error.localizedDescription }
            }
        }
    }
    private func derive<T: Decodable>(_ name: String, _ arg: some Encodable, as type: T.Type) throws -> T {
        try Rules.shared.derive(name, state: copy.state(), revision: copy.revision, today: ISO8601.localDay(), arg: String(decoding: JSONEncoder().encode(arg), as: UTF8.self), as: type)
    }
}
