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

/// The Actions tab (Kel's layout, 2026-12-30): one page with the to-dos first, then Next Action, the projects and who Kel is
/// waiting on. It took the place of Snapshot, To-dos and Waiting.
struct ActionsTab: View {
    var body: some View { NavigationStack { ActionsView() } }
}

struct ActionsView: View {
    @State private var model = DerivedModel<ActionsLists>("actions")

    var body: some View {
        StoreGate(model: model) { ActionsPage(lists: $0) }.navigationTitle("Actions").appPage()
    }
}

private struct ActionsPage: View {
    @Environment(StoreCopy.self) private var copy
    @Environment(\.storeSave) private var save
    let lists: ActionsLists
    @State private var projects = DerivedModel<ProjectsLists>("projects")
    @State private var waiting = DerivedModel<WaitingLists>("waiting")
    @State private var search = ""
    /// Show All opens the whole to-do list in place.
    @State private var showsAll = false
    @State private var showLater = false
    @State private var filter = TodoFilter.all
    @AppStorage("actionsDueFirst") private var dueFirst = true
    @State private var sheet: Sheet?
    @State private var link: Link?
    @State private var todoDrag = DraggedOrder()
    @State private var nextDrag = DraggedOrder()
    @State private var projectDrag = DraggedOrder()
    @State private var waitingDrag = DraggedOrder()

    private enum Sheet: String, Identifiable { case add, next, project; var id: String { rawValue } }
    private enum Link: Hashable { case projects, history }
    static let few = 5

    private var isSearching: Bool { !search.trimmingCharacters(in: .whitespaces).isEmpty }
    /// Every word, in any order, as Engage web searches.
    private func matches(_ text: String?...) -> Bool {
        let all = text.compactMap { $0 }.joined(separator: " ")
        return search.split(separator: " ").allSatisfy { all.localizedStandardContains($0) }
    }

