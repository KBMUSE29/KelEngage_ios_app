import Foundation

// Interval timer, shared by the watch (which runs it) and the iPhone (which keeps the saved workouts and logs finished ones).

/// What to do, and where in it a given second falls. The last round has no break after it.
nonisolated struct IntervalPlan: Equatable {
    /// `ready` is the countdown after Start, at seconds below zero.
    enum Phase: Equatable { case ready, work, rest }
    struct Step: Equatable { let phase: Phase, round: Int, start: Int, end: Int }

    var work: Int, rest: Int, rounds: Int

    /// Seconds to get in place after Start (Kel, 2026-12-31).
    static let lead = 5
    /// The longest the watch lets an app keep running with the wrist down.
    static let longest = 3600
    static let seconds = Array(stride(from: 5, to: 60, by: 5)) + Array(stride(from: 60, to: 300, by: 15)) + Array(stride(from: 300, through: 1200, by: 60))
    static let roundChoices = Array(1...50)

    var total: Int { work * rounds + rest * (rounds - 1) }
    var fits: Bool { total + Self.lead <= Self.longest }

    /// Nil once it's over.
    func step(at elapsed: TimeInterval) -> Step? {
        guard elapsed >= 0 else { return Step(phase: .ready, round: 1, start: -Self.lead, end: 0) }
        guard elapsed < TimeInterval(total) else { return nil }
        let cycle = work + rest, index = Int(elapsed) / cycle, start = index * cycle
        return elapsed < TimeInterval(start + work)
            ? Step(phase: .work, round: index + 1, start: start, end: start + work)
            : Step(phase: .rest, round: index + 1, start: start + work, end: start + cycle)
    }

    static func clock(_ seconds: Int) -> String { "\(seconds / 60):" + String(format: "%02d", seconds % 60) }
}

/// A set of exercises Kel does to the timer, one a round, starting over after the last. Kept on the iPhone and sent to the watch.
nonisolated struct IntervalWorkout: Codable, Equatable, Identifiable {
    var id = UUID().uuidString.lowercased()
    var name = ""
    var work = 30, rest = 15, rounds = 8
    var exercises: [String] = []
    /// Logged with 0 calories, because the Watch's own total for the day has them.
    var countedByWatch = false

    var plan: IntervalPlan { IntervalPlan(work: work, rest: rest, rounds: rounds) }
    func exercise(round: Int) -> String? { exercises.isEmpty ? nil : exercises[(round - 1) % exercises.count] }

    /// Seconds for each exercise, in the order they're done: its rounds and the breaks after them, as the calorie table counts
    /// strength exercise (`strengthMinutes` includes the rest between sets).
    var shares: [(name: String, seconds: Int, rounds: Int)] {
        var list: [(name: String, seconds: Int, rounds: Int)] = []
        for round in 1...max(1, rounds) {
            let name = exercise(round: round) ?? self.name, time = work + (round < rounds ? rest : 0)
            if let i = list.firstIndex(where: { $0.name == name }) { list[i].seconds += time; list[i].rounds += 1 } else { list.append((name, time, 1)) }
        }
        return list
    }
}

/// A saved workout done to the end, on its way from the watch to the iPhone. Its id makes sure it's logged once.
nonisolated struct IntervalFinish: Codable, Equatable, Identifiable {
    var id = UUID().uuidString.lowercased()
    let workout: IntervalWorkout
    /// The day it was done, YYYY-MM-DD.
    let date: String

    static let key = "intervalDone"
    var message: [String: Any] { (try? JSONEncoder().encode(self)).map { [Self.key: $0] } ?? [:] }
    init(workout: IntervalWorkout, date: String) { self.workout = workout; self.date = date }
    init?(_ message: [String: Any]) {
        guard let data = message[Self.key] as? Data, let made = try? JSONDecoder().decode(Self.self, from: data) else { return nil }
        self = made
    }
}
