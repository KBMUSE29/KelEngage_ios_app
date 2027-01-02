import SwiftUI

/// What to do now (Kel's layout, 2026-12-30): the day's briefing, calories left, and one list of what's due, the next steps
/// picked, today's training and the Soul practice. Everything else lives in Actions, Mind, Body and Soul.
struct TodayView: View {
    /// Opens another tab (Actions, Body for calories, Soul for the practice).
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

    @State private var shortcut: Shortcut?

    enum Shortcut: Hashable { case briefing, week, review }
    /// Today's lists from the shared store; nil until this iPhone may read it (then the snapshot is used).
    @State private var live = DerivedModel<StoreToday>("today")
    @State private var actions = DerivedModel<ActionsLists>("actions")
    @State private var lists = DerivedModel<Snapshot>("snapshot")
    @State private var review = DerivedModel<WeekReview>("weekReview")
    @State private var briefing = DerivedModel<BriefingData>("briefing")
    @State private var projects = DerivedModel<ProjectsLists>("projects")
    @State private var waiting = DerivedModel<WaitingLists>("waiting")
    @State private var soul = DerivedModel<SoulData>("soul")
    @State private var soulCard = SoulWidgetState.load().card
    @State private var events: [String: [WeekView.Item]] = [:]
    /// The one thing to do now, and the order of the rest. Worked out again when the lists, the minute or Not Now change.
    @State private var now: NowData?
    @State private var memory = DayMemory.shared
    /// Tonight is put aside for the day's list until the page is opened again.
    @State private var showsDay = false
    @State private var isEvening = Evening.isNow()
    @State private var page: Page?
    @AppStorage(Evening.key) private var eveningHour = Evening.standard
    private enum Page: String, Identifiable { case fits, journal; var id: String { rawValue } }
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
                        Button("Open Settings") { AppRouter.shared.sheet = .settings }.buttonStyle(.borderedProminent)
                    }
                } else {
                    list
                }
            }
            .navigationTitle(isTonight ? "Tonight" : "Today")
            .appPage()
            .toolbar {
                if readsStore { ToolbarItem(placement: .topBarTrailing) { Button("Search", systemImage: "magnifyingglass") { AppRouter.shared.sheet = .search } } }
            }
            .sheet(item: $page) { which in
                switch which {
                case .fits: WhatFitsSheet()
                case .journal: JournalWriteView()
                }
            }
            .navigationDestination(item: $shortcut) { place in
                switch place {
                case .briefing: BriefingView()
                case .review: WeeklyReviewView()
                case .week:
                    #if os(iOS)
                    WeekView(todos: todos)
                    #endif
                }
            }
        }
        #if os(iOS)
        .onChange(of: AppRouter.shared.place, initial: true) { openPlace() }
        #endif
    }

    #if os(iOS)
    private func openPlace() {
        guard let place = AppRouter.shared.place else { return }
        AppRouter.shared.place = nil
        AppRouter.shared.sheet = nil
        switch place {
        case .meal: sheet = .meal
        case .addTodo: sheet = .todo
        case .scan: sheet = .scan
        case .review: sheet = nil; shortcut = .review
        case .week: sheet = nil; shortcut = .week
        case .todos: sheet = nil; open(.actions)
        case .voice: if let workout = VoiceBook.shared.toCheck.first { sheet = .voice(workout) }
        }
    }
    #endif

    private var list: some View {
        List {
            if let problem = store.problem {
                Label(problem, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.secondary)
            }
            if isTonight, let lists = actions.lists {
                tonight(lists)
            } else if let item = nowItem, let now {
                // The briefing comes after what to do now.
                Section("Now") { LeavingForEach(items: [item]) { NowCard(item: $0, why: now.pick?.why ?? "", canSkip: now.order.count > 1) { withAnimation { memory.skip(item.id, on: dayToday); think() } } } }
            }
            if !isTonight, let news { briefingRow(news) }
            if !isTonight, news == nil, nowItem == nil { comingUp }
            Section {
                Button { bodySection = .meals; open(.body) } label: {
                    CaloriesCard(calories: store.calories(live: today?.calories))
                        .contentShape(.rect)   // the whole row takes the tap, not only the numbers
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens Body")
                Button("Log Food", systemImage: "fork.knife") { sheet = .meal }
                if readsStore, actions.lists != nil { Button("What Fits?", systemImage: "questionmark.circle") { page = .fits } }
            }
            if reviewIsDue { Section { reviewRow } }
            if !isTonight { doToday }
            if nowItem != nil, news == nil { comingUp }
            if canBeTonight {
                Section {
                    if memory.isClosed(dayToday) { Label("The day is closed. Sleep well.", systemImage: "moon.stars").foregroundStyle(.secondary) }
                    Button(isTonight ? "Show Today’s List" : "Show Tonight", systemImage: isTonight ? "list.bullet" : "moon.stars") { withAnimation { if isTonight { showsDay = true } else { showsDay = false; memory.open() } } }
                }
            }
            followUp
            if uploadStore.usesDeviceToken {
                Section {
                    actionsRow
                    if !reviewIsDue { reviewRow }
                }
            }
            WaitingSavesSection()
            FromWatchSection(sheet: $sheet)
            VoiceWorkoutsSection(sheet: $sheet)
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
        .onAppear { showsDay = false; reload() }
        .task { while !Task.isCancelled { try? await Task.sleep(for: .seconds(60)); think() } }
        .onChange(of: copy.revision, initial: true) {
            live.update(copy: copy)
            actions.update(copy: copy)
            lists.update(copy: copy)
            review.update(copy: copy)
            briefing.update(copy: copy)
            projects.update(copy: copy)
            waiting.update(copy: copy)
            soul.update(copy: copy)
            think()
        }
    }

    // MARK: Now and Tonight

    /// Nil before this iPhone may save: then the day shows as one list.
    private var nowItem: ActionsLists.Item? {
        guard readsStore, storeSave != nil, !isTonight, let id = now?.pick?.id else { return nil }
        return item(id)
    }
    private func item(_ id: String) -> ActionsLists.Item? { actions.lists.flatMap { l in l.next_five.first { $0.id == id } ?? l.all_todos.first { $0.id == id } } }

    private func think() {
        isEvening = Evening.isNow(starts: eveningHour)
        #if os(iOS)
        now = readsStore && copy.isComplete ? copy.now(busy: calendar.busyToday()) : nil
        #endif
    }

    private var canBeTonight: Bool { isEvening && readsStore && storeSave != nil && actions.lists != nil }
    private var isTonight: Bool { canBeTonight && !showsDay && !memory.isClosed(dayToday) }

    private func tonight(_ lists: ActionsLists) -> some View {
        let open = lists.all_todos.filter { ($0.due ?? "9") <= dayToday }.sorted { ($0.due ?? "") < ($1.due ?? "") }
        let soon = lists.all_todos.filter { ($0.due ?? "9") <= tomorrow }, rest = lists.next_five.filter { n in !soon.contains { $0.id == n.id } }
        let event = events[tomorrow]?.first.map { $0.time == "All day" ? $0.title : "\($0.title) at \($0.time)" }
        let canWrite = GoogleAccount.shared.isSignedIn && soul.lists?.allowed == true
        return TonightSections(open: open, choices: soon + rest, practice: soul.lists?.allowed == true ? soul.lists?.practice : nil, prompt: soulCard?.today == dayToday ? soulCard?.prompt : nil,
                               calories: store.calories(live: today?.calories), event: event, write: canWrite ? { page = .journal } : nil) { withAnimation { memory.close(dayToday) } }
    }

    // MARK: Do Today

    private var dayToday: String { ISO8601.localDay() }
    private var tomorrow: String { Days.adding(1, to: dayToday) }

    /// The store's lists are here and this iPhone may read them.
    private var readsStore: Bool { uploadStore.usesDeviceToken && !copy.notAllowed }

    /// To-dos: the store's (or the snapshot's) open to-dos, soonest due first.
    private var todos: [Snapshot.TodoItem] { today?.todos ?? store.snapshot?.todos ?? [] }

    /// Everything to do today in one list: what's due, the next steps picked, training and the Soul practice.
    private var doToday: some View {
        let lists = readsStore ? actions.lists : nil
        let due = todos.filter { ($0.due ?? "9") <= dayToday }
        let next = (lists?.next_five ?? []).filter { item in !due.contains { $0.id == item.id } }
        // Without the shared store there are no picked steps, so undated to-dos fill the list to three.
        let undated = lists == nil ? Array(todos.filter { $0.due == nil }.prefix(max(0, 3 - due.count))) : []
        let shown = Array(due.prefix(Self.most)) + undated
        let plan = today?.plan ?? store.plan()
        let pick = nowItem?.id, mind = readsStore ? copy.ask("mindToday", as: MindToday.self) : nil
        return Section {
            if let text = now?.too_full, pick != nil { Label(text, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange) }
            if let focus = lists?.focus, !focus.isEmpty {
                Button { shortcut = .review } label: {
                    Label(focus, systemImage: "scope").font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens your Weekly Review")
            }
            if let lists, storeSave != nil {
                // The circle checks it off; the words open its details.
                let byID = Dictionary(lists.all_todos.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
                LeavingForEach(items: shown.compactMap { $0.id == pick ? nil : byID[$0.id] }) { ActionRow(item: $0) }
                moreDue(due.count)
                LeavingForEach(items: next.prefix(Self.most).filter { $0.id != pick }) { ActionRow(item: $0, showsProject: true) }
            } else {
                LeavingForEach(items: shown) { todo in todoRow(todo) }
                moreDue(due.count)
                LeavingForEach(items: Array(next.prefix(Self.most))) { item in
                    CheckRow(title: item.title, detail: item.project, isDone: store.isCheckedOff(item.id), leavesAs: item.id) {
                        guard !store.isCheckedOff(item.id) else { return }
                        record(.checkOff(taskID: item.id, title: item.title))
                    }
                }
            }
            ForEach(plan) { trainingRow($0) }
            if let mind, !mind.left.isEmpty { LinkRow(title: mind.left.formatted(.list(type: .and)), detail: "Mind", systemImage: "brain.head.profile") { open(.mind) } }
            practiceRow
            if shown.isEmpty && next.isEmpty && plan.isEmpty { Text("Nothing due. Enjoy the day.").foregroundStyle(.secondary) }
            Button("Add To-Do", systemImage: "plus") { sheet = .todo }
            DoneTodayRows(items: lists?.done ?? [])
        } header: {
            HStack {
                if pick != nil, let now {
                    Text("Then" + (now.then_minutes > 0 ? " · \(DayText.time(now.then_minutes))" : ""))
                } else { Text("Do Today") }
                Spacer()
                if uploadStore.usesDeviceToken {
                    Button("All Actions") { open(.actions) }.font(.subheadline).textCase(nil)
                }
            }
        }
    }

    private static let most = 5
    @ViewBuilder private func moreDue(_ count: Int) -> some View {
        if count > Self.most { Button("\(count - Self.most) More Due") { open(.actions) } }
    }

    private func trainingRow(_ item: Snapshot.Health.PlanItem) -> some View {
        let done = item.done == true || store.isPlanDone(item.id)
        return CheckRow(title: item.activity, detail: ["Training", item.detail ?? ""].filter { !$0.isEmpty }.joined(separator: " · "), isDone: done) {
            if !done {
                record(.planDone(itemID: item.id, title: item.activity, date: ISO8601.localDay()))
            } else if today != nil {
                storeSave?.run(.planUndone(item.id))
            }
        }
        .disabled(done && (storeSave == nil || today == nil || storeSave?.isBusy == true))
        .accessibilityHint(done ? "Marks it not done" : "")
    }

    /// Soul's small practice for the day: ticked here when this iPhone may save it, else it opens Soul.
    @ViewBuilder private var practiceRow: some View {
        if readsStore, let soul = soul.lists, soul.allowed {
            if let practice = soul.practice {
                CheckRow(title: practice.text, detail: "Soul practice", isDone: practice.done) { storeSave?.run(.practice(!practice.done)) }
                    .disabled(storeSave == nil || storeSave?.isBusy == true)
            }
        } else if let lesson = soulCard?.lesson, soulCard?.today == dayToday {
            CheckRow(title: lesson.practice, detail: "Soul practice", isDone: lesson.done) { open(.soul) }.accessibilityHint("Opens Soul")
        }
    }

    /// Only follow-ups that are overdue; all of them are in Actions.
    @ViewBuilder private var followUp: some View {
        let late = readsStore ? ((waiting.lists?.soon ?? []) + (waiting.lists?.later ?? [])).filter(\.overdue) : []
        if !late.isEmpty {
            Section("Follow Up") { ForEach(late) { WaitingRow(row: $0, soon: true) } }
        }
    }

    // MARK: Actions and the Weekly Review

    private var actionsRow: some View {
        let active = projects.lists?.activeCount ?? 0, waits = actions.lists?.waiting ?? 0
        let counts = [Self.count(actions.lists?.todos.total ?? 0, "to-do"), Self.count(active, "project"), waits > 0 ? "\(waits) waiting" : nil].compactMap { $0 }
        return LinkRow(title: "Actions", detail: actions.lists == nil ? nil : counts.joined(separator: " · "), systemImage: "checklist") { open(.actions) }
    }

    private static func count(_ n: Int, _ thing: String) -> String { "\(n) \(thing)\(n == 1 ? "" : "s")" }

    /// Sundays and Mondays, until the week is planned.
    private var reviewIsDue: Bool { readsStore && review.lists.map { $0.plan_day && !$0.planned } == true }
    private var reviewRow: some View {
        let count = review.lists?.count ?? 0
        return LinkRow(title: "Weekly Review", detail: reviewIsDue ? "\(count == 1 ? "1 thing" : "\(count) things") done. Look back, then plan the week." : nil,
                       systemImage: "calendar.badge.checkmark") { shortcut = .review }
    }

    // MARK: Briefing and coming up

    /// Today's newest briefing; without one Coming Up shows instead.
    private var news: BriefingData? {
        guard readsStore, let b = briefing.lists, b.id != nil, let at = b.created.flatMap(BriefingView.time), ISO8601.localDay(at) == dayToday else { return nil }
        return b
    }

    private func briefingRow(_ b: BriefingData) -> some View {
        let event = (events[dayToday] ?? []).first { ($0.end ?? .distantFuture) > .now }
        let attention = b.sections.first { $0.key == "attention" }?.items.first?.text
        let detail = [event.map { $0.time == "All day" ? $0.title : "\($0.title) at \($0.time)" }, attention].compactMap { $0 }.joined(separator: " · ")
        return Section {
            LinkRow(title: b.title.isEmpty ? "Briefing" : b.title, detail: detail.isEmpty ? b.summary : detail, systemImage: "newspaper") { shortcut = .briefing }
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
        let earlier = readsStore && briefing.lists?.id != nil
        if earlier || !todayEvents.isEmpty || !tomorrowEvents.isEmpty || !dueLater.isEmpty {
            Section("Coming Up") {
                ForEach(todayEvents) { EventRow(event: $0, day: "Today") }
                ForEach(tomorrowEvents) { EventRow(event: $0, day: "Tomorrow") }
                ForEach(dueLater.prefix(4)) { item in
                    LabeledContent {
                        Text(item.due == tomorrow ? "Tomorrow" : DayText.short(item.due) ?? item.due).foregroundStyle(.secondary)
                    } label: {
                        Label(item.title, systemImage: "checklist")
                    }
                }
                Button("The Week Ahead", systemImage: "calendar") { shortcut = .week }
                if earlier { Button("Last Briefing", systemImage: "newspaper") { shortcut = .briefing } }
            }
        }
    }

    /// Every open task due soon: the store's lists when they're here (any project step), else the snapshot's.
    private var dueSoon: [Snapshot.DueItem] {
        let snap = (uploadStore.usesDeviceToken && !copy.notAllowed ? lists.lists : nil) ?? store.snapshot
        return (snap?.due_soon ?? []).filter { !store.isCheckedOff($0.id) }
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
        think()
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
                    .font(.largeTitle.bold().monospacedDigit()).lineLimit(1).minimumScaleFactor(0.5).layoutPriority(1)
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

/// A row that opens another page or tab, with what's there in a line below.
struct LinkRow: View {
    let title: String
    var detail: String? = nil
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).foregroundStyle(.primary)
                        if let detail, !detail.isEmpty { Text(detail).font(.callout).foregroundStyle(.secondary).lineLimit(2) }
                    }
                } icon: { Image(systemName: systemImage).foregroundStyle(.indigo) }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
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
            HStack(spacing: 17) {   // lines up with ActionRow, which shares its lists
                Image(systemName: isDone ? "checkmark.circle.fill" : "circle").font(.title3).frame(width: 22)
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
        } footer: {
            if let at = storeUpdated {
                Freshness(at: at)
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
