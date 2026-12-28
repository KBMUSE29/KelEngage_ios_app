import SwiftUI

/// Today at a glance, like Engage web's Snapshot: what's next, what's coming, today's training, calories left and
/// Soul's focus, with the logs a tap away. Everything else lives in Mind, Body and Soul.
struct TodayView: View {
    /// Opens another tab (Body for calories and training, Soul for the focus).
    let open: (AppTab) -> Void
    @State private var sheet: LogSheet?

    /// `logSheets` goes around the page, not inside it: a view never sees the environment its own body sets, and in
    /// build 10 that left every check-off here doing nothing.
    var body: some View {
        TodayPage(open: open, sheet: $sheet).logSheets($sheet)
    }
}

private struct TodayPage: View {
    @Environment(TodayStore.self) private var store
    @Environment(UploadStore.self) private var uploadStore
    #if os(iOS)
    @Environment(AppleCalendarStore.self) private var calendar
    #endif
    @Environment(StoreCopy.self) private var copy
    @Environment(\.storeSave) private var storeSave
    let open: (AppTab) -> Void
    @Binding var sheet: LogSheet?

    @State private var showsSettings = false
    @State private var shortcut: Shortcut?

    enum Shortcut: Hashable { case briefing, snapshot, projects, waiting, week, feedback, review }
    /// Today's lists from the shared store; nil until this iPhone may read it (then the snapshot is used).
    @State private var live = DerivedModel<StoreToday>("today")
    @State private var actions = DerivedModel<ActionsLists>("actions")
    @State private var lists = DerivedModel<Snapshot>("snapshot")
    @State private var review = DerivedModel<WeekReview>("weekReview")
    @State private var soulCard = SoulWidgetState.load().card
    @State private var events: [String: [WeekView.Item]] = [:]
    @AppStorage("bodySection") private var bodySection = BodySection.meals

    var body: some View {
        NavigationStack {
            Group {
                if !uploadStore.isConfigured && store.snapshot == nil {
                    ContentUnavailableView {
                        Label("Not Connected", systemImage: "link")
                    } description: {
                        Text("Pair this iPhone with Kel Engage to see today's calories, training and to-dos.")
                    } actions: {
                        Button("Open Settings") { showsSettings = true }.buttonStyle(.borderedProminent)
                    }
                } else {
                    list
                }
            }
            .navigationTitle("Today")
            .navigationDestination(item: $shortcut) { place in
                switch place {
                case .briefing: BriefingView()
                case .snapshot: SnapshotView()
                case .projects: ProjectsView()
                case .waiting: WaitingView()
                case .feedback: FeedbackView().storeSaving()
                case .review: WeeklyReviewView()
                case .week:
                    #if os(iOS)
                    WeekView(todos: todos)
                    #endif
                }
            }
            .toolbar {
                if uploadStore.usesDeviceToken {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Feedback", systemImage: "exclamationmark.bubble") { shortcut = .feedback }
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Settings", systemImage: "gearshape") { showsSettings = true }
                }
            }
        }
        .sheet(isPresented: $showsSettings) { SettingsView() }
        #if os(iOS)
        .onChange(of: AppRouter.shared.place, initial: true) { openPlace() }
        #endif
    }

    #if os(iOS)
    private func openPlace() {
        guard let place = AppRouter.shared.place else { return }
        AppRouter.shared.place = nil
        showsSettings = false
        switch place {
        case .meal: sheet = .meal
        case .scan: sheet = .scan
        case .review: sheet = nil; shortcut = .review
        }
    }
    #endif

