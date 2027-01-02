import Charts
import SwiftUI

/// What the last eight weeks say, each with the count behind it. Counts, not causes.
struct PatternsView: View {
    struct Finding: Decodable, Identifiable {
        struct Bar: Decodable, Identifiable { let label: String, value: Double; var id: String { label } }
        let id: String, group: String, text: String, detail: String, action: String?, bars: [Bar]
    }
    @State private var model = DerivedModel<[Finding]>("patterns")

    var body: some View {
        StoreGate(model: model) { all in
            List {
                if all.isEmpty { ContentUnavailableView("No Patterns Yet", systemImage: "chart.bar", description: Text("They show once there are a few weeks of meals, workouts and games to compare.")) }
                ForEach(groups(all), id: \.self) { group in
                    Section(group) { ForEach(all.filter { $0.group == group }) { row($0) } }
                }
                if !all.isEmpty { Section {} footer: { Text("From your own entries over the last eight weeks. Small differences and ones that rest on a few days are left out. Things that happen together don't always cause each other.") } }
            }
            .listSectionSpacing(.compact)
        }
        .navigationTitle("Patterns").navigationBarTitleDisplayMode(.inline)
        .appPage()
    }

    private func groups(_ all: [Finding]) -> [String] { all.reduce(into: []) { if !$0.contains($1.group) { $0.append($1.group) } } }

    @ViewBuilder private func row(_ f: Finding) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(f.text).font(.headline)
            Text(f.detail).font(.caption).foregroundStyle(.secondary)
            if !f.bars.isEmpty {
                Chart(f.bars) { BarMark(x: .value("Day", $0.label), y: .value("Amount", $0.value)) }.frame(height: 120).padding(.top, 8).accessibilityLabel(f.text)
            }
        }
        switch f.action {
        case "training": NavigationLink { TrainingView() } label: { Label("Change the Plan", systemImage: "calendar") }
        case "meals": NavigationLink { MealPlanView() } label: { Label("Plan Meals", systemImage: "fork.knife") }
        default: EmptyView()
        }
    }
}

/// A race goal: how far along, the next long run, and the distance each week.
struct RaceView: View {
    struct Race: Decodable {
        struct Next: Decodable { let day: String, distance: Double, meters: Double, planned: Bool }
        struct Week: Decodable, Identifiable { let date: String, value: Double; var id: String { date } }
        let name: String, day: String?, days_left: Int?, unit: String, goal: Double?, longest: Double?, longest_day: String?
        let week: Double, last_week: Double, next: Next?, note: String?, weeks: [Week]
    }
    @State private var model: DerivedModel<Race?>
    @Environment(RouteStore.self) private var routes
    @Environment(\.storeSave) private var save
    private let form: GoalForm, canEdit: Bool
    @State private var sheet: Sheet?
    private enum Sheet: String, Identifiable { case edit, plan; var id: String { rawValue } }

    init(goal: GoalForm, canEdit: Bool) {
        form = goal
        self.canEdit = canEdit
        _model = State(initialValue: DerivedModel<Race?>("race", arg: goal.id))
    }

    var body: some View {
        StoreGate(model: model) { race in
            if let race { page(race) } else { ContentUnavailableView("This Goal Is Gone", systemImage: "flag.checkered") }
        }
        .navigationTitle((model.lists ?? nil)?.name ?? form.name).navigationBarTitleDisplayMode(.inline)
        .toolbar { if canEdit { ToolbarItem(placement: .topBarTrailing) { Button("Edit") { sheet = .edit } } } }
        .appPage()
        .sheet(item: $sheet) { which in
            switch which {
            case .edit: GoalSheet(goal: form, was: form)
            case .plan: PlanWithAISheet(adjust: true)
            }
        }
    }

    private func page(_ r: Race) -> some View {
        List {
            Section {
                if let day = r.day, let left = r.days_left {
                    Text("\(DayText.short(day) ?? day) · " + (left < 0 ? "done" : left == 0 ? "today" : left == 1 ? "1 day" : "\(left) days")).font(.headline)
                }
                if let longest = r.longest, let goal = r.goal, goal > 0 {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Your longest run is \(Num.one(longest)) of \(Num.one(goal)) \(r.unit).")
                        ProgressView(value: min(longest, goal), total: goal).accessibilityHidden(true)
                        if let day = r.longest_day { Text("On \(DayText.short(day) ?? day)").font(.caption).foregroundStyle(.secondary) }
                    }
                } else if let longest = r.longest {
                    LabeledContent("Longest Run", value: "\(Num.one(longest)) \(r.unit)")
                } else { Text("No runs yet. They come in from your Watch.").foregroundStyle(.secondary) }
                LabeledContent("This Week", value: "\(Num.one(r.week)) \(r.unit)")
                LabeledContent("Last Week", value: "\(Num.one(r.last_week)) \(r.unit)")
            } footer: {
                if r.goal == nil { Text("Put the distance in the goal's name or details, like “10K” or “half marathon”, to see how far along you are.") }
            }
            if let note = r.note { Section("Next Long Run") { Text(note) } }
            if let next = r.next {
                Section {
                    Text("\(DayText.short(next.day) ?? next.day) · \(Num.one(next.distance)) \(r.unit)").font(.headline)
                    ForEach(near(next.meters)) { route in NavigationLink { RouteDetailView(id: route.id) } label: { RouteRow(route: route) } }
                    NavigationLink { RunningView(section: .routes) } label: { Label("All Routes", systemImage: "map") }
                    if canEdit, save != nil { Button("Change the Plan", systemImage: "sparkles") { sheet = .plan } }
                } header: { Text("Next Long Run") } footer: {
                    Text("A little over your longest run in the last six weeks\(next.planned ? ", on your plan's next running day" : ""). A suggestion, not medical advice: ease off if something hurts.")
                }
            }
            Section("Distance by Week") {
                Chart(r.weeks) { BarMark(x: .value("Week", Num.date($0.date), unit: .weekOfYear), y: .value(r.unit, $0.value)) }.frame(height: 160)
            }
        }
        .listSectionSpacing(.compact)
    }

    /// Up to three saved routes within a fifth of the distance, the closest first.
    private func near(_ meters: Double) -> [SavedRoute] {
        Array(routes.routes.filter { abs($0.distance - meters) <= meters * 0.2 }.sorted { abs($0.distance - meters) < abs($1.distance - meters) }.prefix(3))
    }
}
