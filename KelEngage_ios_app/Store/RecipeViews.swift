import SwiftUI

/// What `KEPhone.recipeEdit` returns: the recipe as its form, and its ingredients when they have amounts.
struct RecipeEdit: Decodable {
    let form: RecipeForm
    let items: [RecipeItem]?
    /// The ingredients exactly as stored, to notice a newer version.
    let items_was: JSONValue?
}

struct AddRecipeButton: View {
    @Environment(\.storeSave) private var save
    let withAI: () -> Void
    let byHand: () -> Void
    var body: some View {
        if save != nil {
            Menu("New Recipe", systemImage: "plus") {
                Button("New with AI", systemImage: "sparkles", action: withAI)
                Button("Enter by Hand", systemImage: "square.and.pencil", action: byHand)
            }
        }
    }
}

struct RecipeView: View {
    let id: String
    @State private var model: DerivedModel<RecipePage?>

    init(id: String) {
        self.id = id
        _model = State(initialValue: DerivedModel<RecipePage?>("recipe", arg: id))
    }

    var body: some View {
        StoreGate(model: model) { page in
            if let page {
                RecipeDetail(recipe: page)
            } else {
                RecipeGone(id: id)
            }
        }
    }
}

/// Shown after Remove too, so it can be taken back from here.
private struct RecipeGone: View {
    @Environment(\.storeSave) private var save
    let id: String
    var body: some View {
        ContentUnavailableView {
            Label("Recipe Not Found", systemImage: "book.closed")
        } description: {
            Text("It may have been removed.")
        } actions: {
            if let save { Button("Restore It") { save.run(.recipeRestore(id)) } }
        }
    }
}

private struct RecipeDetail: View {
    @Environment(\.storeSave) private var save
    let recipe: RecipePage
    @State private var scale = 1.0
    @State private var editing = false
    @State private var logging = false
    @State private var removing = false
    @State private var copy: String?

    var body: some View {
        let r = recipe
        List {
            Section {
                LabeledContent("A serving", value: "\(Num.whole(r.per_serving.calories)) cal")
                Text("P \(Num.whole(r.per_serving.protein)) g · C \(Num.whole(r.per_serving.carbs)) g · F \(Num.whole(r.per_serving.fat)) g")
                    .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                if let s = r.servings { LabeledContent("Makes", value: Num.one(s) == "1" ? "1 serving" : "\(Num.one(s)) servings") }
                if !r.tags.isEmpty { Text(r.tags.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary) }
                if save != nil { Button("Log to Meals", systemImage: "fork.knife") { logging = true }.bold() }
            }
            if !r.ingredients.isEmpty {
                Section {
                    let lines = r.scaled.first { $0.k == scale }?.lines ?? r.ingredients
                    ForEach(Array(lines.enumerated()), id: \.offset) { Text($0.element) }
                } header: {
                    HStack {
                        Text("Ingredients")
                        Spacer()
                        Picker("Scale", selection: $scale) { ForEach(r.scaled.map(\.k), id: \.self) { Text("× \(Num.one($0))").tag($0) } }
                            .pickerStyle(.menu)
                            .textCase(nil)
                    }
                }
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
        }
        .navigationTitle(r.name)
        .toolbar {
            if let save {
                ToolbarItem(placement: .primaryAction) {
                    Menu("More", systemImage: "ellipsis.circle") {
                        Button("Edit", systemImage: "pencil") { editing = true }
                        Button("Duplicate", systemImage: "plus.square.on.square") {
                            let new = StoreCopy.newID("rc")
                            save.run(.recipeCopy(r.id, copy: new, name: r.name))
                            copy = new
                        }
                        Button("Remove", systemImage: "trash", role: .destructive) { removing = true }
                    }
                }
            }
        }
        .appPage()
        .confirmationDialog("Remove \(r.name)?", isPresented: $removing, titleVisibility: .visible) {
            Button("Remove", role: .destructive) { save?.run(.recipeRemove(r.id), undo: .recipeRestore(r.id)) }
        } message: {
            Text("Meals you logged from it stay.")
        }
        .sheet(isPresented: $editing) { RecipeFormSheet(id: r.id) }
        .sheet(isPresented: $logging) { LogRecipeSheet(recipe: r) }
        .navigationDestination(item: $copy) { RecipeView(id: $0) }
    }
}

extension StoreCopy {
    func recipeEdit(_ id: String) -> RecipeEdit? {
        (try? Rules.shared.derive("recipeEdit", state: state(), revision: revision, today: ISO8601.localDay(), arg: id, as: RecipeEdit?.self)) ?? nil
    }
}

/// A new recipe, or changes to one.
struct RecipeFormSheet: View {
    @Environment(StoreCopy.self) private var copy
    @Environment(\.dismiss) private var dismiss
    let id: String?
    /// A recipe Claude drafted, to check, change and save.
    var draft: RecipeForm?
    var made: (String) -> Void = { _ in }
    @State private var newID = StoreCopy.newID("rc")
    @State private var form = RecipeForm()
    @State private var was: RecipeEdit?
    @State private var problem: String?

