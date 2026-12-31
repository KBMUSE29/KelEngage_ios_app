import PhotosUI
import SwiftUI
import UIKit

/// Log Food: every way to log it on one sheet (Kel's layout, 2026-12-30). Words, a photo or both, a barcode, a recipe, Kel's
/// own numbers, or a usual meal again. Estimate with AI asks Claude right here and shows the draft to check. With no signal, Keep for Later leaves the words on this
/// iPhone (MealDrafts) until he finishes the meal.
struct LogMealSheet: View {
    @Environment(StoreCopy.self) private var copy
    @Environment(TodayStore.self) private var store
    @Environment(UploadStore.self) private var uploadStore
    @Environment(\.storeSave) private var save
    @Environment(\.dismiss) private var dismiss
    private let draft: MealDrafts.Draft?
    /// Logs a recent meal or scanned food; nil hides Recent, Log Again and Scan.
    private let log: ((Change) -> Void)?
    /// After the meal is saved or kept, so the scanner behind closes too.
    private let done: () -> Void

    private enum Stage: Equatable { case writing, estimating, review }
    @State private var stage = Stage.writing
    @State private var text: String
    @State private var day: Date
    @State private var photo: UIImage?
    @State private var pick: PhotosPickerItem?
    @State private var showCamera = false
    @State private var showPhotos = false
    @State private var isScanning = false
    @State private var scanned = false
    /// The usual meals logged from here, so one tap is one meal.
    @State private var again: Set<String> = []
    @State private var byHand = false
    @State private var problem: String?
    @State private var notSetUp = false
    @State private var recent = DerivedModel<StoreToday>("today")
    /// By hand, or the draft's totals.
    @State private var numbers = ["", "", "", ""]
    // Claude's draft
    @State private var name = ""
    @State private var items: [StoreCopy.Save.MealItem] = []
    @State private var notes: String?
    @State private var raw: JSONValue?
    @State private var asRecipe = false
    @State private var task: Task<Void, Never>?
    @FocusState private var isFocused: Bool

    init(draft: MealDrafts.Draft? = nil, log: ((Change) -> Void)? = nil, done: @escaping () -> Void = {}) {
        self.draft = draft
        self.log = log
        self.done = done
        _text = State(initialValue: draft?.text ?? "")
        _day = State(initialValue: draft.flatMap { Days.date($0.day) } ?? .now)
    }

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var date: String { ISO8601.localDay(day) }
    private var recentMeals: [Snapshot.Health.RecentMeal] { recent.lists?.recent ?? store.snapshot?.health?.recent ?? [] }
    private static let fields = [("Calories", "cal"), ("Protein", "g"), ("Carbs", "g"), ("Fat", "g")]