    var body: some View {
        let open = projects.lists?.active ?? [], people = waitingOn
        List {
            if lists.read_only { ReadOnlyBanner() }
            if isSearching {
                let found = open.filter { matches($0.name, $0.line) }, waits = people.filter { matches($0.person, $0.task, $0.project) }
                let todos = ordered.filter { matches($0.title) }
                if found.isEmpty && waits.isEmpty && todos.isEmpty { Text("Nothing matches “\(search)”.").foregroundStyle(.secondary) }
                if !todos.isEmpty { Section("To-dos") { LeavingForEach(items: todos) { ActionRow(item: $0) } } }
                if !found.isEmpty { Section("Projects") { ForEach(found) { projectRow($0, open) } } }
                if !waits.isEmpty { Section("Waiting") { ForEach(waits) { WaitingRow(row: $0, soon: false) } } }
            } else {
                if showsAll, !lists.all_todos.isEmpty {
                    Section { TodoFilterRow(todos: lists.all_todos, filter: $filter).listRowBackground(Color.clear).listRowInsets(EdgeInsets()) }
                }
                todoSection
                nextSection
                projectSection(open)
                if !people.isEmpty {
                    Section("Waiting · \(people.count)") {
                        let soon = Set(waiting.lists?.soon.map(\.id) ?? [])
                        ForEach(waitingDrag.sorted(people)) { WaitingRow(row: $0, soon: soon.contains($0.id)) }
                            .draggable(people.map(\.id), move: dragging { move, save in
                                let was = people.map(\.id)
                                waitingDrag.save(move.shown, .waitingOrder(move.shown, was: was), undo: .waitingOrder(was, was: move.shown), with: save)
                            })
                    }
                }
            }
            StoreFooter()
        }
        .listSectionSpacing(.compact)
        .searchable(text: $search, prompt: "Search actions")
        .onChange(of: copy.revision, initial: true) { projects.update(copy: copy); waiting.update(copy: copy) }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu("More", systemImage: "ellipsis.circle") {
                    Picker("Sort To-Dos", selection: $dueFirst) {
                        Text("Soonest Due First").tag(true)
                        Text("My Order").tag(false)
                    }
                    .pickerStyle(.inline)
                    if save != nil {
                        Button("New Project", systemImage: "folder.badge.plus") { sheet = .project }
                    }
                    Button("History", systemImage: "clock.arrow.circlepath") { link = .history }
                }
                .menuOrder(.fixed)
            }
        }
        .navigationDestination(item: $link) { place in
            switch place {
            case .projects: ProjectsView()
            case .history: HistoryView()
            }
        }
        .sheet(item: $sheet) { which in
            switch which {
            case .add: AddTaskSheet()
            case .next: NextActionPicker()
            case .project: ProjectFormSheet()
            }
        }
    }

    private var ordered: [ActionsLists.Item] {
        let byID = Dictionary(lists.all_todos.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return todoDrag.sorted((dueFirst ? lists.due_first : lists.my_order).compactMap { byID[$0] })
    }

    private var waitingOn: [WaitingLists.Row] {
        guard let all = waiting.lists else { return [] }
        let byID = Dictionary((all.soon + all.later).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return all.order.compactMap { byID[$0] }
    }

    /// Nil while nothing can be saved, so no row lifts.
    private func dragging(_ move: @escaping (ListMove, StoreSaveAction) -> Void) -> ((ListMove) -> Void)? {
        guard let save, !save.isBusy else { return nil }
        return { move($0, save) }
    }

    /// A to-do that's dragged stays where it's put, so the list goes to Kel's order, starting from what showed.
    private func moveTodo(_ move: ListMove, _ save: StoreSaveAction) {
        let items = Dictionary(lists.all_todos.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let old = Priority(saved: items[move.id]?.priority), priority = move.priority { Priority(saved: items[$0]?.priority) }
        let was = lists.all_todos.map(\.id), ids = move.whole(ordered.map(\.id))
        todoDrag.save(ids, .todosMoved(ids, was: was, item: move.id, priority: priority), undo: .todosMoved(was, was: ids, item: move.id, priority: old), with: save)
        dueFirst = false
    }

    // MARK: Its lists

    @ViewBuilder private var todoSection: some View {
        let shown = showsAll ? ordered.filter(filter.keeps) : Array(ordered.prefix(Self.few))
        Section {
            if shown.isEmpty { Text(showsAll && filter != .all ? "No to-dos match." : "No to-dos.").foregroundStyle(.secondary) }
            LeavingForEach(items: shown, move: dragging(moveTodo)) { ActionRow(item: $0) }
            if let save { Button("Add To-Do", systemImage: "plus") { sheet = .add }; pastDue(save) }
            if showsAll, !lists.later.isEmpty {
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
        } header: {
            SectionHeader("To-dos · \(lists.todos.total)", button: canOpen ? (showsAll ? "Show Fewer" : "Show All") : nil) {
                withAnimation { showsAll.toggle(); filter = .all }
            }
        } footer: {
            if showsAll, !lists.todos_time.isEmpty { Text(DayText.sentence(lists.todos_time)) }
        }
    }

    private var canOpen: Bool { showsAll || lists.all_todos.count > Self.few || !lists.later.isEmpty }

    /// Everything past due moved to today, only when something is.
    @ViewBuilder private func pastDue(_ save: StoreSaveAction) -> some View {
        let today = ISO8601.localDay()
        let late = Dictionary(lists.all_todos.compactMap { t in t.due.flatMap { $0 < today ? (t.id, $0) : nil } }, uniquingKeysWith: { a, _ in a })
        if !late.isEmpty {
            Button("Move \(late.count) Past Due to Today", systemImage: "calendar.badge.exclamationmark") { save.run(.overdueToday, undo: .overdueUndo(late, movedTo: today)) }
                .disabled(save.isBusy)
        }
    }

    /// The steps Kel picked; swipe left takes one off.
    @ViewBuilder private var nextSection: some View {
        if !lists.next_five.isEmpty || save != nil {
            Section {
                if lists.next_five.isEmpty { Text("Pick up to seven things to do next.").foregroundStyle(.secondary) }
                LeavingForEach(items: nextDrag.sorted(lists.next_five), move: dragging { move, save in
                    let was = lists.next_five.map(\.id), ids = move.whole(was)
                    nextDrag.save(ids, .nextSet(ids, was: was), undo: .nextSet(was, was: ids), with: save)
                }) { item in
                    ActionRow(item: item, showsProject: true)
                        .swipeActions(edge: .trailing) {
                            if let save { Button("Take Off", systemImage: "minus.circle") { save.run(.next(item.id, false), undo: .next(item.id, true)) }.tint(.gray) }
                        }
                }
            } header: {
                SectionHeader("Next Action", button: save == nil ? nil : "Choose") { sheet = .next }
            }
        }
    }

    private func projectSection(_ open: [ProjectsLists.Project]) -> some View {
        Section {
            if open.isEmpty { Text("No active projects.").foregroundStyle(.secondary) }
            let few = Array(projectDrag.sorted(open).prefix(Self.few))
            ForEach(few) { projectRow($0, projectDrag.sorted(open)) }
                .draggable(few.map(\.id), move: dragging { move, save in
                    let was = open.map(\.id), ids = move.whole(was)
                    projectDrag.save(ids, .allProjectsOrder(ids, was: was), undo: .allProjectsOrder(was, was: ids), with: save)
                })
        } header: {
            SectionHeader("Projects · \(open.count)", button: "Show All") { link = .projects }
        }
    }

    private func projectRow(_ project: ProjectsLists.Project, _ open: [ProjectsLists.Project]) -> some View {
        NavigationLink { ProjectView(id: project.id, name: project.name) } label: {
            ProjectLine(project: project, number: "\((open.firstIndex(of: project) ?? 0) + 1)", showsProgress: true, isThisWeek: lists.projects.contains { $0.projects.contains { $0.id == project.id && $0.week } })
        }
    }
}

/// A section's title with a small button beside it.
struct SectionHeader: View {
    let title: String
    var button: String?
    let action: () -> Void

    init(_ title: String, button: String?, action: @escaping () -> Void) {
        self.title = title
        self.button = button
        self.action = action
    }

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            if let button { Button(button, action: action).font(.subheadline).textCase(nil) }
        }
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

struct ActionRow: View {
    let item: ActionsLists.Item
    var showsProject = false
    @Environment(\.isCrossedOut) private var isCrossedOut
    @Environment(\.storeSave) private var save
    private var priority: Priority { Priority(saved: item.priority) }

    var body: some View {
        HStack(spacing: 6) {
            CheckOffCircle(id: item.id, title: item.title)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    PriorityMark(priority: priority)
                    Text(item.title).strikethrough(isCrossedOut).foregroundStyle(isCrossedOut ? .secondary : .primary)
                }
                if showsProject, let project = item.project, !project.isEmpty {
                    Text(project).font(.caption).foregroundStyle(.secondary)
                }
                ActionMeta(item: item)
            }
            .opensTask(item.id)
        }
        .checkOffSwipe(item.id, isDone: isCrossedOut)
        .contextMenu {
            // A project's steps go by their plan's order instead.
            if let save, item.project == nil, !isCrossedOut { PriorityMenu(priority: priority) { save.run(.taskPriority(item.id, $0), undo: .taskPriority(item.id, priority)) } }
        }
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