    private var hasAmounts: Bool { was?.items != nil }

    var body: some View {
        NavigationStack {
            Form {
                if draft != nil { Text("Claude's draft. Check the amounts and numbers, then Save.").font(.callout).foregroundStyle(.secondary) }
                Section {
                    TextField("Name", text: $form.name)
                    if !hasAmounts { NumberRow("Makes", text: $form.servings, unit: "servings") }
                } footer: {
                    if hasAmounts { Text("To change this recipe's amounts, tap Log to Meals, change them, then tap Save to Recipe and Log.") }
                }
                if !hasAmounts { lines("Ingredients", $form.ingredients) }
                lines("Steps", $form.steps)
                if !hasAmounts {
                    Section("Per Serving") {
                        NumberRow("Calories", text: $form.calories, unit: "cal")
                        NumberRow("Protein", text: $form.protein, unit: "g")
                        NumberRow("Carbs", text: $form.carbs, unit: "g")
                        NumberRow("Fat", text: $form.fat, unit: "g")
                    }
                }
                Section {
                    TextField("Tags, separated by commas", text: $form.tags)
                    TextField("Notes", text: $form.notes, axis: .vertical).lineLimit(2...6)
                }
                if let problem { Section { Text(problem).foregroundStyle(.red) } }
            }
            .navigationTitle(id == nil ? "New Recipe" : "Edit Recipe")
            .navigationBarTitleDisplayMode(.inline)
            .keyboardDoneButton()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    SaveFormButton(problem: $problem) { .recipe(id ?? newID, form, was: was?.form, ai: draft != nil) } done: { _ in
                        dismiss()
                        if id == nil { made(newID) }
                    }
                    .disabled(id != nil && was == nil)
                }
            }
            .onAppear {
                if let draft, form == RecipeForm() { form = draft }
                guard let id, was == nil else { return }
                was = copy.recipeEdit(id)
                if let was { form = was.form } else { problem = "That recipe couldn't be opened." }
            }
        }
        .interactiveDismissDisabled(form != (was?.form ?? RecipeForm()))
    }

    private func lines(_ title: String, _ text: Binding<String>) -> some View {
        Section {
            TextField(title, text: text, axis: .vertical).lineLimit(3...20)
        } header: {
            Text(title)
        } footer: {
            Text("One per line.")
        }
    }
}

/// Log to Meals: servings, or each ingredient's amount for a recipe that has them.
struct LogRecipeSheet: View {
    @Environment(StoreCopy.self) private var copy
    @Environment(\.storeSave) private var save
    @Environment(\.dismiss) private var dismiss
    let recipe: RecipePage
    @State private var day = Date.now
    @State private var servings: Double
    @State private var edit: RecipeEdit?
    @State private var items: [RecipeItem] = []
    @State private var amounts: [String: String] = [:]
    @State private var adding = false
    @State private var new = ["", "", "", "", "", ""]
    @State private var problem: String?

    private struct Totals: Decodable {
        struct Line: Decodable { let calories: Double, p: Double }
        struct Sum: Decodable { let calories: Double, protein: Double, carbs: Double, fat: Double }
        let items: [RecipeItem], numbers: [Line], totals: Sum
    }

    init(recipe: RecipePage) {
        self.recipe = recipe
        _servings = State(initialValue: recipe.suggested)
    }

    private var hasItems: Bool { edit?.items != nil }

