import SwiftUI

/// Projects (IPHONE_PLAN §10, order 1), read only: each group's projects in priority order with their next action, as
/// the web app's Projects tab shows them, filtered Active, Quiet, Parked or Done.
struct ProjectsView: View {
    @State private var model = DerivedModel<ProjectsLists>("projects")
    @State private var search = ""
    @AppStorage("projectsFilter") private var filter = Filter.active
    @State private var adding = false
    @State private var reordering: ProjectsLists.Group?

    enum Filter: String, CaseIterable { case active = "Active", quiet = "Quiet", parked = "Parked", done = "Done" }

    var body: some View {
        StoreGate(model: model) { lists in
            let groups = shown(lists)
            List {
                if lists.read_only { ReadOnlyBanner() }
                Section {
                    Picker("Show", selection: $filter) { ForEach(Filter.allCases, id: \.self) { Text($0.rawValue) } }
                        .pickerStyle(.segmented)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                }
                NewProjectButton { adding = true }
                if groups.isEmpty {
                    Text(search.isEmpty ? "No \(filter.rawValue.lowercased()) projects." : "No projects match “\(search)”.")
                        .foregroundStyle(.secondary)
                }
                ForEach(groups, id: \.0.id) { group, projects in
                    Section {
                        ForEach(Array(projects.enumerated()), id: \.element.id) { k, project in
                            NavigationLink { ProjectView(id: project.id, name: project.name) } label: {
                                ProjectLine(project: project, number: number(project, k))
                            }
                        }
                    } header: {
                        HStack {
                            Text(group.name)
                            Spacer()
                            if filter == .active, search.isEmpty, projects.count > 1 { ReorderButton { reordering = .init(id: group.id, name: group.name, projects: projects) } }
                        }
                    }
                }
                StoreFooter()
            }
            .searchable(text: $search, prompt: "Search projects")
        }
        .navigationTitle("Projects")
        .appPage()
        .sheet(isPresented: $adding) { ProjectFormSheet() }
        .sheet(item: $reordering) { group in
            ReorderSheet(title: "Reorder \(group.name)", rows: group.projects.map { .init(id: $0.id, title: $0.name) }) { .projectsOrder(group.id, $0, was: $1) }
        }
    }

    /// The web app's filters: Quiet is any project with nothing checked off for two weeks or more.
    private func shown(_ lists: ProjectsLists) -> [(ProjectsLists.Group, [ProjectsLists.Project])] {
        lists.groups.compactMap { group in
            var list = group.projects.filter { p in
                switch filter {
                case .quiet: p.quiet > 0
                case .active: !["parked", "done", "archived"].contains(p.status)
                case .parked: p.status == "parked"
                case .done: p.status == "done"
                }
            }
            if filter == .done { list.sort { ($0.closed ?? "") > ($1.closed ?? "") } }
            list = list.filter { search.isEmpty || $0.name.localizedStandardContains(search) }
            return list.isEmpty ? nil : (group, list)
        }
    }

    /// Active: the place in the group (1, 2, 3… from the top). Otherwise the priority, or a tick when done.
    private func number(_ p: ProjectsLists.Project, _ k: Int) -> String {
        if p.status == "done" { return "✓" }
        if filter == .active { return "\(k + 1)" }
        return p.priority == p.priority.rounded() ? "\(Int(p.priority))" : "\(p.priority)"
    }
}

private struct NewProjectButton: View {
    @Environment(\.storeSave) private var save
    let action: () -> Void
    var body: some View { if save != nil { Section { Button("New Project", systemImage: "folder.badge.plus", action: action) } } }
}

private struct ReorderButton: View {
    @Environment(\.storeSave) private var save
    let action: () -> Void
    var body: some View { if save != nil { Button("Reorder", action: action).font(.subheadline).textCase(nil) } }
}

struct ProjectLine: View {
    let project: ProjectsLists.Project
    let number: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(number).font(.callout.monospacedDigit()).foregroundStyle(.secondary).frame(minWidth: 18, alignment: .trailing)
            VStack(alignment: .leading, spacing: 3) {
                Text(project.name).font(.headline)
                Text(line).font(.subheadline)
                    .foregroundStyle(project.tone == "amber" ? AnyShapeStyle(.orange) : project.tone == "muted" ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.secondary))
                if let pct = project.pct {
                    ProgressView(value: pct, total: 100)
                        .accessibilityLabel("\(project.done) of \(project.total) steps done")
                }
                if project.quiet > 0 {
                    Text("QUIET \(project.quiet) \(project.quiet == 1 ? "WEEK" : "WEEKS")").font(.caption2.weight(.semibold)).foregroundStyle(.orange)
                }
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 2) {
                if let m = project.minutes { Text(DayText.minutes(m)) }
                if project.left > 0 { Text("\(project.left) left") }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    private var line: String {
        if project.status == "done", let day = project.closed { return "Closed \(DayText.short(day) ?? day)" }
        return project.line
    }
}

