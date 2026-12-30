import SwiftUI

/// Works out one screen's lists from the store copy with Kel Engage's rules (`KEPhone.<name>` in derive-actions.js),
/// again only when the copy or the day changes.
@Observable
final class DerivedModel<T: Decodable> {
    private(set) var lists: T?
    private(set) var error: String?
    @ObservationIgnored private let name: String
    @ObservationIgnored private let arg: String?
    @ObservationIgnored private var key: (Int, String)?

    init(_ name: String, arg: String? = nil) {
        self.name = name
        self.arg = arg
    }

    func update(copy: StoreCopy, today: String = ISO8601.localDay()) {
        guard key.map({ $0 != (copy.revision, today) }) ?? true else { return }
        key = (copy.revision, today)
        guard copy.isComplete else { lists = nil; return }
        do {
            lists = try Rules.shared.derive(name, state: copy.state(), revision: copy.revision, today: today, arg: arg, as: T.self)
            error = nil
        } catch {
            lists = nil
            self.error = error.localizedDescription
        }
    }
}

/// Snapshot (IPHONE_PLAN §10, order 1), read only: Next Action, the to-dos, and each group's next actions or projects,
/// as the web app's Snapshot shows them. After the switch (S-4) a swipe checks off; before it, changes are made in the web app.
struct SnapshotView: View {
    @Environment(StoreCopy.self) private var copy
    @State private var model = DerivedModel<ActionsLists>("actions")
    @AppStorage("snapshotView") private var view = SnapshotMode.projects
    @State private var picking = false

    enum SnapshotMode: String, CaseIterable { case projects = "Projects", tasks = "Tasks" }

    var body: some View {
        StoreGate(model: model) { lists in
            List {
                if lists.read_only { ReadOnlyBanner() }
                if !lists.focus.isEmpty {
                    Section { Label(lists.focus, systemImage: "scope").font(.callout) } header: { Text("This week's focus") }
                }
                Section {
                    NavigationLink { WeeklyReviewView() } label: { Label("Weekly Review", systemImage: "calendar.badge.checkmark") }
                    NavigationLink { HistoryView() } label: { Label("History", systemImage: "clock.arrow.circlepath") }
                }
                if lists.waiting > 0 {
                    Section {
                        NavigationLink { WaitingView() } label: {
                            LabeledContent("Waiting") {
                                Text("\(lists.waiting)") + (lists.follow_ups > 0 ? Text(" · \(lists.follow_ups) overdue").foregroundStyle(.orange) : Text(""))
                            }
                        }
                    }
                }
                NextActionSection(items: lists.next_five) { picking = true }
                Section {
                    Picker("Show", selection: $view) { ForEach(SnapshotMode.allCases, id: \.self) { Text($0.rawValue) } }
                        .pickerStyle(.segmented)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                }
                if view == .tasks { tasks(lists) } else { projects(lists) }
                DoneTodaySection(items: lists.done ?? [])
                StoreFooter()
            }
        }
        .navigationTitle("Snapshot")
        .appPage()
        .sheet(isPresented: $picking) { NextActionPicker() }
    }

    @ViewBuilder
    private func tasks(_ lists: ActionsLists) -> some View {
        Section {
            if lists.todos.top.isEmpty { Text("No to-dos.").foregroundStyle(.secondary) }
            LeavingForEach(items: lists.todos.top) { ActionRow(item: $0) }
            if lists.todos.total > 0 || !lists.later.isEmpty {
                NavigationLink { TodosView() } label: { Text("All \(lists.todos.total)" + (lists.later.isEmpty ? "" : " · \(lists.later.count) later")) }
            }
        } header: {
            TodosHeader(lists: lists)
        }
        ForEach(lists.groups) { group in
            Section {
                if group.items.isEmpty { Text("No next actions in \(group.name).").foregroundStyle(.secondary) }
                LeavingForEach(items: group.items) { ActionRow(item: $0, showsProject: true) }
            } header: {
                Text(group.name) + Text(group.total > group.items.count ? "  ·  all \(group.total)" : "")
            }
        }
    }

