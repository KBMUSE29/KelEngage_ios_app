import SwiftUI
import WatchKit

// Interval timer (Kel, 2026-12-27): exercise for a set time, take a break for a set time, for a set number of rounds.
// On the watch only: nothing is saved to Engage or to Health.

/// What to do, and where in it a given second falls. The last round has no break after it.
struct IntervalPlan: Equatable {
    enum Phase: Equatable { case work, rest }
    struct Step: Equatable { let phase: Phase, round: Int, start: Int, end: Int }

    var work: Int, rest: Int, rounds: Int

    /// The longest the watch lets an app keep running with the wrist down.
    static let longest = 3600
    static let seconds = Array(stride(from: 5, to: 60, by: 5)) + Array(stride(from: 60, to: 300, by: 15)) + Array(stride(from: 300, through: 1200, by: 60))
    static let roundChoices = Array(1...50)

    var total: Int { work * rounds + rest * (rounds - 1) }
    var fits: Bool { total <= Self.longest }

    /// Nil once it's over.
    func step(at elapsed: TimeInterval) -> Step? {
        guard elapsed < TimeInterval(total) else { return nil }
        let second = max(0, elapsed), cycle = work + rest
        let index = Int(second) / cycle, start = index * cycle
        return second < TimeInterval(start + work)
            ? Step(phase: .work, round: index + 1, start: start, end: start + work)
            : Step(phase: .rest, round: index + 1, start: start + work, end: start + cycle)
    }

    static func clock(_ seconds: Int) -> String { "\(seconds / 60):" + String(format: "%02d", seconds % 60) }
}

/// The running timer. It goes by the clock, not by counting ticks, so a late wake-up never throws it off.
@Observable final class IntervalRunner {
    static let shared = IntervalRunner()

    private(set) var plan: IntervalPlan?
    private(set) var step: IntervalPlan.Step?
    private(set) var isPaused = false
    /// The watch refused to keep the app running, so it only taps while the screen is on.
    private(set) var needsScreen = false
    /// When the timer would have started had it never been paused.
    private(set) var startedAt = Date.now
    @ObservationIgnored private var pausedAt: TimeInterval = 0
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var session: WKExtendedRuntimeSession?
    @ObservationIgnored private let tap: (WKHapticType) -> Void

    init(tap: @escaping (WKHapticType) -> Void = { WKInterfaceDevice.current().play($0) }) { self.tap = tap }

    var isShown: Bool { plan != nil }
    var isDone: Bool { plan != nil && step == nil }
    func elapsed(at now: Date = .now) -> TimeInterval { isPaused ? pausedAt : now.timeIntervalSince(startedAt) }
    func date(of second: Int) -> Date { startedAt.addingTimeInterval(TimeInterval(second)) }

    func start(_ plan: IntervalPlan, now: Date = .now) {
        close()
        self.plan = plan
        startedAt = now
        update(now: now)
        run()
    }

    func pause(now: Date = .now) {
        guard !isPaused, step != nil else { return }
        pausedAt = elapsed(at: now)
        isPaused = true
        loop?.cancel()
    }

    func resume(now: Date = .now) {
        guard isPaused else { return }
        startedAt = now.addingTimeInterval(-pausedAt)
        isPaused = false
        run()
    }

    func close() {
        loop?.cancel()
        endSession()
        plan = nil
        step = nil
        isPaused = false
        needsScreen = false
    }

    /// Moves to where the clock is now, with a tap when that's a new step: one for exercise, another for a break, a third at the end.
    func update(now: Date = .now) {
        guard let plan, !isPaused else { return }
        let next = plan.step(at: elapsed(at: now))
        guard next != step else { return }
        step = next
        switch next?.phase {
        case .work: tap(.start)
        case .rest: tap(.stop)
        case nil: tap(.success)
        }
    }

    private func run() {
        startSession()
        loop?.cancel()
        loop = Task { [weak self] in
            // A sleep with no tolerance given can end a second late.
            while let self, let step = self.step, !Task.isCancelled {
                try? await Task.sleep(for: .seconds(max(0.01, self.date(of: step.end).timeIntervalSinceNow)), tolerance: .milliseconds(20))
                guard !Task.isCancelled else { return }
                self.update()
            }
            // Long enough for the last tap to play with the wrist down.
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { self?.endSession() }
        }
    }

