import Foundation
import Testing
@testable import KelEngage_ios_app

/// Sets said to the watch (Kel, 2026-12-31). All made up.
@MainActor
@Suite(.serialized, .enabled(if: Rules.shared.isAvailable)) struct VoiceWorkoutTests {
    private func rows(_ phrases: String...) throws -> [String] {
        let read = try answer(phrases)
        return (read.rows ?? []).map { r in
            let pounds = Double(r.weightKg).map { " @\(Int(($0 / 0.45359237).rounded()))" } ?? ""
            return r.kind == "strength" ? "\(r.activity) \(r.sets)x\(r.reps)\(pounds)" : "\(r.activity) \(r.minutes)m"
        }
    }
    private static let docs = [
        "meta/settings": StoreDoc(path: "meta/settings", version: 1, data: .object(["schema_version": .number(2), "store": .object(["switched": .string("2026-12-23T00:00:00Z")]), "health": .object(["units": .string("imperial")])])),
        "entries/w1": StoreDoc(path: "entries/w1", version: 1, data: .object(["id": .string("w1"), "type": .string("weight"), "kg": .number(99), "date": .string("2026-12-20"), "deleted": .bool(false)])),
    ]
    private func answer(_ phrases: [String]) throws -> ExerciseAnswer {
        let arg = String(decoding: try JSONSerialization.data(withJSONObject: ["phrases": phrases, "date": "2026-12-31"]), as: UTF8.self)
        return try Rules.shared.derive("spokenSets", state: StoreCopy.state(from: Self.docs), revision: .random(in: -99_999 ... -10_000), today: "2026-12-31", arg: arg, as: ExerciseAnswer.self)
    }

    @Test func readsASetHoweverItIsSaid() throws {
        #expect(try rows("Twelve goblet squats at 35 pounds.") == ["Goblet squat 1x12 @35"])
        #expect(try rows("Goblet squats, 12 reps, 35 pounds") == ["Goblet squat 1x12 @35"])
        #expect(try rows("3 sets of 10 bench press at 135") == ["Bench press 3x10 @135"])
        #expect(try rows("Bench press 135 for 8") == ["Bench press 1x8 @135"])
        #expect(try rows("5 x 5 squats 185") == ["Squats 5x5 @185"])
        #expect(try rows("10 curls with two 25 pound dumbbells") == ["Curls 1x10 @25"])
        #expect(try rows("bodyweight squats 20 reps") == ["Squats 1x20"])
        #expect(try rows("2 sets of 10 leg press 200 pounds") == ["Leg press 2x10 @200"])
        #expect(try rows("Plank for 45 seconds") == ["Plank 0.75m"])
        #expect(try rows("I did fifteen kettlebell swings with a 40 pound kettlebell") == ["Kettlebell swings 1x15 @40"])
    }

    @Test func buildsTheWorkoutAsItGoes() throws {
        #expect(try rows("12 squats and 10 push-ups", "12 squats, then 10 push-ups") == ["Squats 2x12", "Push-ups 2x10"])
        #expect(try rows("Three sets of ten squats", "another set", "same again, 8 reps at 45 pounds") == ["Squats 4x10", "Squats 1x8 @45"])
        let read = try answer(["hello there", "10 more", "12 dips"])
        #expect(read.missed == ["hello there", "10 more"] && read.rows?.map(\.activity) == ["Dips"])
        // The table's calories for the weigh-in, never the speech's.
        #expect(Int(read.rows?.first?.calories ?? "") ?? 0 > 0)
    }

    @Test func theRowsSaveAsTheyAreShown() throws {
        let made = try #require(try answer(["12 goblet squats at 35 pounds", "same again", "10 burpees"]).rows)
        let p = try StoreCopy.plan(.exercise(date: "2026-12-31", rows: made.compactMap(\.jsonValue)), state: StoreCopy.state(from: Self.docs), revision: .random(in: -99_999 ... -10_000), today: "2026-12-31", now: .now)
        let saved = p.ops.compactMap { $0.object?["data"]?.object }
        #expect(p.problem == nil && saved.compactMap { $0["activity"] } == [.string("Goblet squat"), .string("Burpees")])
        #expect(saved.first?["sets"] == .array(Array(repeating: .object(["exercise": .string("Goblet squat"), "reps": .number(12), "weightKg": .number(15.876)]), count: 2)))
    }

    @Test func nothingSaidIsLostOrDoubled() async {
        let prefix = "test-" + UUID().uuidString
        defer { for f in ["-workouts.json", "-closed.json"] { Files.remove(prefix + f) } }
        var told: [VoiceHeard] = [], fails = true
        let read: (URL) async throws -> String = { url in
            if fails { throw CocoaError(.featureUnsupported) }
            return String(decoding: try Data(contentsOf: url), as: UTF8.self)
        }
        let book = VoiceBook(prefix: prefix, read: read, tell: { told.append($0) })
        let t = Date.now, a = VoiceClip(id: "a", workout: "w", at: t), b = VoiceClip(id: "b", workout: "w", at: t.addingTimeInterval(60))
        book.receive(b, sound: Data("10 push-ups".utf8))
        book.receive(a, sound: Data("12 squats".utf8))
        book.receive(a, sound: Data("12 squats".utf8))
        await book.hear()
        #expect(book.workouts[0].sets.map(\.id) == ["a", "b"] && book.workouts[0].phrases.isEmpty && book.problem != nil)
        // The app was closed: what waited is still there.
        fails = false
        let again = VoiceBook(prefix: prefix, read: read, tell: { told.append($0) })
        await again.hear()
        #expect(again.workouts[0].phrases == ["12 squats", "10 push-ups"] && told.map(\.clip) == ["a", "b"])
        #expect(!FileManager.default.fileExists(atPath: again.sound("a").path), "the sound goes once it's text")
        #expect(again.toCheck.isEmpty, "not over yet")
        // One recording is still on its way.
        again.receive(VoiceEnd(workout: "w", started: t, ended: t.addingTimeInterval(600), clips: ["a", "b", "c"]))
        #expect(again.toCheck.isEmpty && again.workouts[0].isReady(t.addingTimeInterval(3 * 3600)))
        again.receive(VoiceClip(id: "c", workout: "w", at: t.addingTimeInterval(90)), sound: Data())
        await again.hear()
        #expect(again.toCheck.count == 1 && again.workouts[0].phrases.count == 2)
        again.remove("w")
        again.receive(a, sound: Data("12 squats".utf8))
        again.receive(VoiceEnd(workout: "w", started: t, ended: t, clips: ["a"]))
        #expect(again.workouts.isEmpty && VoiceBook(prefix: prefix).workouts.isEmpty, "a late copy doesn't bring it back")
    }

    @Test func messagesSurviveTheTrip() {
        let clip = VoiceClip(workout: "w", at: .now), end = VoiceEnd(workout: "w", started: .now, ended: .now, clips: ["a"], thrownAway: true)
        #expect(VoiceClip(clip.message)?.id == clip.id && VoiceEnd(end.message)?.thrownAway == true && VoiceClip(end.message) == nil)
    }
}
