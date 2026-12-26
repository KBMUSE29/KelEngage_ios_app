import SwiftUI

/// A to-do's or step's sheet (H-20261224-4): its notes, checklist and link, with every https address the web's rules find
/// opening in the browser from its place in the sentence. Saved text never changes here.
struct TaskSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var model: DerivedModel<TaskDetail?>
    @State private var asking: AskSubject?

    init(id: String) {
        _model = State(initialValue: DerivedModel<TaskDetail?>("task", arg: id))
    }

    var body: some View {
        NavigationStack {
            StoreGate(model: model) { task in
                if let task {
                    content(task)
                } else {
                    ContentUnavailableView("This Task Is Gone", systemImage: "checklist",
                                           description: Text("It was deleted or moved since you opened it."))
                }
            }
            .storeSaving()   // its own, so a note or a problem shows over this sheet, not behind it
            .navigationTitle("Details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .sheet(item: $asking) { AskClaudeSheet(subject: $0) }
        }
    }

    private func content(_ task: TaskDetail) -> some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(task.title).font(.headline).textSelection(.enabled)
                    if let project = task.project, !project.isEmpty {
                        Text(project).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                if let link = task.link, let url = Self.url(link) {
                    Link(destination: url) { Label("Open \(link.text)", systemImage: "safari").lineLimit(1).truncationMode(.middle) }
                }
                Button("Ask Claude", systemImage: "sparkles") { asking = .task(task.id, task.title) }
            }
            if !task.notes.isEmpty {
                Section("Notes") {
                    LinkedText(parts: task.notes).textSelection(.enabled)
                }
            }
            if !task.checklist.isEmpty {
                Section("Checklist") {
                    ForEach(task.checklist) { item in
                        CheckStepRow(task: task.id, item: item)
                    }
                }
            }
        }
    }

    /// Only an https address the rules marked as a link is ever opened.
    static func url(_ part: TaskDetail.Part) -> URL? {
        guard let s = part.url, let url = URL(string: s), url.scheme?.lowercased() == "https", url.host() != nil else { return nil }
        return url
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
    @State private var shown = false

    func body(content: Content) -> some View {
        Button { shown = true } label: {
            content.frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $shown) { TaskSheet(id: id) }
    }
}