    private func startSession() {
        guard session?.state != .running else { return }
        let session = WKExtendedRuntimeSession()
        session.start()
        self.session = session
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self, self.session === session else { return }
            self.needsScreen = session.state != .running
        }
    }

    private func endSession() {
        if session?.state == .running { session?.invalidate() }
        session = nil
    }
}

/// Three wheels and Start. The last choices are kept.
struct IntervalSetupView: View {
    @AppStorage("intervalWork") private var work = 30
    @AppStorage("intervalRest") private var rest = 15
    @AppStorage("intervalRounds") private var rounds = 8

    var body: some View {
        let plan = IntervalPlan(work: work, rest: rest, rounds: rounds)
        VStack(spacing: 6) {
            HStack(spacing: 4) {
                wheel("Exercise", $work, IntervalPlan.seconds, IntervalPlan.clock)
                wheel("Break", $rest, IntervalPlan.seconds, IntervalPlan.clock)
                wheel("Rounds", $rounds, IntervalPlan.roundChoices) { "\($0)" }
            }
            .padding(.trailing, 10) // Clear of the page dots.
            Text(plan.fits ? "\(IntervalPlan.clock(plan.total)) in all" : "An hour at most")
                .font(.footnote).foregroundStyle(plan.fits ? Color.secondary : Color.orange)
            Button("Start") { IntervalRunner.shared.start(plan) }
                .tint(.green)
                .disabled(!plan.fits)
        }
        .navigationTitle("Intervals")
    }

    private func wheel(_ title: String, _ value: Binding<Int>, _ choices: [Int], _ text: @escaping (Int) -> String) -> some View {
        VStack(spacing: 2) {
            Text(title).font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
            Picker(title, selection: value) {
                ForEach(choices, id: \.self) { Text(text($0)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6).tag($0) }
            }
            .pickerStyle(.wheel)
            .labelsHidden()
        }
    }
}

/// Big enough to read mid-exercise: which part, how long is left, which round.
struct IntervalRunView: View {
    let runner: IntervalRunner

    var body: some View {
        VStack(spacing: 4) {
            if let plan = runner.plan, let step = runner.step {
                let color: Color = step.phase == .work ? .green : .orange
                Text(step.phase == .work ? "Exercise" : "Break").font(.title3.bold()).foregroundStyle(color)
                Group {
                    if runner.isPaused {
                        Text(IntervalPlan.clock(Int((TimeInterval(step.end) - runner.elapsed()).rounded(.up))))
                    } else {
                        Text(timerInterval: runner.date(of: step.start)...runner.date(of: step.end), countsDown: true)
                    }
                }
                .font(.system(size: 56, weight: .bold, design: .rounded).monospacedDigit())
                .minimumScaleFactor(0.6).lineLimit(1)
                .multilineTextAlignment(.center)
                Text("Round \(step.round) of \(plan.rounds)").foregroundStyle(.secondary)
                if runner.needsScreen {
                    Text("Keep the screen on to feel the taps").font(.caption2).foregroundStyle(.orange)
                }
                HStack {
                    Button { runner.close() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("End")
                    Button { runner.isPaused ? runner.resume() : runner.pause() } label: { Image(systemName: runner.isPaused ? "play.fill" : "pause.fill") }
                        .tint(color)
                        .accessibilityLabel(runner.isPaused ? "Resume" : "Pause")
                }
            } else if let plan = runner.plan {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 48)).foregroundStyle(.green)
                Text("Done").font(.title3.bold())
                Text("\(plan.rounds) \(plan.rounds == 1 ? "round" : "rounds") · \(IntervalPlan.clock(plan.total))").foregroundStyle(.secondary)
                HStack {
                    Button { runner.close() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("Close")
                    Button { runner.start(plan) } label: { Image(systemName: "arrow.clockwise") }
                        .tint(.green)
                        .accessibilityLabel("Again")
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
    }
}