/// One project's page: who it belongs to, how far along it is, and its plan, step by step.
struct ProjectView: View {
    let id: String
    let name: String
    @State private var model: DerivedModel<ProjectPage?>
    @AppStorage("planHideDone") private var hideDone = false
    @State private var sheet: Sheet?

    private enum Sheet: String, Identifiable { case edit, add, reorder; var id: String { rawValue } }

    init(id: String, name: String) {
        self.id = id
        self.name = name
        _model = State(initialValue: DerivedModel<ProjectPage?>("project", arg: id))
    }

    var body: some View {
        StoreGate(model: model) { page in
            if let page {
                List {
                    Section {
                        header(page)
                        NavigationLink { DesignView(id: id) } label: { Label("Design", systemImage: "doc.text") }
                    }
                    ProjectActions(page: page) { sheet = .edit }
                    Section {
                        if page.done > 0 { Toggle("Hide done steps (\(page.done))", isOn: $hideDone) }
                    } footer: {
                        VStack(alignment: .leading, spacing: 2) {
                            if !page.time_left.isEmpty { Text(DayText.sentence(page.time_left)) }
                            if !page.time_done.isEmpty { Text(DayText.sentence(page.time_done)) }
                        }
                    }
                    Section {
                        let steps = page.plan.filter { !(hideDone && $0.status == "done") }
                        if page.plan.isEmpty { Text("The plan is empty.").foregroundStyle(.secondary) }
                        else if steps.isEmpty { Text("Every step is done.").foregroundStyle(.secondary) }
                        ForEach(steps) { StepRow(step: $0) }
                        AddStepButton { sheet = .add }
                    } header: {
                        HStack {
                            Text("Plan")
                            Spacer()
                            if page.plan.count(where: { $0.status != "done" }) > 1 { ReorderButton { sheet = .reorder } }
                        }
                    }
                    StoreFooter()
                }
            } else {
                ContentUnavailableView("Project Not Found", systemImage: "folder", description: Text("It may have been removed in Kel Engage."))
            }
        }
        .navigationTitle((model.lists ?? nil)?.name ?? name)
        .appPage()
        .sheet(item: $sheet) { which in
            switch which {
            case .edit: ProjectFormSheet(id: id)
            case .add: AddTaskSheet(source: .step(project: id))
            case .reorder:
                ReorderSheet(title: "Reorder Steps", rows: ((model.lists ?? nil)?.plan ?? []).filter { $0.status != "done" }.map { .init(id: $0.id, title: $0.title) }) {
                    .planOrder(id, $0, was: $1)
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func header(_ page: ProjectPage) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(page.name).font(.title3.bold())
            Text(([page.group ?? "No group", "Priority \(page.priority == page.priority.rounded() ? "\(Int(page.priority))" : "\(page.priority)")",
                   "\(page.done) of \(page.total) done"] + (page.status == "active" ? [] : [page.status.capitalized])).joined(separator: " · "))
                .font(.caption).foregroundStyle(.secondary)
            if let last = page.last_done, let ago = page.last_ago {
                Text("Last step done \(DayText.short(last) ?? last) · \(ago <= 0 ? "today" : ago == 1 ? "yesterday" : "\(ago) days ago")")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if page.total > 0 {
                ProgressView(value: Double(page.done), total: Double(page.total))
                    .accessibilityLabel("\(Int((Double(page.done) / Double(page.total) * 100).rounded())) percent done")
            }
        }
    }
}

private struct AddStepButton: View {
    @Environment(\.storeSave) private var save
    let action: () -> Void
    var body: some View { if save != nil { Button("Add Step", systemImage: "plus", action: action) } }
}

/// Edit, and park, close or bring back the project.
private struct ProjectActions: View {
    @Environment(\.storeSave) private var save
    let page: ProjectPage
    let edit: () -> Void

    var body: some View {
        if let save {
            Section {
                Menu("Change Project", systemImage: "ellipsis.circle") {
                    Button("Edit Name, Group or Link", systemImage: "pencil", action: edit)
                    let parked = page.status == "parked", done = page.status == "done"
                    if parked || done { Button(done ? "Reopen" : "Resume", systemImage: "play") { set("active", save) } }
                    if !parked && !done { Button("Park", systemImage: "pause") { set("parked", save) } }
                    if !done { Button("Close as Done", systemImage: "checkmark") { set("done", save) } }
                }
                .disabled(save.isBusy)
            }
        }
    }

    private func set(_ status: String, _ save: StoreSaveAction) { save.run(.projectStatus(page.id, status), undo: .projectStatus(page.id, page.status)) }
}

/// A step's circle checks it off, or puts a done one back; the rest of the row opens its details (fb-imyacapbyfdfae).
struct StepRow: View {
    let step: ProjectPage.Step
    @Environment(\.storeSave) private var save

    var body: some View {
        HStack(spacing: 6) {
            if step.status != "done" {
                CheckOffCircle(id: step.id, title: step.title)
            } else if let save {
                Button { save.run(.uncheck(step.id)) } label: {
                    Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(.green).frame(width: 44, height: 44).contentShape(.rect)
                }
                .buttonStyle(.borderless)
                .disabled(save.isBusy)
                .accessibilityLabel("Done: \(step.title)")
                .accessibilityHint("Puts it back in the plan")
                .padding(.leading, -11)
                .padding(.vertical, -6)
            }
            words.opensTask(step.id)
        }
        .checkOffSwipe(step.id, isDone: step.status == "done")
    }

    private var words: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(step.n)").font(.callout.monospacedDigit()).foregroundStyle(.secondary).frame(minWidth: 18, alignment: .trailing)
            VStack(alignment: .leading, spacing: 2) {
                Text(step.title)
                    .strikethrough(step.status == "done")
                    .foregroundStyle(step.status == "done" ? .secondary : .primary)
                    .fontWeight(step.status == "next" ? .semibold : .regular)
                if step.status != "done" {
                    let meta = [step.minutes.map(DayText.minutes), step.places.isEmpty ? nil : step.places.capitalized].compactMap { $0 }
                    if !meta.isEmpty { Text(meta.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary) }
                    if !step.checklist.isEmpty {
                        Text("Checklist \(step.checklist.lowercased())" + (step.next.map { " · next: \($0)" } ?? "")).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                if !step.took.isEmpty { Text(DayText.sentence(step.took)).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 4)
            StatusPill(status: step.status)
        }
    }
}

struct StatusPill: View {
    let status: String

    var body: some View {
        let (label, color): (String, Color) = switch status {
        case "done": ("Done", .green)
        case "next": ("Next", .accentColor)
        case "waiting": ("Waiting", .orange)
        default: (status == "queued" ? "Queued" : status.capitalized, .secondary)
        }
        Text(label)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .foregroundStyle(color)
            .background(color.opacity(0.12), in: Capsule())
    }
}

/// Waiting (IPHONE_PLAN §10, order 1), read only: who Kel is waiting on, soonest follow-up first, as the web app's
/// Waiting screen shows it. Received, Nudged and Snooze save from here after the switch (S-4).
struct WaitingView: View {
    @State private var model = DerivedModel<WaitingLists>("waiting")
    @State private var search = ""

    var body: some View {
        StoreGate(model: model) { lists in
            let all = lists.soon + lists.later
            let overdue = all.filter(\.overdue).count
            List {
                if lists.read_only { ReadOnlyBanner() }
                Section {
                } header: {
                    VStack(alignment: .leading, spacing: 2) {
                        if !all.isEmpty { Text("\(all.count) waiting" + (overdue > 0 ? " · \(overdue) overdue" : "")) }
                        Text("Blocked until someone else acts. Each item returns to its list when you mark it received.")
                    }
                    .font(.footnote)
                    .textCase(nil)
                }
                if all.isEmpty {
                    Text("Nothing waiting on anyone.").foregroundStyle(.secondary)
                }
                rows(lists.soon, title: "Follow Up Soon", soon: true)
                rows(lists.later, title: "Later", soon: false)
                if !search.isEmpty, !all.contains(where: matches) {
                    Text("Nothing waiting matches “\(search)”.").foregroundStyle(.secondary)
                }
                StoreFooter()
            }
            .searchable(text: $search, prompt: "Search waiting")
        }
        .navigationTitle("Waiting On")
        .appPage()
    }

    @ViewBuilder
    private func rows(_ list: [WaitingLists.Row], title: String, soon: Bool) -> some View {
        let shown = list.filter(matches)
        if !shown.isEmpty {
            Section {
                ForEach(shown) { WaitingRow(row: $0, soon: soon) }
            } header: {
                Text(title).foregroundStyle(soon ? .orange : .secondary)
            }
        }
    }

    /// The web app's search: every word in the task, the person or the project.
    private func matches(_ r: WaitingLists.Row) -> Bool {
        let text = [r.task, r.person, r.project ?? ""].joined(separator: " ")
        return search.split(separator: " ").allSatisfy { text.localizedStandardContains($0) }
    }
}

struct WaitingRow: View {
    let row: WaitingLists.Row
    let soon: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text(row.person).font(.headline)
                Spacer()
                Text(followUp).font(.caption.weight(.semibold))
                    .foregroundStyle(row.overdue ? AnyShapeStyle(.red) : soon ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
            }
            Text(row.task)
            (Text([row.project ?? "One-off", row.since.map { "asked \(DayText.short($0) ?? $0)" }].compactMap { $0 }.joined(separator: " · "))
             + (row.ago.isEmpty ? Text("") : Text(" · ") + Text(row.ago.lowercased()).foregroundStyle(row.days >= 7 ? .orange : .secondary)))
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
        .modifier(WaitingSwipes(id: row.id))
    }

    private var followUp: String {
        guard let day = row.follow_up else { return "No follow-up date" }
        return (row.overdue ? "Overdue · " : "Follow up ") + (DayText.short(day) ?? day)
    }
}
