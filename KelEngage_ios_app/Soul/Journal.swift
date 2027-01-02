import SwiftUI

/// Saves a journal entry word for word to the day's Google Doc, as Engage web does (soul.js), then adds the day to the
/// journal's list. The entry is on this iPhone until both are done, and is never put in the doc twice.
struct JournalWriter {
    /// What `KEPhone.journal` returns (derive-journal.js).
    struct Plan: Decodable {
        struct Safety: Decodable { struct Link: Decodable { let label: String, href: String }; let title: String, lines: [String], links: [Link] }
        let folder: String, title: String, file_id: String?, first: String, next: String, crisis: Bool, safety: Safety
    }
    struct Draft: Codable, Equatable {
        var text = ""
        /// Set once saving starts, and kept: a second try is the same entry.
        var date: String?, time: String?
        /// Drive took it; only the journal's list is left.
        var fileID: String?
    }
    enum Problem: LocalizedError {
        case drive(Int), notKept
        var errorDescription: String? {
            switch self {
            case .drive(let status): "Google Drive didn't take it (\(status)). Your words are still here."
            case .notKept: "This iPhone couldn't store the entry, so it wasn't sent. Free up some space and try again."
            }
        }
    }

    let account: GoogleAccount
    /// Unreadable while the phone is locked; gone once the entry is saved.
    var file = URL.applicationSupportDirectory.appending(path: "journal-draft.json")

    func draft() throws -> Draft {
        guard FileManager.default.fileExists(atPath: file.path) else { return Draft() }
        return try JSONDecoder().decode(Draft.self, from: Data(contentsOf: file))
    }
    func keep(_ draft: Draft) throws {
        do {
            if draft.text.isEmpty { if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }; return }
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(draft).write(to: file, options: [.atomic, .completeFileProtection])
        } catch { throw Problem.notKept }
    }

    /// Puts the entry in the day's doc and returns the doc's id. `again`: an earlier try may have got there, so the doc is
    /// read first.
    func write(_ plan: Plan, again: Bool) async throws -> String {
        var id: String?
        if let known = plan.file_id, try await isLive(known) { id = known }
        if id == nil { id = try await find(plan) }
        guard let id else { return try await create(plan) }
        if again, try await text(of: id).contains(Self.squeezed(plan.first)) { return id }
        var request = try await request("https://docs.googleapis.com/v1/documents/\(id):batchUpdate", method: "POST")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["requests": [["insertText": ["text": plan.next, "endOfSegmentLocation": [String: String]()]]]])
        _ = try await send(request)
        return id
    }

    private struct File: Decodable { let id: String, trashed: Bool? }
    private func isLive(_ id: String) async throws -> Bool {
        do {
            return try JSONDecoder().decode(File.self, from: await send(request("https://www.googleapis.com/drive/v3/files/\(id)?fields=id,trashed"))).trashed != true
        } catch Problem.drive(404) { return false }
    }
    private func find(_ plan: Plan) async throws -> String? {
        struct Found: Decodable { let files: [File] }
        var parts = URLComponents(string: "https://www.googleapis.com/drive/v3/files")!
        parts.queryItems = [
            .init(name: "q", value: "'\(plan.folder)' in parents and name = '\(plan.title)' and mimeType = 'application/vnd.google-apps.document' and trashed = false"),
            .init(name: "fields", value: "files(id)"), .init(name: "orderBy", value: "createdTime"),
        ]
        return try JSONDecoder().decode(Found.self, from: await send(request(parts.url!.absoluteString))).files.first?.id
    }
    private func create(_ plan: Plan) async throws -> String {
        var request = try await request("https://www.googleapis.com/upload/drive/v3/files?uploadType=multipart&fields=id", method: "POST")
        let edge = "kelengage-" + UUID().uuidString
        request.setValue("multipart/related; boundary=\(edge)", forHTTPHeaderField: "Content-Type")
        let about = try JSONSerialization.data(withJSONObject: ["name": plan.title, "parents": [plan.folder], "mimeType": "application/vnd.google-apps.document"])
        request.httpBody = Data("--\(edge)\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n".utf8) + about
            + Data("\r\n--\(edge)\r\nContent-Type: text/plain; charset=UTF-8\r\n\r\n\(plan.first)\r\n--\(edge)--\r\n".utf8)
        return try JSONDecoder().decode(File.self, from: await send(request)).id
    }
    private func text(of id: String) async throws -> String {
        Self.squeezed(String(decoding: try await send(request("https://www.googleapis.com/drive/v3/files/\(id)/export?mimeType=text/plain")), as: UTF8.self))
    }
    /// Google Docs changes line ends and spaces, not words.
    static func squeezed(_ text: String) -> String { text.replacing("\u{FEFF}", with: "").split(whereSeparator: \.isWhitespace).joined(separator: " ") }

    private func request(_ url: String, method: String = "GET") async throws -> URLRequest {
        var request = URLRequest(url: URL(string: url)!)
        request.httpMethod = method
        request.setValue("Bearer \(try await account.accessToken())", forHTTPHeaderField: "Authorization")
        return request
    }
    private func send(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await account.http(request)
        guard (200..<300).contains(response.statusCode) else { throw Problem.drive(response.statusCode) }
        return data
    }
}

