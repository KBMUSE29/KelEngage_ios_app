import SwiftUI

/// All projects: each group's in priority order with their next step, filtered Active, Quiet, Parked or Done. Actions shows
/// the active ones; this opens from its Show All.
struct ProjectsView: View {
    @State private var model = DerivedModel<ProjectsLists>("projects")

    var body: some View {
        StoreGate(model: model) { ProjectsPage(lists: $0) }.navigationTitle("Projects").appPage()
    }
}

private struct ProjectsPage: View {
    @Environment(\.storeSave) private var save
    let lists: ProjectsLists
    @State private var search = ""
    @AppStorage("projectsFilter") private var filter = Filter.active
    @State private var adding = false
    @State private var dragged = DraggedOrder()

    enum Filter: String, CaseIterable { case active = "Active", quiet = "Quiet", parked = "Parked", done = "Done" }

    var body: some View {
        let groups = shown(lists)
        List {
            if lists.read_only { ReadOnlyBanner() }
            Section {
                ChipRow(options: Filter.allCases.map { ($0, $0.rawValue) }, isOn: { $0 == filter }, tap: { filter = $0 })
                    .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
            }
            if groups.isEmpty {
                Text(search.isEmpty ? "No \(filter.rawValue.lowercased()) projects." : "No projects match “\(search)”.").foregroundStyle(.secondary)
            }
            ForEach(groups, id: \.0.id) { group, projects in
                Section(group.name) {
                    let rows = dragged.sorted(projects)
                    ForEach(rows) { project in
                        NavigationLink { ProjectView(id: project.id, name: project.name) } label: { ProjectLine(project: project, number: number(project, rows.firstIndex(of: project) ?? 0)) }
                    }
                    .draggable(rows.map(\.id), move: filter == .active && search.isEmpty && save?.isBusy == false ? { move in
                        let was = projects.map(\.id)
                        if let save { dragged.save(move.shown, .projectsOrder(group.id, move.shown, was: was), undo: .projectsOrder(group.id, was, was: move.shown), with: save) }
                    } : nil)
                }
            }
            StoreFooter(saves: false)
        }
        .listSectionSpacing(.compact)
        .searchable(text: $search, prompt: "Search projects")
        .toolbar {
            if save != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("More", systemImage: "ellipsis.circle") {
                        Button("New Project", systemImage: "folder.badge.plus") { adding = true }
                    }
                    .menuOrder(.fixed)
                }
            }
        }
        .sheet(isPresented: $adding) { ProjectFormSheet() }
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

struct ProjectLine: View {
    let project: ProjectsLists.Project
    let number: String
    /// Actions shows how far along it is; All Projects shows its next step.
    var showsProgress = false
    /// Picked in Plan the Week.
    var isThisWeek = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(number).font(.callout.monospacedDigit()).foregroundStyle(.secondary).frame(minWidth: 18, alignment: .trailing)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {   // the bar below runs the row's whole width, the same on every row
                    VStack(alignment: .leading, spacing: 3) {
                        Text(project.name).font(.headline)
                        Text(line).font(.subheadline)
                            .foregroundStyle(project.tone == "amber" ? AnyShapeStyle(.orange) : project.tone == "muted" ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.secondary))
                    }
                    Spacer(minLength: 4)
                    VStack(alignment: .trailing, spacing: 2) {
                        if showsProgress {
                            if let m = project.minutes_left { Text("\(DayText.minutes(m)) left") } else if project.left > 0 { Text("\(project.left) left") }
                        } else {
                            if let m = project.minutes_left { Text(DayText.minutes(m)) }
                            if project.left > 0 { Text("\(project.left) left") }
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                if let pct = project.pct {
                    ProgressView(value: pct, total: 100)
                        .accessibilityLabel("\(project.done) of \(project.total) steps done")
                }
                if isThisWeek { Text("THIS WEEK").font(.caption2.weight(.semibold)).foregroundStyle(.tint) }
                if project.quiet > 0 {
                    Text("QUIET \(project.quiet) \(project.quiet == 1 ? "WEEK" : "WEEKS")").font(.caption2.weight(.semibold)).foregroundStyle(.orange)
                }
            }
        }
    }

    private var line: String {
        if project.status == "done", let day = project.closed { return "Closed \(DayText.short(day) ?? day)" }
        // A project with no next step says so, whichever list it's in.
        return showsProgress && project.total > 0 && project.tone.isEmpty ? "\(project.done) of \(project.total) done" : project.line
    }
}

/// One project's page: how far along it is, then its plan step by step, with the done steps folded at the end.
struct ProjectView: View {
    let name: String
    @State private var model: DerivedModel<ProjectPage?>

    init(id: String, name: String) {
        self.name = name
        _model = State(initialValue: DerivedModel<ProjectPage?>("project", arg: id))
    }

