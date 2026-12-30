import Charts
import SwiftUI

/// Body's three parts. Today opens the one it links to.
enum BodySection: String, CaseIterable, Identifiable {
    case meals = "Meals", exercise = "Exercise", weight = "Weight"
    var id: String { rawValue }
}

/// The Body tab: Meals, Exercise and Weight, each with its log and its own trends (Engage web's Logger and Trends,
/// split by what they're about). Training, Routes and Runs live under Exercise.
struct BodyTab: View {
    @AppStorage("bodySection") private var section = BodySection.meals
    @AppStorage("trendsRange") private var range = 30
    @State private var day = ISO8601.localDay()
    @State private var sheet: LogSheet?

    var body: some View {
        NavigationStack {
            BodyPage(section: section, day: day, range: range, move: move, sheet: $sheet, range_: $range)
                .id("\(day)-\(range)")
                .navigationTitle("Body")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .principal) {
                        Picker("Section", selection: $section) {
                            ForEach(BodySection.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 320)
                    }
                }
                .appPage()
        }
        .logSheets($sheet)
        .storeSaving()
    }

    private func move(_ by: Int) {
        let today = ISO8601.localDay()
        guard let d = Days.date(day), let next = Calendar.current.date(byAdding: .day, value: by, to: d) else { return }
        let text = ISO8601.localDay(next)
        day = text > today ? today : text
    }
}

private struct BodyPage: View {
    @Environment(StoreCopy.self) private var copy
    @Environment(TodayStore.self) private var store
    @Environment(\.storeSave) private var save
    @Environment(\.logChange) private var logChange
    let section: BodySection
    let move: (Int) -> Void
    @Binding var sheet: LogSheet?
    @Binding var range_: Int
    @State private var model: DerivedModel<DayLog>
    @State private var trends: DerivedModel<TrendsData>
    @State private var today = DerivedModel<StoreToday>("today")
    @State private var streaks: DerivedModel<StreaksData>
    @State private var runs = DerivedModel<RunStats?>("runStats")
    @State private var editing: DayLog.Meal?
    @State private var editingWeight: DayLog.Weight?
    @State private var editingExercise: DayLog.Exercise?
    @State private var link: BodyLink?
    @State private var settingTargets = false

    enum BodyLink: Hashable { case recent, recipes, mealPlan, groceries, plan, runs, routes }

    init(section: BodySection, day: String, range: Int, move: @escaping (Int) -> Void, sheet: Binding<LogSheet?>, range_: Binding<Int>) {
        self.section = section
        self.move = move
        _sheet = sheet
        _range_ = range_
        _model = State(initialValue: DerivedModel<DayLog>("day", arg: day))
        _streaks = State(initialValue: DerivedModel<StreaksData>("streaks", arg: day))
        _trends = State(initialValue: DerivedModel<TrendsData>("trends", arg: String(range)))
    }

    var body: some View {
        StoreGate(model: model) { log in
            List {
                WaitingSavesSection(onlyBody: true)
                if section == .meals { MealDraftsSection(sheet: $sheet) }
                switch section {
                case .meals: meals(log)
                case .exercise: exercise(log)
                case .weight: weight(log)
                }
                StoreFooter(saves: false)
            }
            .listSectionSpacing(.compact)
            .sheet(item: $editing) { MealEditSheet(meal: $0) }
            .sheet(isPresented: $settingTargets) { TargetsSheet() }
            .sheet(item: $editingWeight) { WeightEditSheet(weight: $0, unit: log.weight_unit ?? "lb") }
            .sheet(item: $editingExercise) { ExerciseEditSheet(exercise: $0, day: log.day, distanceUnit: log.distance_unit ?? "mi") }
            .navigationDestination(item: $link) { place in
                switch place {
                case .recent: RecentMealsView(meals: today.lists?.recent ?? store.snapshot?.health?.recent ?? []) { logChange?($0) }.appPage()
                case .recipes: RecipesView()
                case .mealPlan: MealPlanView()
                case .groceries: GroceriesView()
                case .plan: TrainingView()
                case .runs: RunsView(embedded: true)
                case .routes: RoutesView(embedded: true)
                }
            }
        }
        .onChange(of: copy.revision, initial: true) {
            trends.update(copy: copy)
            if section != .weight { streaks.update(copy: copy) }
            if section == .exercise { runs.update(copy: copy) }
            today.update(copy: copy)
        }
    }

    // MARK: Pieces

    @ViewBuilder private func targetsButton(_ isSet: Bool) -> some View {
        if save != nil { Button(isSet ? "Change Targets and Goal" : "Set Daily Targets", systemImage: "target") { settingTargets = true } }
    }

