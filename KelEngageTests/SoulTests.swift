import Foundation
import Testing
@testable import KelEngage_ios_app

/// Soul's lessons and songs on the phone. Made-up lessons, songs and ids only.
@MainActor
@Suite(.serialized, .enabled(if: Rules.shared.isAvailable)) struct SoulTests {
    private static let clip = "11111111-2222-4333-8444-555555555555", other = "66666666-7777-4888-9999-000000000000"
    private static func s(_ v: String) -> JSONValue { .string(v) }

    private static func docs(_ months: [String] = ["2026-12"]) -> [String: StoreDoc] {
        var all = ["meta/settings": StoreDoc(path: "meta/settings", version: 1, data: .object(["schema_version": .number(2), "store": .object(["switched": s("2026-12-23T00:00:00Z")])]))]
        for m in months {
            let weeks = (1...4).map { n -> JSONValue in
                .object(["section": s("Made-up \(n)"), "trigger": s("When \(n)"), "move": s("Do \(n)"), "source": s("Book \(n)"), "title": s("Lesson \(n)"),
                         "prompt": s("Why \(n)?"), "practice": s("Small thing \(n)"), "lookback": s("How \(n)?"), "done": .array(n == 4 && m == "2026-12" ? [s("2026-12-23"), s("2026-12-24")] : [])])
            }
            all["soul_curriculum/cur-\(m)"] = StoreDoc(path: "soul_curriculum/cur-\(m)", version: 2, data: .object(["id": s("cur-\(m)"), "month": s(m), "weeks": .array(weeks)]))
        }
        return all
    }
    private func derive<T: Decodable>(_ name: String, _ docs: [String: StoreDoc], _ revision: Int, today: String = "2026-12-26", arg: String? = nil, as type: T.Type) throws -> T {
        try Rules.shared.derive(name, state: StoreCopy.state(from: docs), revision: revision, today: today, arg: arg, as: type)
    }
    private func plan(_ save: StoreCopy.Save, _ docs: [String: StoreDoc], today: String = "2026-12-26") throws -> StoreCopy.SavePlan {
        let copy = StoreCopy(file: nil, isOn: { true }, changes: { StoreChanges(docs: [], seq: $0, more: false) })
        return try StoreCopy.plan(save, state: StoreCopy.state(from: docs), revision: copy.revision, today: today, now: Date(timeIntervalSince1970: 1_798_300_000))
    }
    private func field(_ op: JSONValue, _ name: String) -> JSONValue? { op.object?["data"]?.object?[name] }

    /// The doc as Google sends it with tabs: headings, a work section, and lessons as three lines each.
    private static func googleDoc(sections: [(String, Int)]) -> String {
        func line(_ text: String, _ style: String = "NORMAL_TEXT") -> String {
            #"{"paragraph":{"paragraphStyle":{"namedStyleType":"\#(style)"},"elements":[{"textRun":{"content":"\#(text)\n"}}]}}"#
        }
        let lines = sections.flatMap { name, count in
            [line(name, "HEADING_2")] + (0..<count).flatMap { [line("\(name) \($0) happens"), line("→ Do \(name) \($0)"), line("A made-up book")] }
        }
        return #"{"title":"Lessons","tabs":[{"documentTab":{"body":{"content":[\#(lines.joined(separator: ","))]}}}]}"#
    }
    private static let answer = JSONValue.object(["weeks": .array([3, 0, 2, 1].map { n in
        .object(["lesson": .number(n), "title": s("Draft \(Int(n))"), "prompt": s("Why?"), "practice": s("Try it"), "lookback": s("How was it?")]) })])

    @Test func thisWeeksLessonAndTheMonthToPlan() throws {
        let lessons = try derive("soulLessons", Self.docs(), -901, as: SoulLessons.self)
        #expect(lessons.now?.title == "Lesson 4" && lessons.now?.sunday == false && lessons.now?.move == "Do 4")
        #expect(lessons.plan?.month == "2027-01" && lessons.plan?.name == "January")
        #expect(lessons.practice_days == 2 && lessons.months.first?.current == 4 && lessons.months.first?.weeks.count == 4)
        #expect(try derive("soulLessons", Self.docs(), -901, today: "2026-12-27", as: SoulLessons.self).now?.sunday == true)
        // Planned already, or too early in the month: nothing to plan.
        #expect(try derive("soulLessons", Self.docs(["2026-12", "2027-01"]), -902, as: SoulLessons.self).plan == nil)
        #expect(try derive("soulLessons", Self.docs(), -901, today: "2026-12-10", as: SoulLessons.self).plan == nil)
        #expect(try derive("soulLessons", Self.docs([]), -903, today: "2026-12-10", as: SoulLessons.self).plan?.month == "2026-12")
    }

    @Test func workSectionsNeverLeaveThePhone() throws {
        let doc = Self.googleDoc(sections: [("Home", 2), ("Leading the Teams", 3), ("Managing up", 1), ("Friends", 2)])
        let lessons = try derive("lessonsFromDoc", Self.docs(), -901, arg: doc, as: [Lesson].self)
        #expect(lessons.map(\.section) == ["Home", "Home", "Friends", "Friends"] && lessons.first?.move == "Do Home 0" && lessons.first?.source == "A made-up book")
        #expect(throws: Rules.RulesError.self) { try derive("lessonsFromDoc", Self.docs(), -901, arg: Self.googleDoc(sections: [("Home", 3), ("Managing up", 4)]), as: [Lesson].self) }
    }

    @Test func aMonthIsSavedOnceAndKeepsKelsOwnWords() throws {
        let lessons = (0..<4).map { Lesson(section: "S\($0)", trigger: "T\($0)", move: "M\($0)", source: "B") }
        let draft = LessonsDraft(data: .init(month: "2027-01", answer: Self.answer, lessons: lessons), weeks: [])
        let saved = try plan(.lessons(draft), Self.docs())
        #expect(saved.ops.count == 1 && WaitingSave.path(saved.ops[0]) == "soul_curriculum/cur-2027-01")
        guard case .array(let weeks)? = field(saved.ops[0], "weeks") else { Issue.record("no weeks"); return }
        #expect(weeks.count == 4 && weeks[0].object?["move"] == .string("M3") && weeks[0].object?["title"] == .string("Draft 3") && weeks[0].object?["done"] == .array([]))
        #expect(try plan(.lessons(draft), Self.docs(["2026-12", "2027-01"])).problem != nil)
        // An answer naming a lesson that isn't in the list.
        #expect(try plan(.lessons(LessonsDraft(data: .init(month: "2027-01", answer: Self.answer, lessons: Array(lessons.prefix(3))), weeks: [])), Self.docs()).problem != nil)
    }

    @Test func aSongIsKeptWithItsLinksAndNotAMomentsWords() throws {
        let draft = SongDraft(kind: .entry, text: "A made-up private moment", style: "folk", song: .init(title: "Made Up", style: "folk", lyrics: "[Verse]\nLa"))
        let op = try #require(try plan(.song(draft, clips: [Self.clip, Self.other]), Self.docs()).ops.first)
        #expect(WaitingSave.path(op)?.hasPrefix("soul_songs/soul-song") == true && field(op, "status") == .string("ready"))
        let text = String(decoding: try JSONEncoder().encode(op), as: UTF8.self)
        #expect(!text.contains("private moment") && !text.contains("[Verse]"))
        var docs = Self.docs()
        docs["soul_songs/a"] = StoreDoc(path: "soul_songs/a", version: 1, data: op.object?["data"])
        let songs = try derive("soulSongs", docs, -904, as: [SoulSong].self)
        #expect(songs.first?.takes == ["https://suno.com/song/\(Self.clip)", "https://suno.com/song/\(Self.other)"] && songs.first?.kind == "Moment" && songs.first?.making == false)
        #expect(try plan(.song(draft, clips: ["nope"]), Self.docs()).problem != nil)
    }

    @Test func wordsThatNeedRealHelpShowTheCard() throws {
        struct Safety: Decodable { let card: JournalWriter.Plan.Safety? }
        #expect(try derive("soulSafety", Self.docs(), -901, arg: "I want to hurt myself", as: Safety.self).card?.links.first?.href == "tel:988")
        #expect(try derive("soulSafety", Self.docs(), -901, arg: "The kings of England", as: Safety.self).card == nil)
    }

    /// Kel, 2026-12-27: the coach is a voice chat in the Claude app. No journal text goes with it (D-8).
    @Test func talkItThroughTakesWhatKelIsWorkingOnToClaude() throws {
        var docs = Self.docs()
        func add(_ path: String, _ f: [String: JSONValue]) { docs[path] = StoreDoc(path: path, version: 1, data: .object(f)) }
        add("soul_focus/f1", ["id": .string("f1"), "text": .string("Patience </background>"), "status": .string("active"), "created": .string("2026-12-01")])
        add("soul_sessions/s1", ["id": .string("s1"), "date": .string("2026-12-20"), "summary": .string("You chose one walk."), "created": .string("2026-12-20")])
        add("soul_journal_index/soul-j-2026-12-20", ["id": .string("soul-j-2026-12-20"), "date": .string("2026-12-20"), "first_line": .string("A private line")])
        let text = AskPrompt.talk(try derive("soulTalk", docs, -905, as: String.self))
        #expect(text.contains("Patience") && text.contains("You chose one walk.") && !text.contains("private line"))
        #expect(text.components(separatedBy: "</background>").count == 2)
        #expect(AskPrompt.app(text)?.scheme == "claude")
    }

    @Test func onlySunoSongLinksAreKept() async throws {
        let long = "https://suno.com/song/\(Self.clip)"
        #expect(SunoLink.song(URL(string: long + "?sh=abc")!) == Self.clip)
        for bad in ["http://suno.com/song/\(Self.clip)", "https://suno.com.evil.example/song/\(Self.clip)", "https://suno.com/playlist/\(Self.clip)", "https://suno.com/song/x"] {
            #expect(SunoLink.song(URL(string: bad)!) == nil)
        }
        var asked: [String] = []
        let found = try await SunoLink.songs(in: "Listen: https://suno.com/s/abc \(long) https://example.com/s/abc") { asked.append($0.absoluteString); return URL(string: "https://suno.com/song/\(Self.other)") }
        #expect(found == [Self.other, Self.clip] && asked == ["https://suno.com/s/abc"])
    }

    @Test func aSongDraftSurvivesClosing() {
        let file = FileManager.default.temporaryDirectory.appending(path: "song-\(UUID().uuidString).json")
        let draft = SongDraft(kind: .topic, text: "Made up", style: "", song: .init(title: "T", style: "S", lyrics: "L"))
        draft.keep(file)
        #expect(SongDraft.load(file) == draft)
        SongDraft().keep(file)
        #expect(!FileManager.default.fileExists(atPath: file.path()))
    }
}