    @ViewBuilder
    private func projects(_ lists: ActionsLists) -> some View {
        Section {
            NavigationLink { TodosView() } label: {
                LabeledContent("To-dos", value: "\(lists.todos.total)")
            }
            NavigationLink { ProjectsView() } label: { Text("All Projects") }
        } footer: {
            if lists.past_due + lists.due_today > 0 { TodosHeader(lists: lists, short: true) }
        }
        ForEach(lists.projects) { group in
            Section(group.name) {
                ForEach(group.projects) { project in
                    NavigationLink { ProjectView(id: project.id, name: project.name) } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(project.name).font(.headline)
                            if project.week { Text("THIS WEEK").font(.caption2.weight(.semibold)).foregroundStyle(.tint) }
                            Spacer()
                            if project.open > project.steps.count { Text("\(project.open) open").font(.caption).foregroundStyle(.secondary) }
                        }
                        if project.steps.isEmpty {
                            Text(project.waiting ? "Waiting on someone" : "No open steps").font(.subheadline).foregroundStyle(.secondary)
                        }
                        ForEach(project.steps) { step in
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text("•").foregroundStyle(.secondary).accessibilityHidden(true)   // not a circle: it can't be checked off here
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(step.title).font(.subheadline)
                                    ActionMeta(item: step)
                                }
                            }
                        }
                    }
                    .padding(.vertical, 2)
                    }
                }
            }
        }
    }
}

/// All open to-dos, in Kel's order or soonest due first, with the repeating ones that come back later.
struct TodosView: View {
    @Environment(StoreCopy.self) private var copy
    @State private var model = DerivedModel<ActionsLists>("actions")
    @State private var search = ""
    @State private var showLater = false
    @AppStorage("todosDueFirst") private var dueFirst = false
    @State private var filter = TodoFilter.all
    @State private var reordering = false

    var body: some View {
        StoreGate(model: model) { lists in
            let list = ordered(lists).filter { filter.keeps($0) && (search.isEmpty || $0.title.localizedStandardContains(search)) }
            List {
                if lists.read_only { ReadOnlyBanner() }
                Section {
                    if !lists.all_todos.isEmpty { TodoFilterRow(todos: lists.all_todos, filter: $filter) }
                    if lists.all_todos.contains(where: { $0.due != nil }) { Toggle("Soonest due first", isOn: $dueFirst) }
                    TodoOrderButtons(todos: lists.all_todos) { reordering = true }
                } footer: {
                    if !lists.todos_time.isEmpty { Text(lists.todos_time) }
                }
                Section {
                    if list.isEmpty { Text(search.isEmpty && filter == .all ? "No to-dos." : "No to-dos match.").foregroundStyle(.secondary) }
                    LeavingForEach(items: list) { ActionRow(item: $0) }
                } header: {
                    TodosHeader(lists: lists)
                }
                DoneTodaySection(items: lists.done ?? [])
                if !lists.later.isEmpty {
                    Section {
                        DisclosureGroup("\(lists.later.count) repeating to-do\(lists.later.count == 1 ? "" : "s") hidden until due", isExpanded: $showLater) {
                            ForEach(lists.later) { item in
                                LabeledContent {
                                    Text(item.hidden_until.flatMap(DayText.short) ?? "")
                                } label: {
                                    Text(item.title)
                                    if let every = item.repeat { Text(every) }
                                }
                            }
                        }
                    }
                }
                StoreFooter()
            }
            .searchable(text: $search, prompt: "Search to-dos")
        }
        .navigationTitle("To-dos")
        .appPage()
        .sheet(isPresented: $reordering) {
            ReorderSheet(title: "Reorder To-Dos", rows: (model.lists?.all_todos ?? []).map { .init(id: $0.id, title: $0.title) }) { .todosOrder($0, was: $1) }
        }
    }

    private func ordered(_ lists: ActionsLists) -> [ActionsLists.Item] {
        guard dueFirst else { return lists.all_todos }
        let byID = Dictionary(lists.all_todos.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return lists.due_first.compactMap { byID[$0] }
    }
}

/// Which to-dos show: all, the web's Quick and Due soon, or one place.
enum TodoFilter: Hashable {
    case all, quick, soon, place(String)

    func keeps(_ item: ActionsLists.Item) -> Bool {
        switch self {
        case .all: true
        case .quick: item.quick == true
        case .soon: item.soon == true
        // A to-do with no place can be done anywhere.
        case .place(let place): item.places.isEmpty || item.places.contains(place)
        }
    }
}

private struct TodoFilterRow: View {
    let todos: [ActionsLists.Item]
    @Binding var filter: TodoFilter