    var body: some View {
        NavigationStack {
            Form {
                LogDayRow(day: $day)
                if hasItems { ingredients } else { portion }
                if let problem { Section { Text(problem).foregroundStyle(.red) } }
                if hasItems {
                    Section {
                        SaveFormButton(title: "Save to Recipe and Log", problem: $problem, request: { request(saveBack: true) }) { _ in dismiss() }
                            .disabled(halfTyped)
                    } footer: {
                        Text("Log keeps the recipe as it is. This keeps these amounts for next time too, and needs a connection.")
                    }
                }
            }
            .navigationTitle(recipe.name)
            .navigationBarTitleDisplayMode(.inline)
            .keyboardDoneButton()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Log") { submit() }.disabled(save == nil || edit == nil) }
            }
            .onAppear {
                guard edit == nil else { return }
                edit = copy.recipeEdit(recipe.id)
                items = edit?.items ?? []
                amounts = Dictionary(items.map { ($0.id, Typed.text($0.qty, digits: 2)) }, uniquingKeysWith: { $1 })
            }
        }
    }

    private var portion: some View {
        Section {
            Stepper(value: $servings, in: 0.5...20, step: 0.5) { Text(Num.one(servings) == "1" ? "1 serving" : "\(Num.one(servings)) servings") }
            let p = recipe.per_serving
            Text("\(Num.whole(p.calories * servings)) cal · P \(Num.whole(p.protein * servings)) · C \(Num.whole(p.carbs * servings)) · F \(Num.whole(p.fat * servings))")
                .font(.headline.monospacedDigit())
        } footer: {
            Text("Suggested for a meal of about \(Num.whole(recipe.aim)) cal, from your targets and what's left today.")
        }
    }

    @ViewBuilder private var ingredients: some View {
        let result = totals()
        Section {
            ForEach(items.indices, id: \.self) { i in
                let item = items[i]
                VStack(alignment: .leading, spacing: 2) {
                    NumberRow(item.name, text: Binding(get: { amounts[item.id] ?? "" }, set: { setAmount(item.id, $0) }), unit: item.unit)
                    if let line = result?.numbers[safe: i] {
                        Text("\(Num.whole(line.calories)) cal · P \(Num.whole(line.p))").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .swipeActions { Button("Remove", systemImage: "trash", role: .destructive) { items.removeAll { $0.id == item.id } } }
            }
            if adding {
                TextField("Ingredient", text: $new[0])
                TextField("Amount (1 tbsp)", text: $new[1])
                NumberRow("Calories", text: $new[2], unit: "cal")
                NumberRow("Protein", text: $new[3], unit: "g")
                NumberRow("Carbs", text: $new[4], unit: "g")
                NumberRow("Fat", text: $new[5], unit: "g")
                HStack {
                    Button("Cancel") { adding = false }
                    Spacer()
                    Button("Add Ingredient") { add() }.bold().disabled(new[0].trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .buttonStyle(.borderless)
            } else {
                Button("Add Ingredient", systemImage: "plus") { new = ["", "", "", "", "", ""]; adding = true }
            }
        } header: {
            Text("Ingredients")
        } footer: {
            Text("Change an amount and the numbers follow. Swipe left to remove one.")
        }
        if let t = result?.totals {
            Section {
                Text("\(Num.whole(t.calories)) cal · P \(Num.whole(t.protein)) · C \(Num.whole(t.carbs)) · F \(Num.whole(t.fat))").font(.headline.monospacedDigit())
            }
        }
    }

    private func setAmount(_ id: String, _ text: String) {
        amounts[id] = text
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].qty = max(0, Typed.number(text) ?? 0)
    }

    private func totals(adding line: JSONValue? = nil) -> Totals? {
        var arg: [String: JSONValue] = ["items": JSONValue.from(items) ?? .array([])]
        if let line { arg["add"] = line }
        guard let json = try? JSONEncoder().encode(arg) else { return nil }
        return try? Rules.shared.derive("recipeItems", state: copy.state(), revision: copy.revision, today: ISO8601.localDay(),
                                        arg: String(decoding: json, as: UTF8.self), as: Totals.self)
    }

    private func add() {
        var line: [String: JSONValue] = ["id": .string(StoreCopy.newID("it")), "name": .string(new[0]), "quantity": .string(new[1])]
        for (key, i) in [("calories", 2), ("p", 3), ("c", 4), ("f", 5)] { if let v = Typed.number(new[i]) { line[key] = .number(v) } }
        guard let result = totals(adding: .object(line)), let made = result.items.last else { problem = "That ingredient couldn't be added."; return }
        items = result.items
        amounts[made.id] = Typed.text(made.qty, digits: 2)
        adding = false
    }

    private func request(saveBack: Bool) -> StoreCopy.Save {
        let date = ISO8601.localDay(day)
        return hasItems ? .recipeLog(recipe.id, date: date, items: items, was: edit?.items_was, saveBack: saveBack)
            : .recipeLog(recipe.id, date: date, servings: servings)
    }

    /// A half-typed amount would count as none.
    private var halfTyped: Bool { hasItems && items.contains { Typed.number(amounts[$0.id] ?? "") == nil } }

    private func submit() {
        guard let save else { return }
        if halfTyped { problem = "Each amount needs a number."; return }
        let request = request(saveBack: false)
        if case .problem(let message) = copy.check(request) { problem = message; return }
        save.run(request)
        dismiss()
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