    private var list: some View {
        List {
            if let problem = store.problem {
                Label(problem, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.secondary)
            }
            if uploadStore.usesDeviceToken {
                Section {
                    HStack {
                        TileButton(title: "Briefing", systemImage: "newspaper", tint: .indigo) { shortcut = .briefing }
                        TileButton(title: "Snapshot", systemImage: "list.bullet.rectangle", tint: .indigo) { shortcut = .snapshot }
                        TileButton(title: "Projects", systemImage: "folder", tint: .indigo) { shortcut = .projects }
                        TileButton(title: "Waiting", systemImage: "hourglass", tint: .indigo) { shortcut = .waiting }
                    }
                    .padding(.vertical, 4)
                }
            }
            Section {
                Button { bodySection = .meals; open(.body) } label: {
                    CaloriesCard(calories: store.calories(live: today?.calories))
                        .contentShape(.rect)   // the whole row takes the tap, not only the numbers
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens Body")
                HStack {
                    TileButton(title: "Meal", systemImage: "fork.knife") { sheet = .meal }
                    TileButton(title: "Scan", systemImage: "barcode.viewfinder") { sheet = .scan }
                    TileButton(title: "Weight", systemImage: "scalemass") { sheet = .weight }
                    if storeSave != nil {
                        TileButton(title: "Exercise", systemImage: "figure.strengthtraining.traditional") { sheet = .exercise }
                    }
                }
                .padding(.vertical, 4)
            }
            if let review = review.lists, review.plan_day, !review.planned {
                Section {
                    Button { shortcut = .review } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Weekly Review").font(.headline)
                                Text("\(review.count == 1 ? "1 thing" : "\(review.count) things") done. Look back, then plan the week.").font(.callout).foregroundStyle(.secondary)
                            }
                        } icon: { Image(systemName: "calendar.badge.checkmark").foregroundStyle(.indigo) }
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
            nextUp
            comingUp
            trainingSection
            soulSection
            WaitingSavesSection()
            FromWatchSection(sheet: $sheet)
            MealDraftsSection(sheet: $sheet)
            if !store.queue.isEmpty { onTheWaySection }
            FreshnessFooter(storeUpdated: today == nil ? nil : copy.updatedAt)
        }
        .listSectionSpacing(.compact)
        .exitStage()
        .refreshable {
            async let a: Void = store.refresh()
            async let b: Void = copy.refresh()
            _ = await (a, b)
            reload()
        }
        .task { if uploadStore.usesDeviceToken { await copy.refresh() } }
        .onAppear(perform: reload)
        .onChange(of: copy.revision, initial: true) {
            live.update(copy: copy)
            actions.update(copy: copy)
            lists.update(copy: copy)
            review.update(copy: copy)
        }
    }

    // MARK: Next up and coming up

    private var dayToday: String { ISO8601.localDay() }
    private var tomorrow: String { Days.adding(1, to: dayToday) }

    /// To-dos: the store's (or the snapshot's) open to-dos, soonest due first.
    private var todos: [Snapshot.TodoItem] { today?.todos ?? store.snapshot?.todos ?? [] }

    @ViewBuilder private var nextUp: some View {
        let lists = uploadStore.usesDeviceToken && !copy.notAllowed ? actions.lists : nil
        // Due today or past due first, then undated ones to fill three; dated later ones are in Coming Up.
        let due = todos.filter { ($0.due ?? "9") <= dayToday }
        let shownTodos = Array(due.prefix(5)) + Array(todos.filter { $0.due == nil }.prefix(max(0, 3 - due.count)))
        Section {
            if let focus = lists?.focus, !focus.isEmpty {
                Button { shortcut = .review } label: {
                    Label(focus, systemImage: "scope").font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens your Weekly Review")
            }
            LeavingForEach(items: shownTodos) { todo in todoRow(todo) }
            // A to-do picked for Next Action may already be shown above.
            if let next = lists?.next_five.filter({ item in !shownTodos.contains { $0.id == item.id } }).prefix(3), !next.isEmpty {
                LeavingForEach(items: Array(next)) { item in
                    CheckRow(title: item.title, detail: item.project, isDone: store.isCheckedOff(item.id), leavesAs: item.id) {
                        guard !store.isCheckedOff(item.id) else { return }
                        record(.checkOff(taskID: item.id, title: item.title))
                    }
                }
            }
            if shownTodos.isEmpty && (lists?.next_five.isEmpty ?? true) {
                Text("Nothing due. Enjoy the day.").foregroundStyle(.secondary)
            }
            Button("Add To-Do", systemImage: "plus") { sheet = .todo }
        } header: {
            HStack {
                Text("Next Up")
                Spacer()
                if uploadStore.usesDeviceToken {
                    Button("All") { shortcut = .snapshot }.font(.subheadline).textCase(nil)
                }
            }
        }
    }

    private func todoRow(_ todo: Snapshot.TodoItem) -> some View {
        let done = store.isCheckedOff(todo.id)
        return CheckRow(title: todo.title, detail: Self.detail(todo), isDone: done, leavesAs: todo.id) {
            if let cid = store.checkOffCID(todo.id) {
                Task { await store.cancel(cid) }
            } else if !done {
                record(.checkOff(taskID: todo.id, title: todo.title))
            }
        }
    }

    /// Today's and tomorrow's events, and anything due later this week.
    @ViewBuilder private var comingUp: some View {
        let todayEvents = events[dayToday] ?? [], tomorrowEvents = events[tomorrow] ?? []
        let week = Days.adding(7, to: dayToday)
        let dueLater = dueSoon.filter { $0.due > dayToday && $0.due <= week }
        if !todayEvents.isEmpty || !tomorrowEvents.isEmpty || !dueLater.isEmpty {
            Section("Coming Up") {
                ForEach(todayEvents) { e in eventRow(e, day: "Today") }
                ForEach(tomorrowEvents) { e in eventRow(e, day: "Tomorrow") }
                ForEach(dueLater.prefix(4)) { item in
                    LabeledContent {
                        Text(item.due == tomorrow ? "Tomorrow" : DayText.short(item.due) ?? item.due).foregroundStyle(.secondary)
                    } label: {
                        Label(item.title, systemImage: "checklist")
                    }
                }
                Button("The Week Ahead") { shortcut = .week }
            }
        }
    }

    private func eventRow(_ e: WeekView.Item, day: String) -> some View {
        LabeledContent {
            Text("\(day) · \(e.time)").monospacedDigit().foregroundStyle(.secondary)
        } label: {
            Label(e.title, systemImage: "calendar")
        }
    }

    /// Every open task due soon: the store's lists when they're here (any project step), else the snapshot's.
    private var dueSoon: [Snapshot.DueItem] {
        let snap = (uploadStore.usesDeviceToken && !copy.notAllowed ? lists.lists : nil) ?? store.snapshot
        return (snap?.due_soon ?? []).filter { !store.isCheckedOff($0.id) }
    }

    // MARK: Training and Soul

    @ViewBuilder
    private var trainingSection: some View {
        let plan = today?.plan ?? store.plan()
        if !plan.isEmpty {
            Section {
                ForEach(plan) { item in
                    let done = item.done == true || store.isPlanDone(item.id)
                    CheckRow(title: item.activity, detail: item.detail, isDone: done) {
                        guard !done else { return }
                        record(.planDone(itemID: item.id, title: item.activity, date: ISO8601.localDay()))
                    }
                    .disabled(done)
                }
            } header: {
                HStack {
                    Text("Today's Training")
                    Spacer()
                    Button("Body") { bodySection = .exercise; open(.body) }.font(.subheadline).textCase(nil)
                }
            }
        }
    }

    @ViewBuilder private var soulSection: some View {
        if let card = soulCard, card.lesson != nil || !card.working_on.isEmpty {
            Section {
                Button { open(.soul) } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        if let lesson = card.lesson {
                            Text(lesson.title).font(.headline)
                            Label(lesson.practice, systemImage: lesson.done && card.today == dayToday ? "checkmark.circle.fill" : "circle")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                        if let focus = card.working_on.first {
                            Label(focus, systemImage: "scope").font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens Soul")
            } header: {
                Text("Soul")
            }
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

    @Environment(\.logChange) private var logChange
    private func record(_ change: Change) {
        assert(logChange != nil, "Put logSheets around this view")
        logChange?(change)
    }

    private func reload() {
        soulCard = SoulWidgetState.load().card
        #if os(iOS)
        events = WeekView.events(on: [dayToday, tomorrow], calendar: calendar)
        #endif
    }

    /// The store's lists, when this iPhone may read them and they have loaded.
    private var today: StoreToday? { uploadStore.usesDeviceToken && !copy.notAllowed ? live.lists : nil }

    private static func detail(_ todo: Snapshot.TodoItem) -> String? {
        let today = ISO8601.localDay()
        let due = todo.due.flatMap { d in Days.date(d).map { (d, $0) } }.map { d, date in
            d == today ? "Due today" : (d < today ? "Past due · " : "Due ") + date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        }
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
    /// The to-do this row is, if it leaves the list when it's checked off.
    var leavesAs: String? = nil
    let action: () -> Void
    @Environment(\.checkedOff) private var checkedOff
    @Environment(\.isCrossedOut) private var isCrossedOut

    var body: some View {
        let isDone = isDone || isCrossedOut
        Button {
            if let leavesAs, !isDone { checkedOff?(leavesAs) }
            action()
        } label: {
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
    TodayView(open: { _ in })
        .environment(StoreCopy.preview)
        .environment(TodayStore(snapshot: snapshot, queue: [.init(cid: "a", change: .scannedFood(food), created: .now, nextTry: .now, serverID: "w1")]))
        .environment(UploadStore())
}
