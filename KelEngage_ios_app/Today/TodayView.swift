import SwiftUI

/// The Basic Logger: calories, meals, weigh-in, today's training and to-dos.
struct TodayView: View {
    @Environment(TodayStore.self) private var store
    @Environment(UploadStore.self) private var uploadStore
    /// Opens the Settings tab.
    let openSettings: () -> Void

    @Environment(StoreCopy.self) private var copy
    @Environment(\.storeSave) private var storeSave
    @State private var sheet: Sheet?
    @State private var logged = 0
    /// Today's lists from the shared store; nil until this iPhone may read it (then the snapshot is used).
    @State private var live = DerivedModel<StoreToday>("today")

    enum Sheet: String, Identifiable {
        case scan, meal, weight, todo, exercise
        var id: String { rawValue }
    }

    var body: some View {
        NavigationStack {
            Group {
                if !uploadStore.isConfigured && store.snapshot == nil {
                    ContentUnavailableView {
                        Label("Not Connected", systemImage: "link")
                    } description: {
                        Text("Pair this iPhone with Kel Engage to see today's calories, training and to-dos.")
                    } actions: {
                        Button("Open Settings", action: openSettings).buttonStyle(.borderedProminent)
                    }
                } else {
                    list
                }
            }
            .navigationTitle("Today")
        }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .scan: ScanFoodView { record($0) }
            case .meal: MealNoteSheet { record($0) }
            case .weight: WeighInSheet(health: store.snapshot?.health) { record($0) }
            case .todo: AddTodoSheet { record($0) }
            case .exercise: LogExerciseSheet()
            }
        }
        .sensoryFeedback(.success, trigger: logged)
    }

    private var list: some View {
        List {
            if let problem = store.problem {
                Label(problem, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Section { CaloriesCard(calories: store.calories(live: today?.calories)) }
            logSection
            trainingSection
            todoSection
            if !store.queue.isEmpty { onTheWaySection }
            if uploadStore.usesDeviceToken {
                Section("Actions") {
                    NavigationLink { SnapshotView() } label: { Label("Snapshot", systemImage: "list.bullet.rectangle") }
                    NavigationLink { BriefingView() } label: { Label("Briefing", systemImage: "newspaper") }
                    #if os(iOS)
                    NavigationLink { WeekView(todos: today?.todos ?? store.snapshot?.todos ?? []) } label: { Label("This Week", systemImage: "calendar") }
                    #endif
                    NavigationLink { ProjectsView() } label: { Label("Projects", systemImage: "folder") }
                    NavigationLink { WaitingView() } label: { Label("Waiting On", systemImage: "hourglass") }
                }
                Section("Body") {
                    NavigationLink { DayLogView() } label: { Label("Logger", systemImage: "fork.knife.circle") }
                    NavigationLink { TrendsView() } label: { Label("Trends", systemImage: "chart.xyaxis.line") }
                    NavigationLink { TrainingView() } label: { Label("Training", systemImage: "figure.strengthtraining.traditional") }
                    NavigationLink { RecipesView() } label: { Label("Recipes", systemImage: "book") }
                }
                Section("Mind") {
                    NavigationLink { MindView() } label: { Label("Memory Games", systemImage: "brain.head.profile") }
                    NavigationLink { PalaceView() } label: { Label("Card Palace", systemImage: "building.columns") }
                }
            }
            FreshnessFooter(storeUpdated: today == nil ? nil : copy.updatedAt)
        }
        .refreshable {
            async let a: Void = store.refresh()
            async let b: Void = copy.refresh()
            _ = await (a, b)
        }
        .task { if uploadStore.usesDeviceToken { await copy.refresh() } }
        .onChange(of: copy.revision, initial: true) { live.update(copy: copy) }
    }

    private var logSection: some View {
        Section("Log") {
            Button("Scan Barcode", systemImage: "barcode.viewfinder") { sheet = .scan }
            Button("Log Meal", systemImage: "fork.knife") { sheet = .meal }
            if let recent = today?.recent ?? store.snapshot?.health?.recent, !recent.isEmpty {
                NavigationLink {
                    RecentMealsView(meals: recent) { record($0) }
                } label: {
                    Label("Recent Meals", systemImage: "clock.arrow.circlepath")
                }
            }
            Button("Weigh In", systemImage: "scalemass") { sheet = .weight }
            if storeSave != nil { Button("Log Exercise", systemImage: "figure.strengthtraining.traditional") { sheet = .exercise } }
        }
    }

    @ViewBuilder
    private var trainingSection: some View {
        let plan = today?.plan ?? store.plan()
        if !plan.isEmpty {
            Section("Today's Training") {
                ForEach(plan) { item in
                    let done = item.done == true || store.isPlanDone(item.id)
                    CheckRow(title: item.activity, detail: item.detail, isDone: done) {
                        guard !done else { return }
                        record(.planDone(itemID: item.id, title: item.activity, date: ISO8601.localDay()))
                    }
                    .disabled(done)
                }
            }
        }
    }

    private var todoSection: some View {
        Section("To-Dos") {
            ForEach(today?.todos ?? store.snapshot?.todos ?? []) { todo in
                let done = store.isCheckedOff(todo.id)
                CheckRow(title: todo.title, detail: Self.detail(todo), isDone: done) {
                    if let cid = store.checkOffCID(todo.id) {
                        Task { await store.cancel(cid) }
                    } else if !done {
                        record(.checkOff(taskID: todo.id, title: todo.title))
                    }
                }
            }
            Button("Add To-Do", systemImage: "plus") { sheet = .todo }
        }
    }

    private var onTheWaySection: some View {
        Section {
            ForEach(store.queue) { item in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.change.summary).lineLimit(2)
                        Text(Self.status(item)).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Cancel") { Task { await store.cancel(item.cid) } }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Cancel \(item.change.summary)")
                }
            }
        } header: {
            Text("On the Way")
        } footer: {
            Text("Kel Engage picks these up the next time you open it. Meals and weigh-ins wait there for you to confirm; scanned food, training and to-dos go straight in.")
        }
    }

    /// After the switch a change is saved straight to the shared store, as Engage web saves it; before it, or offline,
    /// or for a meal note (Engage web estimates it), it goes through the inbox as before.
    private func record(_ change: Change) {
        logged += 1
        if let storeSave, let request = StoreCopy.Save(change) {
            storeSave.run(request) { _ = store.enqueue(change) }
        } else {
            _ = store.enqueue(change)
        }
    }

    /// The store's lists, when this iPhone may read them and they have loaded.
    private var today: StoreToday? { uploadStore.usesDeviceToken && !copy.notAllowed ? live.lists : nil }

    private static func detail(_ todo: Snapshot.TodoItem) -> String? {
        let due = todo.due.flatMap { Days.date($0) }.map { "Due " + $0.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()) }
        let parts = [due, todo.minutes.map { "\($0) min" }].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    static func status(_ item: TodayStore.Pending) -> String {
        guard item.isSent else { return item.lastError.map { "Not sent yet: \($0)" } ?? "Sending…" }
        return item.change.waitsForPhone ? "Sent · confirm in Kel Engage" : "Sent · goes in when Kel Engage opens"
    }
}

