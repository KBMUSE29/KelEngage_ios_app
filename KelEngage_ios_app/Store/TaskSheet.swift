import SwiftUI

/// A to-do's or step's sheet (H-20261224-4): its notes, checklist and link, with every https address the web's rules find
/// opening in the browser from its place in the sentence. Saved text never changes here.
struct TaskSheet: View {
    @State private var model: DerivedModel<TaskDetail?>
    /// Runs after this sheet closes, so its note and Undo show on the screen underneath.
    private let remove: (() -> Void)?

    init(id: String, remove: (() -> Void)? = nil) {
        self.remove = remove
        _model = State(initialValue: DerivedModel<TaskDetail?>("task", arg: id))
    }

    var body: some View {
        NavigationStack {
            StoreGate(model: model) { task in
                if let task {
                    TaskPage(task: task, remove: remove)
                } else {
                    ContentUnavailableView("This Task Is Gone", systemImage: "checklist",
                                           description: Text("It was deleted or moved since you opened it."))
                }
            }
            .storeSaving()   // its own, so a note or a problem shows over this sheet, not behind it
            .navigationTitle("Details")
            .navigationBarTitleDisplayMode(.inline)
            .modifier(DoneButton())
        }
    }

    private struct DoneButton: ViewModifier {
        @Environment(\.dismiss) private var dismiss
        func body(content: Content) -> some View {
            content.toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    /// Only an https address the rules marked as a link is ever opened.
    static func url(_ part: TaskDetail.Part) -> URL? {
        guard let s = part.url, let url = URL(string: s), url.scheme?.lowercased() == "https", url.host() != nil else { return nil }
        return url
    }
}

/// What Kel does most is first: check it off, tick the checklist, read the notes (Kel's layout, 2026-12-30).
private struct TaskPage: View {
    @Environment(\.storeSave) private var save
    @Environment(\.dismiss) private var dismiss
    let task: TaskDetail
    let remove: (() -> Void)?
    @State private var asking: AskSubject?
    @State private var sheet: Sheet?
    @State private var editsChecklist = false

    private enum Sheet: String, Identifiable { case edit, wait; var id: String { rawValue } }
    private var isDone: Bool { task.status == "done" }

    var body: some View {
        List {
            Section { titleRow }
            checklist
            if !task.notes.isEmpty || linkURL != nil {
                Section("Notes") {
                    if !task.notes.isEmpty { LinkedText(parts: task.notes).textSelection(.enabled) }
                    if let link = task.link, let url = linkURL {
                        Link(destination: url) { Label("Open \(link.text)", systemImage: "safari").lineLimit(1).truncationMode(.middle) }
                    }
                }
            }
            Section {
                if task.status == "waiting" { Label("Waiting on someone", systemImage: "hourglass").foregroundStyle(.orange) }
                HStack {
                    if let save, !isDone, task.status != "waiting" {
                        let pinned = task.pinned == true
                        TileButton(title: pinned ? "Take Off Next" : "Next Action", systemImage: pinned ? "star.slash" : "star") { save.run(.next(task.id, !pinned)) }
                            .accessibilityLabel(pinned ? "Take Off Next Action" : "Make It Next Action")
                        TileButton(title: "Waiting", systemImage: "hourglass") { sheet = .wait }
                            .accessibilityLabel("Waiting on Someone")
                    }
                    TileButton(title: "Ask Claude", systemImage: "sparkles") { asking = .task(task.id, task.title) }
                }
                .padding(.vertical, 4)
                .disabled(save?.isBusy == true)
            }
            if save != nil, !isDone, let remove {
                Section {
                    Button("Remove", systemImage: "archivebox", role: .destructive) { dismiss(); remove() }.foregroundStyle(.red)
                } footer: { Text("Takes it off your lists; nothing is deleted.") }
            }
        }
        .listSectionSpacing(.compact)
        .toolbar {
            if save != nil, !isDone { ToolbarItem(placement: .topBarLeading) { Button("Edit") { sheet = .edit } } }
        }
        .navigationDestination(isPresented: $editsChecklist) { ChecklistEditor(id: task.id) }
        .sheet(item: $asking) { AskClaudeSheet(subject: $0) }
        .sheet(item: $sheet) { which in
            switch which {
            case .edit: TaskEditSheet(id: task.id)
            case .wait: WaitSheet(id: task.id, title: task.title)
            }
        }
    }

    private var linkURL: URL? { task.link.flatMap(TaskSheet.url) }

