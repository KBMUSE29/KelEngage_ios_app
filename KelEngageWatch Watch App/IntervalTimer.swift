import SwiftUI
import WatchKit

// Interval timer (Kel, 2026-12-27): exercise for a set time, take a break for a set time, for a set number of rounds. A workout saved on
// the iPhone also names the exercise of each round, and is logged by the iPhone once it's done to the end (Kel, 2026-12-31). Times set
// on the watch are only a timer. Nothing is saved to Health.

/// The workouts saved on the iPhone, as it last sent them.
@Observable final class SavedIntervals {
    static let shared = SavedIntervals()
    private static let file = "interval-workouts.json"
    private(set) var list: [IntervalWorkout] = Files.read(file) ?? []

    func replace(_ new: [IntervalWorkout]) {
        guard new != list else { return }
        list = new
        Files.write(new, to: Self.file)
    }
}

/// The running timer. It goes by the clock, not by counting ticks, so a late wake-up never throws it off.
@Observable final class IntervalRunner {
    static let shared = IntervalRunner()

    private(set) var plan: IntervalPlan?
    /// The saved workout it runs, if any.
    private(set) var workout: IntervalWorkout?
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
    @ObservationIgnored private let log: (IntervalFinish) -> Void

    init(tap: @escaping (WKHapticType) -> Void = { WKInterfaceDevice.current().play($0) }, log: @escaping (IntervalFinish) -> Void = { PhoneLink.shared.send($0) }) {
        self.tap = tap
        self.log = log
    }

    var isShown: Bool { plan != nil }
    var isDone: Bool { plan != nil && step == nil }
    func elapsed(at now: Date = .now) -> TimeInterval { isPaused ? pausedAt : now.timeIntervalSince(startedAt) }
    func date(of second: Int) -> Date { startedAt.addingTimeInterval(TimeInterval(second)) }

    /// Counts down first, so there's time to get in place.
    func start(_ plan: IntervalPlan, workout: IntervalWorkout? = nil, now: Date = .now) {
        close()
        self.plan = plan
        self.workout = workout
        startedAt = now.addingTimeInterval(TimeInterval(IntervalPlan.lead))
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
        workout = nil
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
        case .ready: tap(.click)
        case .work: tap(.start)
        case .rest: tap(.stop)
        case nil:
            tap(.success)
            if let workout { log(IntervalFinish(workout: workout, date: ISO8601.localDay(now))) }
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

/// The saved workouts, each a tap from starting; a workout to say out loud; and the wheels.
struct IntervalSetupView: View {
    var body: some View {
        List {
            ForEach(SavedIntervals.shared.list) { workout in
                Button { IntervalRunner.shared.start(workout.plan, workout: workout) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Label(workout.name, systemImage: "play.fill").lineLimit(2)
                        Text("\(workout.rounds) × \(IntervalPlan.clock(workout.work)) · \(IntervalPlan.clock(workout.plan.total))").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .disabled(!workout.plan.fits)
            }
            Button { VoiceRunner.shared.start() } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Label("Say your sets", systemImage: "mic.fill")
                    Text("No timer").font(.footnote).foregroundStyle(.secondary)
                }
            }
            NavigationLink { IntervalWheels() } label: { Label("Set times", systemImage: "timer") }
        }
        .navigationTitle("Intervals")
    }
}

/// Three wheels and Start. The last choices are kept.
struct IntervalWheels: View {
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
                let color: Color = switch step.phase { case .ready: .yellow; case .work: .green; case .rest: .orange }
                Text(title(step)).font(.title3.bold()).foregroundStyle(color).lineLimit(2).minimumScaleFactor(0.7).multilineTextAlignment(.center)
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
                Text(VoiceRunner.shared.news ?? under(step, plan)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.6)
                if runner.needsScreen {
                    Text("Keep the screen on to feel the taps").font(.caption2).foregroundStyle(.orange)
                }
                HStack {
                    Button { end() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("End")
                    // A saved workout already knows its exercises, and logs itself.
                    if runner.workout == nil, step.phase != .ready { VoiceButton() }
                    Button { runner.isPaused ? runner.resume() : runner.pause() } label: { Image(systemName: runner.isPaused ? "play.fill" : "pause.fill") }
                        .tint(color)
                        .accessibilityLabel(runner.isPaused ? "Resume" : "Pause")
                }
            } else if let plan = runner.plan {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 48)).foregroundStyle(.green)
                Text("Done").font(.title3.bold())
                Text("\(plan.rounds) \(plan.rounds == 1 ? "round" : "rounds") · \(IntervalPlan.clock(plan.total))").foregroundStyle(.secondary)
                if runner.workout != nil { Text("Your iPhone logs it").font(.footnote).foregroundStyle(.secondary) }
                if runner.workout == nil, let line = VoiceRunner.shared.line { Text(line).font(.footnote).foregroundStyle(.secondary).lineLimit(2) }
                HStack {
                    Button { end() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("Close")
                    // The last set.
                    if runner.workout == nil { VoiceButton() }
                    Button { runner.start(plan, workout: runner.workout) } label: { Image(systemName: "arrow.clockwise") }
                        .tint(.green)
                        .accessibilityLabel("Again")
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
    }

    private func end() {
        runner.close()
        VoiceRunner.shared.finish()
    }

    private func title(_ step: IntervalPlan.Step) -> String {
        switch step.phase {
        case .ready: "Get ready"
        case .work: runner.workout?.exercise(round: step.round) ?? "Exercise"
        case .rest: "Break"
        }
    }

    /// The round, or before one what it will be.
    private func under(_ step: IntervalPlan.Step, _ plan: IntervalPlan) -> String {
        if step.phase != .work, let next = runner.workout?.exercise(round: step.phase == .ready ? 1 : step.round + 1) { return "Next: \(next)" }
        return "Round \(step.round) of \(plan.rounds)"
    }
}