    var body: some View {
        let places = Set(todos.flatMap(\.places)).sorted()
        ChipRow(options: [(TodoFilter.all, "All"), (.quick, "Quick · \(count(.quick))"), (.soon, "Due Soon · \(count(.soon))")] + places.map { (.place($0), $0.capitalized) },
                isOn: { $0 == filter }, tap: { filter = $0 == filter ? .all : $0 })
    }

    private func count(_ f: TodoFilter) -> Int { todos.count(where: f.keeps) }
}

/// Reorder, and everything past due moved to today.
private struct TodoOrderButtons: View {
    @Environment(\.storeSave) private var save
    let todos: [ActionsLists.Item]
    let reorder: () -> Void

    var body: some View {
        if let save {
            let today = ISO8601.localDay()
            let late = Dictionary(todos.compactMap { t in t.due.flatMap { $0 < today ? (t.id, $0) : nil } }, uniquingKeysWith: { a, _ in a })
            if !late.isEmpty {
                Button("Move \(late.count) Past Due to Today", systemImage: "calendar.badge.exclamationmark") { save.run(.overdueToday, undo: .overdueUndo(late, movedTo: today)) }
                    .disabled(save.isBusy)
            }
            if todos.count > 1 { Button("Reorder", systemImage: "arrow.up.arrow.down", action: reorder) }
        }
    }
}

/// Next Action with a way to choose what's in it; swipe left takes one off.
private struct NextActionSection: View {
    @Environment(\.storeSave) private var save
    let items: [ActionsLists.Item]
    let choose: () -> Void

    var body: some View {
        if !items.isEmpty || save != nil {
            Section {
                if items.isEmpty { Text("Pick up to seven things to do next.").foregroundStyle(.secondary) }
                LeavingForEach(items: items) { item in
                    ActionRow(item: item, showsProject: true)
                        .swipeActions(edge: .trailing) {
                            if let save { Button("Take Off", systemImage: "minus.circle") { save.run(.next(item.id, false), undo: .next(item.id, true)) }.tint(.gray) }
                        }
                }
            } header: {
                HStack {
                    Text("Next Action")
                    Spacer()
                    if save != nil { Button("Choose", action: choose).font(.subheadline).textCase(nil) }
                }
            }
        }
    }
}

// MARK: - Pieces

/// Shows the screen once the store copy is loaded and the rules have run; otherwise says why not.
struct StoreGate<T: Decodable, Content: View>: View {
    @Environment(StoreCopy.self) private var copy
    @Environment(UploadStore.self) private var uploadStore
    let model: DerivedModel<T>
    @ViewBuilder let content: (T) -> Content

    var body: some View {
        Group {
            if let lists = model.lists {
                content(lists).exitStage()
            } else if copy.notAllowed {
                ContentUnavailableView {
                    Label("Not Allowed Yet", systemImage: "lock")
                } description: {
                    Text("In Kel Engage on claude.ai, open Settings › App and allow this iPhone to read your lists.")
                } actions: {
                    Button("Check Again") { Task { await copy.refresh() } }
                }
            } else if !uploadStore.usesDeviceToken {
                ContentUnavailableView("Pair This iPhone", systemImage: "link",
                                       description: Text("Pair with a code in Settings to read your lists here."))
            } else if let error = model.error ?? (Rules.shared.isAvailable ? nil : Rules.shared.loadError) {
                ContentUnavailableView("Can't Show the Lists", systemImage: "exclamationmark.triangle", description: Text(error))
            } else if let problem = copy.problem, copy.docs.isEmpty {
                ContentUnavailableView {
                    Label("Couldn't Load", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(problem)
                } actions: {
                    Button("Try Again") { Task { await copy.refresh() } }
                }
            } else {
                ProgressView("Loading your lists…")
            }
        }
        .refreshable { await copy.refresh() }
        .task { await copy.refresh() }
        .onChange(of: copy.revision, initial: true) { model.update(copy: copy) }
        .storeSaving()
    }
}

struct TodosHeader: View {
    let lists: ActionsLists
    var short = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if !short { Text("To-dos" + (lists.done_today > 0 ? " · \(lists.done_today) done today" : "")) }
            if lists.past_due + lists.due_today > 0 {
                HStack(spacing: 8) {
                    if lists.past_due > 0 { Text("\(lists.past_due) PAST DUE").foregroundStyle(.red) }
                    if lists.due_today > 0 { Text("\(lists.due_today) DUE TODAY") }
                }
                .font(.caption.weight(.semibold))
            }
        }
    }
}

