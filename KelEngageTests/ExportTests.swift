import Foundation
import Testing
@testable import KelEngage_ios_app

/// Settings › Export Everything, on made-up documents.
@MainActor struct ExportTests {
    private func doc(_ path: String, _ data: [String: JSONValue]) -> StoreDoc { StoreDoc(path: path, version: 3, data: .object(data)) }

    @Test func aSpreadsheetKeepsEveryDetail() {
        let csv = ExportAll.csv([doc("tasks/a", ["title": .string("Say \"hi\", twice"), "order": .number(2), "places": .array([.string("home")])]),
                                 doc("tasks/b", ["title": .string("=SUM(A1)"), "done": .bool(true), "notes": .string("one\ntwo"), "due": .null, "amount": .string("-5")])])
        #expect(csv == "\u{FEFF}id,title,amount,done,due,notes,order,places\r\n"
            + "a,\"Say \"\"hi\"\", twice\",,,,,2,\"[\"\"home\"\"]\"\r\n"
            + "b,'=SUM(A1),-5,true,,\"one\ntwo\",,\r\n")
    }

    @Test func everythingIsInOneZip() throws {
        let folder = URL.temporaryDirectory.appending(path: "ExportTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let all = ExportAll(docs: [doc("tasks/a", ["title": .string("Books")]), doc("entries/e", ["deleted": .bool(true)]), doc("soul_focus/s", [:]),
                                   StoreDoc(path: "briefings/gone", version: 1, data: nil, deleted: true)], unsent: Data("[]".utf8), routes: nil, copied: .now, day: "2027-01-01")
        let done = try all.write(in: folder)
        #expect(done.documents == 3 && done.lists == 3 && done.file.lastPathComponent == "Kel Engage 2027-01-01.zip")
        let zip = try Data(contentsOf: done.file)
        #expect(zip.starts(with: [0x50, 0x4B]))
        // A zip lists its files' names as they are.
        for name in ["Everything.json", "Spreadsheets/tasks.csv", "Spreadsheets/entries.csv", "Not Sent Yet.json", "Read Me.txt"] { #expect(zip.range(of: Data(name.utf8)) != nil, "\(name)") }
        #expect(zip.range(of: Data("Routes.json".utf8)) == nil)
        // A second one replaces the first.
        _ = try all.write(in: folder)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["Kel Engage 2027-01-01.zip"])
    }
}