    var body: some View {
        NavigationStack {
            Form {
                if stage == .review { review } else { writing }
                if let problem { Section { Text(problem).foregroundStyle(notSetUp ? Color.secondary : Color.red) } }
            }
            .disabled(stage == .estimating)
            .navigationTitle(stage == .review ? "Check the Estimate" : "Log Food")
            .navigationBarTitleDisplayMode(.inline)
            .keyboardDoneButton()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { task?.cancel(); dismiss() } }
                if stage != .review, let log, !recentMeals.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        NavigationLink("Recent") {
                            RecentMealsView(meals: recentMeals, log: log)
                                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
                        }
                        .foregroundStyle(.blue)
                        .accessibilityLabel("Recent meals")
                    }
                }
                if stage == .review {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") { submitEstimate() }.disabled(save == nil || name.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                } else if byHand {
                    ToolbarItem(placement: .confirmationAction) { Button("Save") { submit() }.disabled(trimmed.isEmpty || save == nil) }
                }
            }
            .overlay {
                if stage == .estimating {
                    ProgressView("Claude is estimating…").padding(24).background(.regularMaterial, in: .rect(cornerRadius: 16))
                }
            }
            .photosPicker(isPresented: $showPhotos, selection: $pick, matching: .images)
            .sheet(isPresented: $isScanning, onDismiss: { if scanned { finish() } }) {
                ScanFoodView(describe: { isFocused = true }) { scanned = true; log?($0) }
            }
            .fullScreenCover(isPresented: $showCamera) { CameraPicker { photo = $0 }.ignoresSafeArea() }
            .onChange(of: pick) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) { photo = image }
                    else { problem = "That photo couldn't be read. Try another one." }
                    pick = nil
                }
            }
            .onChange(of: copy.revision, initial: true) { recent.update(copy: copy) }
        }
        .presentationDetents([.large])
        .interactiveDismissDisabled(stage == .estimating)
    }

    // MARK: Writing it down

    @ViewBuilder private var writing: some View {
        Section {
            TextField("What did you eat?", text: $text, axis: .vertical)
                .lineLimit(2...8)
                .focused($isFocused)
            if save != nil {
                photoRow
                waysToLog
                Button("Estimate with AI", systemImage: "sparkles") { estimate() }
                    .bold()
                    .disabled((trimmed.isEmpty && photo == nil) || pick != nil || notSetUp)   // never without a photo still loading
            }
        } footer: {
            Text("Say how much if you can (2 slices, a large bowl).\(save == nil ? "" : " A photo goes to Claude for this estimate only and isn't kept.")")
        }
        if save != nil {
            if byHand {
                Section {
                    ForEach(Self.fields.indices, id: \.self) { i in NumberRow(Self.fields[i].0, text: $numbers[i], unit: Self.fields[i].1) }
                } header: { Text("By Hand") } footer: { Text("Say what it was above, then tap Save. Leave a macro blank if you don't know it; it counts as 0.") }
            }
        } else {
            Section { Text("This iPhone can't save meals yet. Keep it for later, and finish it once your lists have loaded.").foregroundStyle(.secondary) }
        }
        logAgain
        LogDayRow(day: $day)
        Section {
            Button("Keep for Later", systemImage: "tray.and.arrow.down") { keep() }.disabled(trimmed.isEmpty)
        } footer: {
            Text("No connection? Your words stay on this iPhone, under Meals to Finish. They don't count until you finish the meal. A photo isn't kept.")
        }
    }

    @ViewBuilder private var photoRow: some View {
        if let photo {
            HStack {
                Image(uiImage: photo).resizable().scaledToFill().frame(width: 72, height: 72).clipShape(.rect(cornerRadius: 10))
                    .accessibilityHidden(true)
                Text("Photo added").foregroundStyle(.secondary)
                Spacer()
                Button("Remove", role: .destructive) { self.photo = nil }.buttonStyle(.borderless).accessibilityLabel("Remove photo")
            }
        } else if pick != nil {
            HStack(spacing: 12) {
                ProgressView()
                Text("Adding Photo…").foregroundStyle(.secondary)
            }
        }
    }

    private var waysToLog: some View {
        HStack {
            Menu {
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    Button("Take a Photo", systemImage: "camera") { showCamera = true }
                }
                Button("Choose a Photo", systemImage: "photo") { showPhotos = true }
            } label: { TileLabel(title: "Photo", systemImage: "camera") }
                .disabled(pick != nil)
            if log != nil { TileButton(title: "Scan", systemImage: "barcode.viewfinder") { isFocused = false; isScanning = true } }
            NavigationLink {
                RecipesView().environment(\.isInSheet, true)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            } label: { TileLabel(title: "Recipe", systemImage: "book") }
                .navigationLinkIndicatorVisibility(.hidden)
            TileButton(title: "By Hand", systemImage: byHand ? "checkmark" : "square.and.pencil") { withAnimation { byHand.toggle() } }
                .accessibilityAddTraits(byHand ? .isSelected : [])
        }
        .buttonStyle(.borderless)
        .padding(.vertical, 4)
    }

    /// The last three usual meals, one tap each; the rest are under Recent.
    @ViewBuilder private var logAgain: some View {
        if draft == nil, let log, !recentMeals.isEmpty {
            Section("Log Again") {
                ForEach(recentMeals.prefix(3)) { meal in
                    let sent = again.contains(meal.key)
                    Button {
                        log(.recentMeal(key: meal.key, name: meal.name, calories: meal.calories, date: date))
                        again.insert(meal.key)
                    } label: {
                        HStack {
                            Text(meal.name).foregroundStyle(.primary)
                            Spacer()
                            if let calories = meal.calories { Text("\(Int(calories)) cal").foregroundStyle(.secondary) }
                            Image(systemName: sent ? "checkmark.circle.fill" : "plus.circle.fill").foregroundStyle(sent ? Color.green : .accentColor)
                                .accessibilityLabel(sent ? "Logged" : "Log")
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .disabled(sent)
                }
            }
        }
    }

    // MARK: Checking Claude's draft

    @ViewBuilder private var review: some View {
        Section {
            TextField("Name", text: $name)
        } footer: {
            if let notes, !notes.isEmpty { Text(notes) }
        }
        MealItemsEditor(items: $items, numbers: $numbers, problem: $problem, title: "What Claude Counted")
        Section {
            ForEach(Self.fields.indices, id: \.self) { i in NumberRow(Self.fields[i].0, text: $numbers[i], unit: Self.fields[i].1) }
        } header: {
            Text("Totals")
        } footer: {
            Text("An estimate, not a measurement: check the amounts before you save. Totals move with the items.")
        }
        if !items.isEmpty {
            Toggle(isOn: $asRecipe) {
                Text("Also Save as a Recipe")
                Text("Under its name in Recipes, to log again with amounts you can change.")
            }
        }
        LogDayRow(day: $day)
        Section {
            Button("Start Over", systemImage: "arrow.counterclockwise") {
                stage = .writing
                problem = nil
                byHand = false
                numbers = ["", "", "", ""]
                name = ""
            }
        }
    }

    private func estimate() {
        guard let api = uploadStore.companion else { problem = uploadStore.configurationProblem ?? "Set up the Companion in Settings."; return }
        let jpeg = photo.flatMap(MealPhoto.jpeg)
        if photo != nil, jpeg == nil { problem = "That photo couldn't be made small enough. Try another one."; return }
        problem = nil
        isFocused = false
        stage = .estimating
        let desc = trimmed
        task = Task {
            do {
                let answer = try await api.estimate(desc: desc, photoJPEG: jpeg)
                guard !Task.isCancelled else { return }
                let data = try JSONEncoder().encode(answer)
                let checked = try Rules.shared.derive("checkEstimate", state: copy.state(), revision: copy.revision, today: ISO8601.localDay(),
                                                      arg: String(decoding: data, as: UTF8.self), as: MealEstimate?.self)
                guard let checked else { throw CompanionAPI.EstimateError(message: "Claude's answer couldn't be read. Try again, or enter it by hand.") }
                raw = answer
                items = checked.items
                numbers = [Typed.text(checked.calories, digits: 0), Typed.text(checked.protein), Typed.text(checked.carbs), Typed.text(checked.fat)]
                notes = checked.notes
                name = desc.isEmpty ? (checked.items.first?.name ?? "Meal") : String(desc.prefix(300))
                stage = .review
            } catch {
                guard !Task.isCancelled else { return }
                notSetUp = (error as? CompanionAPI.EstimateError)?.notSetUp == true
                problem = (error as? CompanionAPI.EstimateError)?.message ?? (error as? Rules.RulesError)?.message ?? error.localizedDescription
                stage = .writing
            }
        }
    }

    // MARK: Saving

    private func finish() {
        photo = nil
        if let draft { MealDrafts.shared.remove(draft.id) }
        dismiss()
        done()
    }

    private func keep() {
        var kept = draft ?? .init(text: "", day: "")
        kept.text = trimmed
        kept.day = date
        guard MealDrafts.shared.keep(kept) else { problem = "This iPhone couldn't store it. Free up some space and try again."; return }
        dismiss()
        done()
    }

    private func submit() {
        send(.typedMeal(.init(description: trimmed, calories: numbers[0], protein: numbers[1], carbs: numbers[2], fat: numbers[3], date: date)))
    }

    private func submitEstimate() {
        send(.estimatedMeal(.init(description: name.trimmingCharacters(in: .whitespacesAndNewlines), date: date,
                                  calories: numbers[0], protein: numbers[1], carbs: numbers[2], fat: numbers[3],
                                  items: items, raw: raw, as_recipe: asRecipe, recipe_id: asRecipe ? StoreCopy.newID("rc") : nil)))
    }

    private func send(_ request: StoreCopy.Save) {
        guard let save else { return }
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
