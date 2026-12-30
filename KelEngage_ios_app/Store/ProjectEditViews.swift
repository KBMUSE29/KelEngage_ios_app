import SwiftUI

/// New Project, or a project's name, group and design link.
struct ProjectFormSheet: View {
    @Environment(StoreCopy.self) private var copy
    @Environment(\.dismiss) private var dismiss
    /// Nil makes a new one.
    var id: String?
    @State private var data: ProjectFormData?
    @State private var form = ProjectForm()
    @State private var problem: String?
    @State private var newID = StoreCopy.newID("p")

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $form.name)
                    Picker("Group", selection: $form.group_id) { ForEach(data?.groups ?? []) { Text($0.name).tag($0.id) } }
                } footer: {
                    if let data, id != nil, data.form.group_id != form.group_id { Text("It goes to the bottom of that group. Reorder the group to change its priority.") }
                }
                Section("Design Doc") {
                    TextField("Link (https://…)", text: $form.link).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                if let problem { Text(problem).foregroundStyle(.red) }
            }
            .navigationTitle(id == nil ? "New Project" : "Edit Project").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    SaveFormButton(title: id == nil ? "Add" : "Save", problem: $problem) {
                        if let id, let data { .projectEdit(id, form, was: data.form) } else { .projectAdd(form, id: newID) }
                    } done: { _ in dismiss() }
                    .disabled(data == nil || form == data?.form || form.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear {
                guard data == nil else { return }
                data = copy.ask("projectForm", id ?? "", as: ProjectFormData?.self) ?? nil
                form = data?.form ?? form
            }
        }
        .interactiveDismissDisabled(data.map { $0.form != form } ?? false)
    }
}

struct DesignDoc: Decodable {
    struct Section: Decodable, Identifiable { let id: Int, title: String, text: String }
    let name: String, link: String?, source: String?, version: Double?, updated: String?, sections: [Section]
}

/// A project's design notes, to read. Changing them stays in Claude and Kel Engage on claude.ai.
struct DesignView: View {
    @State private var model: DerivedModel<DesignDoc?>

    init(id: String) { _model = State(initialValue: DerivedModel<DesignDoc?>("design", arg: id)) }

    var body: some View {
        StoreGate(model: model) { doc in
            List {
                if let doc {
                    if let link = doc.link, let url = URL(string: link), url.scheme == "https" {
                        Link(destination: url) { Label(doc.source.map { "Open \($0)" } ?? "Open the Design Doc", systemImage: "safari") }
                    }
                    if doc.sections.isEmpty { Text("No design notes yet.").foregroundStyle(.secondary) }
                    ForEach(doc.sections) { section in
                        Section(section.title) {
                            ForEach(MarkdownBlock.blocks(section.text)) { $0.view.textSelection(.enabled) }.listRowSeparator(.hidden)
                        }
                    }
                    if let version = doc.version {
                        Section {} footer: { Text("Design version \(Int(version))" + (doc.updated.map { " · updated \(DayText.short($0) ?? $0)" } ?? "")) }
                    }
                }
                StoreFooter(saves: false)
            }
        }
        .navigationTitle("Design").navigationBarTitleDisplayMode(.inline)
        .appPage()
    }
}

/// The small part of markdown the design notes use: headings, lists, checkboxes, quotes, code, bold and italics.
struct MarkdownBlock: Identifiable, Equatable {
    enum Kind: Equatable { case heading, text, item(mark: String, indent: Int), quote, code }
    let id: Int, kind: Kind, text: String

    static func blocks(_ source: String) -> [MarkdownBlock] {
        var out: [MarkdownBlock] = [], code: [String]?, paragraph: [String] = []
        func add(_ kind: Kind, _ text: String) { out.append(.init(id: out.count, kind: kind, text: text)) }
        func flush() { if !paragraph.isEmpty { add(.text, paragraph.joined(separator: "\n")); paragraph = [] } }
        for line in source.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            if line.hasPrefix("```") {
                if let lines = code { add(.code, lines.joined(separator: "\n")); code = nil } else { flush(); code = [] }
                continue
            }
            if code != nil { code?.append(line); continue }
            let text = line.trimmingCharacters(in: .whitespaces), indent = line.prefix { $0 == " " }.count >= 2 ? 1 : 0
            if text.isEmpty { flush() }
            else if let m = text.firstMatch(of: /^#{1,6}\s+(.+)$/) { flush(); add(.heading, String(m.1)) }
            else if let m = text.firstMatch(of: /^>\s?(.*)$/) { flush(); add(.quote, String(m.1)) }
            else if let m = text.firstMatch(of: /^(?:[-*]\s+)?\[([ xX])\]\s+(.+)$/) { flush(); add(.item(mark: m.1 == " " ? "☐" : "☑", indent: indent), String(m.2)) }
            else if let m = text.firstMatch(of: /^[-*]\s+(.+)$/) { flush(); add(.item(mark: "•", indent: indent), String(m.1)) }
            else if let m = text.firstMatch(of: /^(\d+\.)\s+(.+)$/) { flush(); add(.item(mark: String(m.1), indent: indent), String(m.2)) }
            else { paragraph.append(text) }
        }
        if let lines = code { add(.code, lines.joined(separator: "\n")) }
        flush()
        return out
    }

    /// Bold, italics, code and links; only an https link can be tapped.
    private var words: AttributedString {
        guard var words = try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) else { return AttributedString(text) }
        for run in words.runs where run.link != nil && run.link?.scheme?.lowercased() != "https" { words[run.range].link = nil }
        return words
    }

    @ViewBuilder var view: some View {
        switch kind {
        case .heading: Text(words).font(.headline)
        case .text: Text(words)
        case .quote: Text(words).foregroundStyle(.secondary).padding(.leading, 10).overlay(alignment: .leading) { Rectangle().fill(.tertiary).frame(width: 3) }
        case .code: Text(text).font(.callout.monospaced()).padding(8).frame(maxWidth: .infinity, alignment: .leading).background(.quaternary, in: .rect(cornerRadius: 8))
        case .item(let mark, let indent):
            HStack(alignment: .firstTextBaseline, spacing: 8) { Text(mark).foregroundStyle(.secondary); Text(words) }.padding(.leading, CGFloat(indent) * 18)
        }
    }
}