    var body: some View {
        StoreGate(model: model) { page in
            if let page {
                ProjectPlan(page: page)
            } else {
                ContentUnavailableView("Project Not Found", systemImage: "folder", description: Text("It may have been removed in Kel Engage."))
            }
        }
        .navigationTitle((model.lists ?? nil)?.name ?? name)
        .navigationBarTitleDisplayMode(.inline)
        .appPage()
    }
}

private struct ProjectPlan: View {
    @Environment(\.storeSave) private var save
    let page: ProjectPage
    @State private var sheet: Sheet?
    @State private var dragged = DraggedOrder()
    @AppStorage("planDoneOpen") private var showsDone = false

    private enum Sheet: String, Identifiable { case edit, add; var id: String { rawValue } }
    private var open: [ProjectPage.Step] { page.plan.filter { $0.status != "done" } }

    var body: some View {
        List {
            Section { progress }
            Section("Plan") {
                if page.plan.isEmpty { Text("The plan is empty.").foregroundStyle(.secondary) }
                else if open.isEmpty { Text("Every step is done.").foregroundStyle(.secondary) }
                ForEach(dragged.sorted(open)) { StepRow(step: $0) }
                    .draggable(open.map(\.id), move: save?.isBusy == false ? { move in
                        let was = open.map(\.id)
                        if let save { dragged.save(move.shown, .planOrder(page.id, move.shown, was: was), undo: .planOrder(page.id, was, was: move.shown), with: save) }
                    } : nil)
                if save != nil { Button("Add Step", systemImage: "plus") { sheet = .add } }
                let done = page.plan.filter { $0.status == "done" }
                if !done.isEmpty {
                    DisclosureGroup("Done (\(done.count))", isExpanded: $showsDone) {
                        ForEach(done) { StepRow(step: $0) }
                        if !page.time_done.isEmpty { Text(DayText.sentence(page.time_done)).font(.caption).foregroundStyle(.secondary) }
                    }
                }
            }
            Section { NavigationLink { DesignView(id: page.id) } label: { Label("Design", systemImage: "doc.text") } }
            StoreFooter()
        }
        .listSectionSpacing(.compact)
        .toolbar { if let save { ToolbarItem(placement: .topBarTrailing) { menu(save) } } }
        .sheet(item: $sheet) { which in
            switch which {
            case .edit: ProjectFormSheet(id: page.id)
            case .add: AddTaskSheet(source: .step(project: page.id))
            }
        }
    }

    private var progress: some View {
        let last: String? = page.last_ago.map { "last step " + ($0 <= 0 ? "today" : $0 == 1 ? "yesterday" : "\($0) days ago") }
        let words = [page.status == "active" ? nil : page.status.capitalized, page.minutes_left.map { "\(DayText.minutes($0)) left" }, last].compactMap { $0 }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 6) {
            Text("\(page.done) of \(page.total) done").font(.headline)
            if !words.isEmpty { Text(words.prefix(1).uppercased() + words.dropFirst()).font(.caption).foregroundStyle(.secondary) }
            if page.total > 0 {
                ProgressView(value: Double(page.done), total: Double(page.total))
                    .accessibilityLabel("\(Int((Double(page.done) / Double(page.total) * 100).rounded())) percent done")
            }
        }
    }

    private func menu(_ save: StoreSaveAction) -> some View {
        Menu("More", systemImage: "ellipsis.circle") {
            Button("Edit Name, Group or Link", systemImage: "pencil") { sheet = .edit }
            let parked = page.status == "parked", done = page.status == "done"
            if parked || done { Button(done ? "Reopen" : "Resume", systemImage: "play") { set("active", save) } }
            if !parked && !done { Button("Park", systemImage: "pause") { set("parked", save) } }
            if !done { Button("Close as Done", systemImage: "checkmark") { set("done", save) } }
        }
        .menuOrder(.fixed)
        .disabled(save.isBusy)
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
        .modifier(TaskMenu(id: step.id, title: step.title, minutes: step.minutes, isStep: true, isPinned: step.pinned == true, isOff: step.status == "done" || step.status == "waiting"))
    }

    private var words: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(step.n)").font(.callout.monospacedDigit()).foregroundStyle(.secondary).frame(minWidth: 18, alignment: .trailing)
            VStack(alignment: .leading, spacing: 2) {
                Text(step.title)
                    .strikethrough(step.status == "done")
                    .foregroundStyle(step.status == "done" ? .secondary : .primary)
                    .fontWeight(step.status == "next" ? .semibold : .regular)
                if let waiting = step.waiting { Text(waiting).font(.caption).foregroundStyle(.orange) }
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

/// Who Kel is waiting on, with Received, Nudged and Snooze as swipes.
struct WaitingRow: View {
    let row: WaitingLists.Row
    let soon: Bool
    @State private var nudging = false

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
        .modifier(WaitingSwipes(id: row.id) { nudging = true })
        .sheet(isPresented: $nudging) { NudgeSheet(row: row) }
    }

    private var followUp: String {
        guard let day = row.follow_up else { return "No follow-up date" }
        return (row.overdue ? "Overdue · " : "Follow up ") + (DayText.short(day) ?? day)
    }
}