struct CaloriesCard: View {
    let calories: TodayStore.Calories

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(calories.total, format: .number.precision(.fractionLength(0)))
                    .font(.largeTitle.bold().monospacedDigit())
                Text(calories.target.map { "of \(Self.number($0)) cal" } ?? "cal").foregroundStyle(.secondary)
                Spacer()
                if let left = calories.left {
                    Text(left >= 0 ? "\(Self.number(left)) left" : "\(Self.number(-left)) over")
                        .font(.headline)
                        .foregroundStyle(left >= 0 ? Color.primary : Color.orange)
                }
            }
            if let target = calories.target, target > 0 {
                ProgressView(value: min(calories.total, target), total: target)
                    .tint(calories.total > target ? .orange : .green)
                    .accessibilityHidden(true)
            }
            if calories.onTheWay > 0 {
                Text("Includes \(Self.number(calories.onTheWay)) cal scanned here and still on the way.").font(.footnote).foregroundStyle(.secondary)
            }
            if calories.isFromEarlierDay {
                Text("Kel Engage hasn't been open today, so meals logged there today aren't counted.").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private static func number(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0))) }
}

struct CheckRow: View {
    let title: String
    let detail: String?
    let isDone: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: isDone ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isDone ? Color.green : Color.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).strikethrough(isDone).foregroundStyle(isDone ? .secondary : .primary)
                    if let detail, !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(.secondary) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)   // the whole row takes the tap, not only the text
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityValue(isDone ? "Done" : "Not done")
        .accessibilityAddTraits(.isButton)
    }
}

/// When Kel Engage last sent its lists: it only does so while it is open.
struct FreshnessFooter: View {
    @Environment(TodayStore.self) private var store
    /// When Today reads the shared store: when that copy was last brought up to date.
    var storeUpdated: Date? = nil

    var body: some View {
        Section {
            #if os(iOS)
            Link(destination: AppSync.webApp) { Label("Open Kel Engage", systemImage: "arrow.up.right.square") }
            #endif
        } footer: {
            if let at = storeUpdated {
                Text("Updated \(at, format: .relative(presentation: .named)) from Kel Engage's shared store. Pull down to refresh.")
            } else if let at = store.snapshot?.atDate {
                Text("Lists as of \(at, format: .relative(presentation: .named)). They update when Kel Engage is open.")
            } else {
                Text("Open Kel Engage once so its lists reach this iPhone.")
            }
        }
    }
}

#Preview("Today") {
    let health = Snapshot.Health(
        today: ISO8601.localDay(), units: "imperial", calories: .init(eaten: 1240, target: 2000), weight: .init(date: "2026-12-20", kg: 99.2),
        plan: [.init(id: "p1", activity: "Jog/walk", detail: "35 min", done: false), .init(id: "p2", activity: "Plank", detail: "3 × 10", done: true)],
        recent: [.init(key: "oatmeal", name: "Oatmeal with berries", calories: 320)])
    let snapshot = Snapshot(
        v: 1, at: "2026-12-22T15:00:00Z", today: ISO8601.localDay(), focus: "", todos: [
            .init(id: "t1", title: "Call the dentist", minutes: 10, project: nil, due: "2026-12-23"), .init(id: "t2", title: "Return library books", minutes: 20, project: nil),
        ], groups: [], waiting: [], health: health)
    let food = ScannedFood(barcode: "0123456789012", name: "Greek yogurt", quantity: "170 g", servings: 1, calories: 100, protein: 17, carbs: 6, fat: 0, date: ISO8601.localDay())
    TodayView(openSettings: {})
        .environment(StoreCopy.preview)
        .environment(TodayStore(snapshot: snapshot, queue: [.init(cid: "a", change: .scannedFood(food), created: .now, nextTry: .now, serverID: "w1")]))
        .environment(UploadStore())
}