    private func dayRow(_ log: DayLog) -> some View {
        HStack {
            Button("Previous Day", systemImage: "chevron.left") { move(-1) }.labelStyle(.iconOnly)
            Spacer()
            Text(log.is_today ? "Today" : DayText.short(log.day) ?? log.day).font(.headline)
            Spacer()
            Button("Next Day", systemImage: "chevron.right") { move(1) }.labelStyle(.iconOnly).disabled(log.is_today)
        }
        .buttonStyle(.borderless)
    }

    private var rangePicker: some View {
        Picker("Range", selection: $range_) {
            Text("30 Days").tag(30)
            Text("90 Days").tag(90)
        }
        .pickerStyle(.segmented)
    }

    // MARK: Meals

    @ViewBuilder private func meals(_ log: DayLog) -> some View {
        Section {
            dayRow(log)
            if let bars = log.progress {
                ForEach(bars) { MacroBar(bar: $0) }
                if let s = log.shares {
                    Text("Protein \(s.protein)% · Carbs \(s.carbs)% · Fat \(s.fat)%").font(.caption).foregroundStyle(.secondary)
                }
            } else if !log.has_targets {
                Text("Set your daily targets to see the day against them.").font(.callout).foregroundStyle(.secondary)
            }
            targetsButton(log.has_targets)
        }
        if log.is_today {
            Section {
                HStack {
                    TileButton(title: "Meal", systemImage: "fork.knife") { sheet = .meal }
                    TileButton(title: "Scan", systemImage: "barcode.viewfinder") { sheet = .scan }
                    if !(today.lists?.recent ?? store.snapshot?.health?.recent ?? []).isEmpty {
                        TileButton(title: "Recent", systemImage: "clock.arrow.circlepath") { link = .recent }
                    }
                }
                .padding(.vertical, 4)
                HStack {
                    TileButton(title: "Recipes", systemImage: "book") { link = .recipes }
                    TileButton(title: "Meal Plan", systemImage: "calendar") { link = .mealPlan }
                    TileButton(title: "Groceries", systemImage: "cart") { link = .groceries }
                }
                .padding(.vertical, 4)
            }
        }
        StreakSection(streaks: streaks.lists)
        if log.food.isEmpty {
            Section { Text(log.is_today ? "No food logged today yet." : "No food logged this day.").foregroundStyle(.secondary) }
        }
        ForEach(log.food) { part in
            Section {
                ForEach(part.meals) { meal in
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
                    .editTap(save != nil) { editing = meal }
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
        if let t = trends.lists {
            Section {
                rangePicker
                CaloriesChart(t: t)
                ProteinChart(t: t)
            } header: {
                Text("Trends")
            } footer: {
                Text(save == nil ? "" : "Tap a meal to change it; swipe left to delete.")
            }
        }
    }

    // MARK: Exercise

    @ViewBuilder private func exercise(_ log: DayLog) -> some View {
        let plan = log.is_today ? (today.lists?.plan ?? store.plan()) : []
        if !plan.isEmpty {
            Section("Today's Training") {
                ForEach(plan) { item in
                    let done = item.done == true || store.isPlanDone(item.id)
                    CheckRow(title: item.activity, detail: item.detail, isDone: done) {
                        guard !done else { return }
                        logChange?(.planDone(itemID: item.id, title: item.activity, date: ISO8601.localDay()))
                    }
                    .disabled(done)
                }
            }
        }
        Section {
            dayRow(log)
            if log.exercise.isEmpty {
                Text(log.is_today ? "No exercise logged today yet." : "No exercise logged this day.").foregroundStyle(.secondary)
            }
            ForEach(log.exercise) { e in
                LabeledContent(e.name, value: "\(Num.whole(e.minutes)) min · \(Num.whole(e.calories)) cal")
                    .editTap(save != nil) { editingExercise = e }
                    .deleteSwipe(e.id)
            }
            if save != nil && log.is_today {
                Button("Log Exercise", systemImage: "plus") { sheet = .exercise }
            }
        } header: {
            if !log.exercise.isEmpty {
                Text("\(Num.whole(log.exercise_minutes)) min · \(Num.whole(log.exercise_calories)) cal").monospacedDigit()
            }
        }
        Section {
            HStack {
                TileButton(title: "Plan", systemImage: "calendar.badge.checkmark", tint: .orange) { link = .plan }
                TileButton(title: "Runs", systemImage: "figure.run", tint: .orange) { link = .runs }
                TileButton(title: "Routes", systemImage: "point.topleft.down.to.point.bottomright.curvepath", tint: .orange) { link = .routes }
            }
            .padding(.vertical, 4)
        }
        StreakSection(streaks: streaks.lists, showsTraining: true)
        RunStatsSection(stats: runs.lists ?? nil)
        if let t = trends.lists {
            Section("Trends") {
                rangePicker
                BurnedChart(t: t)
            }
        }
    }

    // MARK: Weight

    @ViewBuilder private func weight(_ log: DayLog) -> some View {
        let t = trends.lists
        Section {
            HStack(alignment: .firstTextBaseline) {
                if let last = t?.weight.last {
                    Text(Num.one(last.value)).font(.largeTitle.bold().monospacedDigit())
                    Text(t?.unit ?? "").foregroundStyle(.secondary)
                    Spacer()
                    Text(DayText.short(last.date) ?? last.date).foregroundStyle(.secondary)
                } else {
                    Text("No weigh-ins lately").foregroundStyle(.secondary)
                    Spacer()
                }
            }
            if let t, !t.weight_month.isEmpty { Text(t.weight_month).font(.subheadline) }
            Button("Weigh In", systemImage: "scalemass") { sheet = .weight }
            targetsButton(log.has_targets)
        }
        if let t {
            Section("Trend") {
                rangePicker
                WeightChart(t: t)
            }
        }
        Section {
            dayRow(log)
            if log.weights.isEmpty { Text("No weigh-in this day.").foregroundStyle(.secondary) }
            ForEach(log.weights) { w in
                LabeledContent("Weight", value: w.text)
                    .editTap(save != nil) { editingWeight = w }
                    .deleteSwipe(w.id)
            }
        } header: {
            Text("Weigh-ins")
        } footer: {
            if save != nil && !log.weights.isEmpty { Text("Tap a weigh-in to change it; swipe left to delete.") }
        }
    }
}

// MARK: - Charts (Engage web's Trends, one per part)

struct WeightChart: View {
    let t: TrendsData
    var body: some View {
        if t.weight.isEmpty {
            Text("No weigh-ins in these \(t.range) days.").foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text(t.weight_summary).font(.subheadline).foregroundStyle(.secondary)
                Chart {
                    ForEach(t.weight) { p in
                        PointMark(x: .value("Day", Num.date(p.date)), y: .value(t.unit, p.value)).foregroundStyle(.secondary).symbolSize(20)
                        LineMark(x: .value("Day", Num.date(p.date)), y: .value("Trend", p.trend)).interpolationMethod(.monotone)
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
        }
    }
}

struct CaloriesChart: View {
    let t: TrendsData
    var body: some View {
        if t.calories.isEmpty {
            Text("No meals logged in these \(t.range) days.").foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text("Calories" + (t.average_calories.map { " · average \(Num.whole($0)) over \(t.logged_days) days" } ?? "")).font(.subheadline)
                Chart {
                    ForEach(t.calories) { p in
                        BarMark(x: .value("Day", Num.date(p.date), unit: .day), y: .value("Calories", p.value))
                            .foregroundStyle(over(p) ? Color.orange : Color.accentColor)
                    }
                    if let target = t.calorie_target {
                        RuleMark(y: .value("Target", target)).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                            .annotation(position: .top, alignment: .trailing) { Text("Target \(Num.whole(target))").font(.caption2) }
                    }
                }
                .chartXScale(domain: Num.lastDays(t.range))
                .frame(height: 180)
                Text("Orange: over the target plus that day's exercise.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
    private func over(_ p: TrendsData.CaloriePoint) -> Bool {
        guard let target = t.calorie_target else { return false }
        return p.value > target + p.burned
    }
}

struct ProteinChart: View {
    let t: TrendsData
    var body: some View {
        if !t.protein.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Protein").font(.subheadline)
                Chart {
                    ForEach(t.protein) { p in BarMark(x: .value("Day", Num.date(p.date), unit: .day), y: .value("Protein", p.value)).foregroundStyle(.teal) }
                    if let target = t.protein_target { RuleMark(y: .value("Target", target)).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4])) }
                }
                .chartXScale(domain: Num.lastDays(t.range))
                .frame(height: 140)
            }
        }
    }
}

struct BurnedChart: View {
    let t: TrendsData
    var body: some View {
        let days = t.calories.filter { $0.burned > 0 }
        if days.isEmpty {
            Text("No exercise logged in these \(t.range) days.").foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text("Calories burned · \(days.count) active days").font(.subheadline)
                Chart(days) { p in
                    BarMark(x: .value("Day", Num.date(p.date), unit: .day), y: .value("Burned", p.burned)).foregroundStyle(.orange)
                }
                .chartXScale(domain: Num.lastDays(t.range))
                .frame(height: 160)
            }
        }
    }
}