struct ActionRow: View {
    let item: ActionsLists.Item
    var showsProject = false
    @Environment(\.isCrossedOut) private var isCrossedOut

    var body: some View {
        HStack(spacing: 6) {
            CheckOffCircle(id: item.id, title: item.title)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).strikethrough(isCrossedOut).foregroundStyle(isCrossedOut ? .secondary : .primary)
                if showsProject, let project = item.project, !project.isEmpty {
                    Text(project).font(.caption).foregroundStyle(.secondary)
                }
                ActionMeta(item: item)
            }
            .opensTask(item.id)
        }
        .checkOffSwipe(item.id, isDone: isCrossedOut)
    }
}

/// Due day, time and places, the way the web app's rows show them.
struct ActionMeta: View {
    let item: ActionsLists.Item
    var today = ISO8601.localDay()

    var body: some View {
        let parts = [item.minutes.map(DayText.minutes), item.places.isEmpty ? nil : item.places.map(\.capitalized).joined(separator: ", "), item.repeat]
            .compactMap { $0 }
        if item.due != nil || !parts.isEmpty {
            HStack(spacing: 6) {
                if let due = item.due {
                    Text(due < today ? "Past due · \(DayText.short(due) ?? due)" : due == today ? "Today" : DayText.short(due) ?? due)
                        .foregroundStyle(due < today ? .red : due == today ? .orange : .secondary)
                }
                if !parts.isEmpty { Text(parts.joined(separator: " · ")).foregroundStyle(.secondary) }
            }
            .font(.caption)
        }
        if let next = item.next, !next.isEmpty {
            HStack(spacing: 4) { Image(systemName: "checklist"); Text(next).lineLimit(1) }
                .font(.caption).foregroundStyle(.secondary).accessibilityElement(children: .ignore).accessibilityLabel("Next item: \(next)")
        }
    }
}

struct ReadOnlyBanner: View {
    var body: some View {
        Label("Your lists were saved by a newer Kel Engage. Update this app to see everything correctly.", systemImage: "arrow.down.app")
            .font(.footnote)
            .foregroundStyle(.orange)
    }
}

struct StoreFooter: View {
    @Environment(StoreCopy.self) private var copy
    /// False on screens with nothing to swipe (Body, Mind, Briefing): they only say when the copy was updated.
    var saves = true

    var body: some View {
        Section {
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                if !saves {
                    EmptyView()
                } else if copy.isSwitched {
                    Text("Swipe right to check off. Waiting items: swipe for Received, Nudged and Snooze.")
                } else {
                    Text("Read only on iPhone for now: make changes in Kel Engage on claude.ai, or add a to-do from Today.")
                }
                if let at = copy.updatedAt { Text("Updated \(at, format: .relative(presentation: .named)).") }
                if let problem = copy.problem { Text(problem).foregroundStyle(.orange) }
            }
        }
    }
}

enum DayText {
    /// "Mon, Dec 22" from YYYY-MM-DD, in the phone's own calendar.
    static func short(_ day: String) -> String? {
        date(day)?.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }
    static func date(_ day: String) -> Date? {
        let p = day.split(separator: "-").compactMap { Int($0) }
        return p.count == 3 ? Calendar.current.date(from: DateComponents(year: p[0], month: p[1], day: p[2])) : nil
    }

    /// "3 STEPS LEFT · 1 H" (the web app's capitals) as "3 steps left · 1 h".
    static func sentence(_ text: String) -> String {
        let lower = text.lowercased()
        return lower.prefix(1).uppercased() + lower.dropFirst()
    }

    static func minutes(_ m: Double) -> String {
        m >= 60 ? (m.truncatingRemainder(dividingBy: 60) == 0 ? "\(Int(m / 60)) h" : String(format: "%.1f h", m / 60)) : "\(Int(m)) min"
    }
}
