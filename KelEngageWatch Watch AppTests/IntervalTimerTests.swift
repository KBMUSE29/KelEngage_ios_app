import Foundation
import Testing
import WatchKit
@testable import KelEngageWatch_Watch_App

struct IntervalTimerTests {
    let plan = IntervalPlan(work: 30, rest: 10, rounds: 3)

    @Test func theStepsFollowTheClock() {
        #expect(plan.total == 110)
        #expect(plan.step(at: 0) == .init(phase: .work, round: 1, start: 0, end: 30))
        #expect(plan.step(at: 29.9)?.phase == .work)
        #expect(plan.step(at: 30) == .init(phase: .rest, round: 1, start: 30, end: 40))
        #expect(plan.step(at: 40) == .init(phase: .work, round: 2, start: 40, end: 70))
        // No break after the last round.
        #expect(plan.step(at: 109.9) == .init(phase: .work, round: 3, start: 80, end: 110))
        #expect(plan.step(at: 110) == nil)
        #expect(IntervalPlan(work: 60, rest: 30, rounds: 1).total == 60)
    }

    @Test func anHourIsTheMost() {
        #expect(IntervalPlan(work: 60, rest: 60, rounds: 30).fits)
        #expect(!IntervalPlan(work: 300, rest: 60, rounds: 20).fits)
        #expect(IntervalPlan.seconds == IntervalPlan.seconds.sorted() && Set(IntervalPlan.seconds).count == IntervalPlan.seconds.count)
        #expect([15, 30].allSatisfy(IntervalPlan.seconds.contains))
        #expect(IntervalPlan.clock(75) == "1:15" && IntervalPlan.clock(5) == "0:05")
    }

    /// Kel, 2026-12-31: five seconds to get in place after Start.
    @Test func startCountsDownFirst() {
        #expect(plan.step(at: -5) == .init(phase: .ready, round: 1, start: -5, end: 0))
        #expect(plan.step(at: -0.1)?.phase == .ready && plan.step(at: 0)?.phase == .work)
        var taps: [WKHapticType] = []
        let runner = IntervalRunner(tap: { taps.append($0) }, log: { _ in }), t = Date.now
        runner.start(plan, now: t)
        #expect(runner.step?.phase == .ready && taps == [.click])
        // A pause holds the countdown too.
        runner.pause(now: t.addingTimeInterval(2))
        runner.resume(now: t.addingTimeInterval(60))
        runner.update(now: t.addingTimeInterval(62.9))
        #expect(runner.step?.phase == .ready)
        runner.update(now: t.addingTimeInterval(63.1))
        #expect(runner.step?.phase == .work && taps == [.click, .start])
        runner.close()
    }

    @Test func aSavedWorkoutIsLoggedOnceAndOnlyWhenDone() {
        let workout = IntervalWorkout(name: "Made up", work: 30, rest: 10, rounds: 3, exercises: ["Squats", "Push-ups"])
        #expect([1, 2, 3].map { workout.exercise(round: $0) } == ["Squats", "Push-ups", "Squats"])
        #expect(workout.shares.map(\.name) == ["Squats", "Push-ups"] && workout.shares.map(\.seconds) == [70, 40] && workout.shares.map(\.rounds) == [2, 1])
        var logged: [IntervalFinish] = []
        let runner = IntervalRunner(tap: { _ in }, log: { logged.append($0) }), t = Date.now
        runner.start(workout.plan, workout: workout, now: t)
        runner.update(now: t.addingTimeInterval(60))
        runner.close()
        #expect(logged.isEmpty, "ended early")
        runner.start(workout.plan, workout: workout, now: t)
        runner.update(now: t.addingTimeInterval(116))
        runner.update(now: t.addingTimeInterval(120))
        #expect(logged.count == 1 && logged[0].workout == workout && IntervalFinish(logged[0].message) == logged[0])
        runner.start(plan, now: t)
        runner.update(now: t.addingTimeInterval(500))
        #expect(logged.count == 1, "times set on the watch are only a timer")
        runner.close()
    }

    @Test func tapsOncePerStepAndAPauseStopsTheClock() {
        var taps: [WKHapticType] = []
        let runner = IntervalRunner(tap: { taps.append($0) }, log: { _ in }), t = Date.now
        // The countdown is over at t.
        runner.start(plan, now: t.addingTimeInterval(-5))
        taps = []
        runner.update(now: t.addingTimeInterval(5))
        #expect(taps == [.start])
        runner.update(now: t.addingTimeInterval(31))
        #expect(taps == [.start, .stop])
        runner.pause(now: t.addingTimeInterval(35))
        runner.update(now: t.addingTimeInterval(500))
        #expect(runner.step?.phase == .rest && taps.count == 2)
        runner.resume(now: t.addingTimeInterval(600))
        runner.update(now: t.addingTimeInterval(604))
        #expect(runner.step?.phase == .rest)
        runner.update(now: t.addingTimeInterval(605))
        #expect(runner.step?.round == 2 && taps == [.start, .stop, .start])
        // Woken late: straight to the end, with one tap.
        runner.update(now: t.addingTimeInterval(5000))
        #expect(runner.isDone && taps == [.start, .stop, .start, .success])
        runner.close()
        #expect(!runner.isShown)
    }
}
