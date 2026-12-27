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

    @Test func tapsOncePerStepAndAPauseStopsTheClock() {
        var taps: [WKHapticType] = []
        let runner = IntervalRunner { taps.append($0) }, t = Date.now
        runner.start(plan, now: t)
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
