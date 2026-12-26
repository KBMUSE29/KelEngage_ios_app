import Foundation
import Testing
import UIKit
@testable import KelEngage_ios_app

/// Feedback from the phone, with made-up documents only.
@MainActor
struct FeedbackTests {
    private static let now = Date(timeIntervalSince1970: 1_798_300_000)
    private static func item(_ id: String, _ status: String, _ more: [String: JSONValue] = [:]) -> (String, StoreDoc) {
        ("feedback/\(id)", StoreDoc(path: "feedback/\(id)", version: 3, data: .object([
            "id": .string(id), "kind": .string("idea"), "panel": .string("actions"), "text": .string("Made up \(id)"), "screen": .string("Snapshot"),
            "status": .string(status), "created": .string("2026-12-20T10:00:00Z"), "images": .array([])].merging(more) { $1 })))
    }
    private static func docs(_ items: (String, StoreDoc)...) -> [String: StoreDoc] {
        var all = Dictionary(uniqueKeysWithValues: items)
        all["meta/settings"] = StoreDoc(path: "meta/settings", version: 1, data: .object(["schema_version": .number(2), "store": .object(["switched": .string("2026-12-23T00:00:00Z")])]))
        return all
    }
    private func plan(_ save: StoreCopy.Save, _ docs: [String: StoreDoc]) throws -> StoreCopy.SavePlan {
        let copy = StoreCopy(file: nil, isOn: { true }, changes: { StoreChanges(docs: [], seq: $0, more: false) })
        return try StoreCopy.plan(save, state: StoreCopy.state(from: docs), revision: copy.revision, today: "2026-12-26", now: Self.now)
    }
    private func field(_ op: JSONValue, _ name: String) -> JSONValue? { op.object?["data"]?.object?[name] }

    private static func draft(pictures: Int = 2, text: String = "Move this button") -> FeedbackDraft {
        FeedbackDraft(kind: .idea, text: text, panel: "health", place: "Body", isAboutPhone: true,
                      shots: (0..<pictures).map { FeedbackShot(id: "fp-test\($0)", jpeg: Data([0xFF, 0xD8, UInt8($0)])) })
    }

    @Test func aMarkedUpItemIsOneCommitOfNewDocuments() throws {
        let plan = try plan(.feedbackAdd(Self.draft()), Self.docs())
        #expect(plan.ops.count == 3)
        #expect(plan.ops.allSatisfy { $0.object?["op"] == .string("set") })
        let item = plan.ops[0]
        #expect(field(item, "status") == .string("new") && field(item, "app") == .string("ios") && field(item, "screen") == .string("Body"))
        #expect(field(item, "panel") == .string("health") && field(item, "now") == .bool(false))
        #expect(field(item, "phone_pictures") == .array([.string("fp-test0"), .string("fp-test1")]))
        #expect(WaitingSave.path(plan.ops[1]) == "feedback_pictures/fp-test0")
        #expect(field(plan.ops[1], "data") == .string(Data([0xFF, 0xD8, 0]).base64EncodedString()))
        #expect(field(plan.ops[1], "feedback_id") == field(item, "id"))
    }

    @Test func wordsOrAPictureAreNeeded() throws {
        #expect(field(try plan(.feedbackAdd(Self.draft(pictures: 1, text: " ")), Self.docs()).ops[0], "text") == .string("(see pictures)"))
        #expect(try plan(.feedbackAdd(Self.draft(pictures: 0, text: " ")), Self.docs()).problem != nil)
    }

    @Test func feedbackWaitsWithNoSignalAndShowsAtOnce() async throws {
        let docs = Self.docs()
        var offline = false
        let copy = StoreCopy(file: nil, isOn: { true }) { since in
            if offline { throw CompanionAPI.APIError.temporary("Offline") }
            return StoreChanges(docs: since == 0 ? Array(docs.values) : [], seq: 1, more: false)
        }
        copy.commit = { _, _, _ in throw CompanionAPI.APIError.temporary("Offline") }
        await copy.refresh()
        offline = true
        _ = try await copy.save(.feedbackAdd(Self.draft()))
        #expect(copy.waiting.count == 1 && copy.waiting.first?.title == "Feedback: Move this button")
        let lists = try Rules.shared.derive("feedback", state: copy.state(), revision: copy.revision, today: "2026-12-26",
                                            arg: StoreCopy.isoTime(Self.now), as: FeedbackLists.self)
        #expect(lists.queued.count == 1 && lists.queued.first?.pictures.count == 2 && lists.queued.first?.ios == true)
        // The rules never need the pictures themselves.
        #expect(copy.state()["feedback_pictures"] == nil)
    }