    private var titleRow: some View {
        HStack(spacing: 6) {
            if isDone, let save {
                Button { save.run(.uncheck(task.id)) } label: {
                    Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(.green).frame(width: 44, height: 44).contentShape(.rect)
                }
                .buttonStyle(.borderless).disabled(save.isBusy)
                .accessibilityLabel("Done: \(task.title)").accessibilityHint("Puts it back on your list")
                .padding(.leading, -11).padding(.vertical, -6)
            } else {
                CheckOffCircle(id: task.id, title: task.title)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(task.title).font(.headline).strikethrough(isDone).foregroundStyle(isDone ? .secondary : .primary).textSelection(.enabled)
                if let project = task.project, !project.isEmpty { Text(project).font(.subheadline).foregroundStyle(.secondary) }
                ActionMeta(item: .init(id: task.id, title: task.title, due: task.due, minutes: task.minutes, places: task.places ?? [], repeat: task.repeat, project: nil, hidden_until: nil))
            }
        }
    }

    @ViewBuilder private var checklist: some View {
        let canEdit = save != nil && !isDone
        if canEdit || !task.checklist.isEmpty {
            Section {
                ForEach(task.checklist) { CheckStepRow(task: task.id, item: $0) }
                if canEdit { AddCheckItem(id: task.id) }
            } header: {
                SectionHeader("Checklist", button: canEdit && !task.checklist.isEmpty ? "Edit" : nil) { editsChecklist = true }
            }
        }
    }
}

/// One checklist step; a tap anywhere on it but a link checks or unchecks it. Not while the lists are read only.
private struct CheckStepRow: View {
    @Environment(\.storeSave) private var save
    let task: String
    let item: TaskDetail.CheckItem

    var body: some View {
        if let save, hasLink {
            // A link inside a button can't be tapped, so here the circle is the button and the words take a tap themselves.
            let toggle = { save.run(.checkStep(task: task, item: item.id, done: !item.done)) }
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Button(action: toggle) { circle.frame(minHeight: 44).contentShape(.rect) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item.words)
                    .accessibilityValue(item.done ? "Done" : "Not done")
                    .accessibilityHint(item.done ? "Unchecks this step" : "Checks off this step")
                words
                Spacer(minLength: 4)
            }
            .contentShape(.rect)
            .onTapGesture(perform: toggle)
        } else if let save {
            Button { save.run(.checkStep(task: task, item: item.id, done: !item.done)) } label: { row }
                .buttonStyle(.plain)
                .accessibilityLabel(item.words)
                .accessibilityValue(item.done ? "Done" : "Not done")
                .accessibilityHint(item.done ? "Unchecks this step" : "Checks off this step")
        } else {
            row.accessibilityElement(children: .combine)
        }
    }

    private var hasLink: Bool { item.parts.contains { TaskSheet.url($0) != nil } }
    private var circle: some View {
        Image(systemName: item.done ? "checkmark.circle.fill" : "circle")
            .font(.title3)
            .foregroundStyle(item.done ? Color.green : Color.secondary)
            .accessibilityLabel(item.done ? "Done" : "Not done")
    }
    private var words: some View {
        LinkedText(parts: item.parts, struck: item.done)
            .foregroundStyle(item.done ? .secondary : .primary)
    }

    private var row: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            circle
            words
            Spacer(minLength: 4)
        }
        .frame(minHeight: 44)
        .contentShape(.rect)
    }
}

/// Words with their links inline, as the web's task sheet shows notes. Text stays text: nothing is read as markup.
struct LinkedText: View {
    let parts: [TaskDetail.Part]
    var struck = false

    var body: some View {
        Text(parts.reduce(into: AttributedString()) { out, part in
            var piece = AttributedString(part.text)
            if let url = TaskSheet.url(part) { piece.link = url; piece.underlineStyle = .single }
            else if struck { piece.strikethroughStyle = .single }
            out += piece
        })
    }
}

extension View {
    /// Tapping the row opens its to-do or step's sheet.
    func opensTask(_ id: String) -> some View { modifier(OpensTask(id: id)) }
}

private struct OpensTask: ViewModifier {
    let id: String
    @Environment(\.storeSave) private var save
    @State private var shown = false

    func body(content: Content) -> some View {
        Button { shown = true } label: {
            content.frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $shown) { TaskSheet(id: id, remove: save.map { save in { save.run(.taskRemove(id), undo: .taskRestore(id)) } }) }
    }
}
