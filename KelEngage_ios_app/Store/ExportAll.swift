import SwiftUI

// Everything Kel Engage keeps, in one file Kel can save anywhere (Kel, 2027-01-01): the whole store as JSON, which is the
// backup, and the same lists as spreadsheets to read. Made on this iPhone; it goes only where Kel sends it.

/// What goes in an export, and how it's written. No key, token or pairing is ever part of it.
nonisolated struct ExportAll: Sendable {
    var docs: [StoreDoc]
    /// Saves still on this iPhone, and the routes drawn here, as JSON.
    var unsent: Data?
    var routes: Data?
    /// When the phone last had everything from the store.
    var copied: Date?
    var day: String

    struct Done: Equatable, Sendable { let file: URL, documents: Int, lists: Int }

    private struct Everything: Encodable {
        struct Doc: Encodable { let id: String, version: Int, data: JSONValue }
        let app = "Kel Engage", format = 1, exported: String, copied: String?, collections: [String: [Doc]]
    }

    var lists: [String: [StoreDoc]] {
        Dictionary(grouping: docs.filter { $0.deleted != true && $0.data != nil }, by: \.collection).mapValues { $0.sorted { $0.id < $1.id } }
    }

    /// Writes the files and zips them. The last export's are removed first.
    func write(in folder: URL = .temporaryDirectory.appending(path: "Export")) throws -> Done {
        let files = FileManager.default, lists = lists
        if files.fileExists(atPath: folder.path) { try files.removeItem(at: folder) }
        let name = "Kel Engage \(day)", root = folder.appending(path: name), sheets = root.appending(path: "Spreadsheets")
        try files.createDirectory(at: sheets, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let all = Everything(exported: Date.now.ISO8601Format(), copied: copied?.ISO8601Format(),
                             collections: lists.mapValues { $0.map { .init(id: $0.id, version: $0.version, data: $0.data ?? .null) } })
        try encoder.encode(all).write(to: root.appending(path: "Everything.json"))
        for (list, docs) in lists where list != "feedback_pictures" {
            try Data(Self.csv(docs).utf8).write(to: sheets.appending(path: "\(list).csv"))
        }
        if let unsent { try unsent.write(to: root.appending(path: "Not Sent Yet.json")) }
        if let routes { try routes.write(to: root.appending(path: "Routes.json")) }
        try Data(readMe(lists).utf8).write(to: root.appending(path: "Read Me.txt"))

        let zip = folder.appending(path: "\(name).zip")
        var problem: NSError?, failed: Error?
        // The system zips a folder that's read for uploading.
        NSFileCoordinator().coordinate(readingItemAt: root, options: .forUploading, error: &problem) { made in
            do { try files.copyItem(at: made, to: zip) } catch { failed = error }
        }
        if let error = problem ?? failed { throw error }
        try files.removeItem(at: root)
        return Done(file: zip, documents: lists.values.reduce(0) { $0 + $1.count }, lists: lists.count)
    }

    private func readMe(_ lists: [String: [StoreDoc]]) -> String {
        """
        Kel Engage, exported \(day)

        Everything.json    Every list with all its details. Keep this one: it's the full backup.
        Spreadsheets       The same lists, one each, for Numbers or Excel.
        \(routes == nil ? "" : "Routes.json        The running routes drawn on this iPhone.\n")\(unsent == nil ? "" : "Not Sent Yet.json  Changes that were still waiting for a connection.\n")
        Removed and archived things are included, marked as removed.
        Runs and workouts stay in Apple Health and aren't here.
        \(lists.keys.contains { $0.hasPrefix("soul") } ? "Your Soul lists are included. Anyone who has this file can read them.\n" : "Soul isn't included: this iPhone isn't allowed to read it.\n")
        \(lists.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value.count)" }.joined(separator: "\n"))
        """
    }

    // MARK: Spreadsheets

    private static let first = ["id", "date", "title", "name", "text", "kind", "status"]

    /// One row a document, one column for every detail any of them has; a list inside a document is written as JSON.
    static func csv(_ docs: [StoreDoc]) -> String {
        let rows = docs.map { doc in (doc.data?.object ?? [:]).merging(["id": .string(doc.id)]) { $1 } }
        let keys = Set(rows.flatMap(\.keys)), columns = first.filter(keys.contains) + keys.subtracting(first).sorted()
        let lines = [columns.map(quoted)] + rows.map { row in columns.map { cell(row[$0]) } }
        // The mark at the start tells Excel it's UTF-8.
        return "\u{FEFF}" + lines.map { $0.joined(separator: ",") }.joined(separator: "\r\n") + "\r\n"
    }

    private static func cell(_ value: JSONValue?) -> String {
        switch value {
        case nil, .null?: return ""
        // A spreadsheet would run words that start like a formula.
        case .string(let s)?: return quoted(s.first.map { "=+-@\t\r".contains($0) } == true && Double(s) == nil ? "'" + s : s)
        case .bool(let b)?: return b ? "true" : "false"
        case let other?:
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            return quoted((try? encoder.encode(other)).map { String(decoding: $0, as: UTF8.self) } ?? "")
        }
    }

    private static func quoted(_ s: String) -> String {
        s.unicodeScalars.contains { "\",\r\n".unicodeScalars.contains($0) } ? "\"" + s.replacing("\"", with: "\"\"") + "\"" : s
    }
}

/// Settings › Export Everything.
struct ExportView: View {
    @Environment(StoreCopy.self) private var copy
    @State private var done: ExportAll.Done?
    @State private var isWorking = false
    @State private var isOld = false
    @State private var problem: String?

    var body: some View {
        Form {
            Section {
                if let done {
                    LabeledContent("Ready", value: "\(done.documents.formatted()) items · \(Self.size(done.file))")
                    ShareLink(item: done.file) { Label("Save or Send", systemImage: "square.and.arrow.up") }
                } else {
                    Button { Task { await make() } } label: {
                        if isWorking { HStack { ProgressView(); Text("Making your export…") } } else { Label("Make an Export", systemImage: "shippingbox") }
                    }
                    .disabled(isWorking || !copy.isComplete)
                }
                if isOld, let at = copy.updatedAt { Text("Kel Engage couldn't be reached, so this is your lists as of \(at.formatted(date: .abbreviated, time: .shortened)).").foregroundStyle(.orange) }
                if let problem { Text(problem).foregroundStyle(.red) }
                if !copy.isComplete { Text("Your lists haven't loaded on this iPhone yet.").foregroundStyle(.secondary) }
            } footer: {
                Text("One zip file with everything in Kel Engage: a full backup, and a spreadsheet for each list. Runs and workouts stay in Apple Health. The file isn't locked, and it includes Soul if this iPhone can read it, so keep it somewhere private.")
            }
        }
        .navigationTitle("Export Everything").navigationBarTitleDisplayMode(.inline)
    }

    private func make() async {
        isWorking = true
        defer { isWorking = false }
        problem = nil
        await copy.refresh()
        isOld = copy.problem != nil
        let all = ExportAll(docs: Array(copy.docs.values), unsent: copy.waiting.isEmpty ? nil : try? JSONEncoder().encode(copy.waiting),
                            routes: RouteStore.exported(), copied: copy.updatedAt, day: ISO8601.localDay())
        do { done = try await Task.detached { try all.write() }.value } catch { problem = "The export couldn't be made: \(error.localizedDescription)" }
    }

    private static func size(_ file: URL) -> String {
        ((try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0).formatted(.byteCount(style: .file))
    }
}
