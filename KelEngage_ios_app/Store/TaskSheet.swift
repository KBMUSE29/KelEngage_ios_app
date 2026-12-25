import SwiftUI

/// A to-do's or step's sheet (H-20261224-4): its notes, checklist and link, with every https address the web's rules find
/// opening in the browser. Each link is its own list row or a button at least 44 pt tall. Saved text never changes here.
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
                    Link(destination: url) { Label("Open \(link.text)", systemImage: "safari") }
                }
                Button("Ask Claude", systemImage: "sparkles") { asking = .task(task.id, task.title) }
            }
            if !task.notes.isEmpty {
                Section("Notes") {
                    LinkedText(parts: task.notes).textSelection(.enabled)
                    ForEach(Array(task.notes.filter { $0.url != nil }.enumerated()), id: \.offset) { _, part in
                        if let url = Self.url(part) { Link(destination: url) { Label("Open \(part.text)", systemImage: "link") } }
                    }
                }
            }
            if !task.checklist.isEmpty {
                Section("Checklist") {
                    ForEach(task.checklist) { item in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Image(systemName: item.done ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(item.done ? Color.green : Color.secondary)
                                .accessibilityLabel(item.done ? "Done" : "Not done")
                            Text(item.words)
                                .strikethrough(item.done)
                                .foregroundStyle(item.done ? .secondary : .primary)
                            Spacer(minLength: 4)
                        }
                        ForEach(Array(item.links.enumerated()), id: \.offset) { _, part in
                            if let url = Self.url(part) {
                                Link(destination: url) { Label("Open \(part.text)", systemImage: "link") }
                                    .font(.subheadline)
                                    .frame(minHeight: 44)
                                    .padding(.leading, 30)
                            }
                        }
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

/// Words with their links inline, as the web's task sheet shows notes. Text stays text: nothing is read as markup.
struct LinkedText: View {
    let parts: [TaskDetail.Part]

    var body: some View {
        Text(parts.reduce(into: AttributedString()) { out, part in
            var piece = AttributedString(part.text)
            if let url = TaskSheet.url(part) { piece.link = url; piece.underlineStyle = .single }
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