    @Test func listsAreSortedAsOnTheWeb() throws {
        let docs = Self.docs(Self.item("a", "shipped"), Self.item("b", "new"), Self.item("c", "verified"), Self.item("d", "needs_answer", ["question": .string("Which?")]))
        let lists = try Rules.shared.derive("feedback", state: StoreCopy.state(from: docs), revision: -77, today: "2026-12-26",
                                            arg: StoreCopy.isoTime(Self.now), as: FeedbackLists.self)
        #expect(Set(lists.needs_you.map(\.id)) == ["a", "d"] && lists.queued.map(\.id) == ["b"] && lists.done.map(\.id) == ["c"])
    }

    @Test func answersFollowTheWebsRulesAndNeverHitAMovedItem() throws {
        let docs = Self.docs(Self.item("a", "shipped"), Self.item("b", "new"), Self.item("q", "needs_answer"))
        let broken = try plan(.feedbackResult("a", works: false, text: "Still too low"), docs)
        #expect(field(broken.ops[0], "status") == .string("reopened") && field(broken.ops[0], "broken_detail") == .string("Still too low"))
        #expect(field(try plan(.feedbackAnswer("q", "The top one"), docs).ops[0], "answer") == .string("The top one"))
        #expect(try plan(.feedbackResult("b", works: true), docs).problem != nil)
        // Words changed elsewhere since the sheet opened stay.
        #expect(try plan(.feedbackEdit("b", kind: .bug, text: "New words", was: "Older words"), docs).problem != nil)
        #expect(field(try plan(.feedbackEdit("b", kind: .bug, text: "New words", was: "Made up b"), docs).ops[0], "text") == .string("New words"))
    }

    @Test func fourPicturesFitInOneCommit() throws {
        // Noise is the worst case for JPEG.
        let size = CGSize(width: 440, height: 956), format = UIGraphicsImageRendererFormat.default()
        format.scale = 3
        let noisy = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            for x in stride(from: 0.0, to: size.width, by: 3) { for y in stride(from: 0.0, to: size.height, by: 3) {
                UIColor(hue: .random(in: 0...1), saturation: 1, brightness: .random(in: 0...1), alpha: 1).setFill()
                ctx.fill(CGRect(x: x, y: y, width: 3, height: 3))
            } }
        }
        let jpeg = try #require(FeedbackShot.jpeg(noisy))
        #expect(jpeg.count <= FeedbackShot.maxBytes)
        #expect(FeedbackShot.maxBytes * 4 / 3 * 4 < 1_000_000 && FeedbackShot.maxBytes * 4 / 3 < 250_000)
    }

    @Test func marksAreDrawnOntoThePicture() throws {
        let white = UIGraphicsImageRenderer(size: CGSize(width: 100, height: 200)).image { UIColor.white.setFill(); $0.fill(CGRect(x: 0, y: 0, width: 100, height: 200)) }
        let marked = Markup.flatten(white, [Mark(tool: .box, color: .red, points: [CGPoint(x: 0.2, y: 0.2), CGPoint(x: 0.8, y: 0.6)])])
        #expect(marked.size == white.size)
        #expect(marked.pngData() != white.pngData())
    }

    @Test func aDraftSurvivesTheAppClosing() {
        let file = FileManager.default.temporaryDirectory.appending(path: "draft-\(UUID().uuidString).json")
        let center = FeedbackCenter(file: file)
        center.draft = Self.draft()
        #expect(FeedbackCenter(file: file).draft == Self.draft())
        center.draft = nil
        #expect(FeedbackCenter(file: file).draft == nil)
        #expect(!FileManager.default.fileExists(atPath: file.path()))
    }
}
