import Foundation
import Testing
@testable import KelEngageWatch_Watch_App

struct ClockTests {
    /// Where the teeth of two wheels meet, one must have a tooth exactly where the other has a gap, at any moment.
    private func meshes(_ a: Cog, _ angleA: Double, _ b: Cog, _ angleB: Double) -> Bool {
        let toward = atan2(b.center.y - a.center.y, b.center.x - a.center.x), step = 2 * Double.pi
        let teeth = (toward - angleA) * Double(a.teeth) / step + (toward + .pi - angleB) * Double(b.teeth) / step
        return abs(abs(teeth.remainder(dividingBy: 1)) - 0.5) < 0.001
    }

    @Test(arguments: [0.0, 7.3, 59.9, 60.1, 86_399, 820_000_000.25]) func everyPairOfWheelsMeshes(t: Double) {
        let a = Movement.angles(at: t)
        #expect(meshes(Movement.great, a.great, Movement.first, a.first))
        #expect(meshes(Movement.great, a.great, Movement.third, a.third))
        #expect(meshes(Movement.third, a.third, Movement.fourth, a.fourth))
        #expect(meshes(Movement.fourth, a.fourth, Movement.escape, a.escape))
        for (cog, angle) in zip(Movement.corners, a.corners) { #expect(meshes(Movement.ring, a.ring, cog, angle)) }
    }

    @Test func meshingWheelsTouchAndHaveTheSameTeeth() {
        for (a, b) in [(Movement.great, Movement.third), (Movement.fourth, Movement.escape), (Movement.ring, Movement.corners[0]), (Movement.ring, Movement.corners[3])] {
            #expect(abs(hypot(a.center.x - b.center.x, a.center.y - b.center.y) - a.radius - b.radius) < 0.5)
            #expect(abs(a.radius / Double(a.teeth) - b.radius / Double(b.teeth)) < 0.01)
        }
    }

    @Test func theHandsTellTheTime() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/Denver"))
        let date = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 15, minute: 30, second: 15)))
        let hands = Movement.hands(date, calendar: calendar), degrees = 180 / Double.pi
        #expect(abs(hands.hour * degrees - 105.125) < 0.001)
        #expect(abs(hands.minute * degrees - 181.5) < 0.001)
        #expect(abs(hands.second * degrees - 90) < 0.001)
    }

    @Test func readingsComeFromTheSnapshotWithoutWhatWasCheckedOff() throws {
        let snap = try #require(try JSONDecoder().decode(StateResponse.self, from: Data(CompanionContractTests.stateJSON.utf8)).snapshot)
        let r = ClockReadings(snapshot: snap, unsent: 2, today: "2026-10-07", isCheckedOff: { $0 == "todo-1" || $0 == "t-fin-1" }, isPlanDone: { $0 == "p1" })
        #expect(r.caloriesEaten == 1240)
        #expect(r.caloriesLeft == 760 && abs(r.energy - 0.38) < 0.001)
        #expect(r.todos == 1)
        #expect(r.actions == 1)
        #expect(r.trainingLeft == 0)
        #expect(r.overdue == 1)
        #expect(r.unsent == 2)
        let none = ClockReadings(snapshot: nil, isCheckedOff: { _ in false }, isPlanDone: { _ in false })
        #expect(!none.hasData && none.caloriesLeft == nil)
    }

    @MainActor @Test func everyPartIsDrawn() {
        #expect(ClockParts.shared.all.count == 30)
    }

    @MainActor @Test func theHeartRateIsTheLatestAndGoesStale() {
        let heart = HeartRate(), now = Date.now
        #expect(heart.bpm(at: now) == nil)
        heart.take(71, at: now.addingTimeInterval(-60))
        heart.take(99, at: now.addingTimeInterval(-600))
        heart.take(0, at: now)
        #expect(heart.bpm(at: now) == 71)
        #expect(heart.bpm(at: now.addingTimeInterval(HeartRate.keeps)) == nil)
    }

    @Test(arguments: [48.0, 60, 172]) func thePulseBeatsOncePerHeartbeat(bpm: Double) {
        let step = 0.002, glow = stride(from: 0.0, to: 60, by: step).map { HeartRate.glow(at: $0, bpm: bpm) }
        let beats = zip(glow, glow.dropFirst()).filter { $0 < 0.8 && $1 >= 0.8 }.count
        #expect(beats == Int(bpm))
    }

    @Test func onlyTheComplicationsLinkOpensTheClock() {
        #expect(FaceLink(URL(string: "kelengage-watch://clock")!) == .clock)
        #expect(FaceLink(URL(string: "kelengage-watch://intervals")!) == .intervals)
        #expect(FaceLink(URL(string: "kelengage-watch://more")!) == nil)
        #expect(FaceLink(URL(string: "https://clock")!) == nil)
    }
}