extension StoreCopy.Save {
    static func journalIndex(date: String, text: String, fileID: String) -> Self {
        .change(.init(kind: "journal_index", data: .object(["date": .string(date), "text": .string(text), "file_id": .string(fileID)])))
    }
}

/// Where to get real help, in Engage web's words (NA.SOUL_SAFETY). Shown only when the words themselves are about
/// suicide, self-harm or danger; Kel took the always-there button out (2026-12-27).
struct SafetyCard: View {
    let card: JournalWriter.Plan.Safety
    var isSaved = false
    var body: some View {
        Section {
            ForEach(card.lines, id: \.self) { Text($0) }
            ForEach(card.links, id: \.href) { link in if let url = URL(string: link.href) { Link(link.label, destination: url).bold() } }
        } header: {
            Text(card.title)
        } footer: {
            if isSaved { Text("Your entry is saved in your journal.") }
        }
    }
}

/// Soul › Write in Your Journal.
struct JournalWriteView: View {
    @Environment(StoreCopy.self) private var copy
    @Environment(\.dismiss) private var dismiss
    @State private var draft = JournalWriter.Draft()
    @State private var problem: String?
    @State private var isSaving = false
    @State private var isLoaded = false
    @State private var safety: JournalWriter.Plan.Safety?
    @State private var isSaved = false
    @FocusState private var isTyping: Bool
    private let writer = JournalWriter(account: .shared)

    var body: some View {
        NavigationStack {
            Group {
                if let safety { List { SafetyCard(card: safety, isSaved: isSaved) } } else { editor }
            }
            .navigationTitle(isSaved ? "Saved" : "Write").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { close() }.disabled(isSaving)
                }
                if safety == nil {
                    ToolbarItem(placement: .confirmationAction) {
                        if isSaving { ProgressView() } else {
                            Button("Save") { save() }.disabled(!isLoaded || draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                }
            }
        }
        .interactiveDismissDisabled(isSaving || !draft.text.isEmpty)
        .onAppear {
            guard !isLoaded else { return }
            do { draft = try writer.draft(); isLoaded = true; isTyping = draft.date == nil } catch { problem = "The entry you started couldn't be read. Unlock the iPhone, then close this and open it again." }
        }
    }

    private var editor: some View {
        Form {
            if let focus = copy.ask("monthFocus", as: MonthFocus.self), !focus.text.isEmpty {
                Section("This Month’s Focus") { Text(focus.text).foregroundStyle(.secondary) }
            }
            Section {
                TextField("What's on your mind?", text: $draft.text, axis: .vertical)
                    .lineLimit(10...).focused($isTyping).disabled(isSaving || !isLoaded || draft.date != nil)
            } footer: {
                Text(draft.date == nil ? "Saved word for word to today's doc in your Journal Entries folder in Google Drive. Close keeps what you typed on this iPhone."
                     : "This entry was on its way when something went wrong. Tap Save to finish it; it won't be added twice.")
            }
            if let problem { Text(problem).font(.callout).foregroundStyle(.red) }
        }
    }

    private func plan() throws -> JournalWriter.Plan {
        let arg = try JSONEncoder().encode(["text": draft.text, "date": draft.date ?? ISO8601.localDay(), "time": draft.time ?? ""])
        return try Rules.shared.derive("journal", state: StoreCopy.state(from: copy.docs), revision: copy.revision, today: ISO8601.localDay(),
                                       arg: String(decoding: arg, as: UTF8.self), as: JournalWriter.Plan.self)
    }

    private func close() {
        do { if isLoaded { try writer.keep(draft) }; dismiss() } catch { problem = error.localizedDescription }
    }

    private func save() {
        isTyping = false
        isSaving = true
        problem = nil
        Task {
            defer { isSaving = false }
            try? await Task.sleep(for: .milliseconds(50))   // letters still on their way
            do {
                await copy.refresh()   // the web may have started today's doc
                let again = draft.date != nil
                if !again {
                    draft.date = ISO8601.localDay()
                    draft.time = Date.now.formatted(Date.FormatStyle(locale: Locale(identifier: "en_US")).hour(.defaultDigits(amPM: .abbreviated)).minute(.twoDigits)).replacing("\u{202F}", with: " ")
                }
                try writer.keep(draft)
                let plan = try plan()
                if draft.fileID == nil {
                    draft.fileID = try await writer.write(plan, again: again)
                    try writer.keep(draft)
                }
                while copy.isSaving { try? await Task.sleep(for: .milliseconds(100)) }
                try await copy.save(.journalIndex(date: draft.date ?? "", text: draft.text, fileID: draft.fileID ?? ""))
                try writer.keep(.init())
                draft = .init()
                isSaved = true
                if plan.crisis { safety = plan.safety } else { dismiss() }
            } catch {
                problem = draft.fileID != nil ? "It's in Google Drive, but not in your journal's list yet. Tap Save again; your words won't be added twice."
                    : error is URLError ? "Saving needs a connection. Your words are still here." : error.localizedDescription
            }
        }
    }
}
