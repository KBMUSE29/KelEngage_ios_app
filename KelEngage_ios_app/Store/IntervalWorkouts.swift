import SwiftUI

/// Kel's saved interval workouts, and the finished ones the watch sent that aren't logged yet. Kept on this iPhone: the watch gets
/// the workouts with the lists, and a finished one stays here until Engage has it.
@Observable final class IntervalBook {
    static let shared = IntervalBook()
    private(set) var workouts: [IntervalWorkout]
    private(set) var unlogged: [IntervalFinish]
    /// Why the last one couldn't be logged.
    private(set) var problem: String?
    /// The workouts changed, so the watch needs them.
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored private var isLogging = false
    @ObservationIgnored private let prefix: String

    init(prefix: String = "interval") {
        self.prefix = prefix
        workouts = Files.read(prefix + "-workouts.json") ?? []
        unlogged = Files.read(prefix + "-finished.json") ?? []
    }

    func save(_ workout: IntervalWorkout) {
        if let i = workouts.firstIndex(where: { $0.id == workout.id }) { workouts[i] = workout } else { workouts.append(workout) }
        keep()
    }
    func remove(_ id: String) { workouts.removeAll { $0.id == id }; keep() }
    private func keep() { Files.write(workouts, to: prefix + "-workouts.json"); onChange?() }

    /// Written down before anything else, so it isn't lost if the app stops here.
    func receive(_ finish: IntervalFinish) {
        guard !unlogged.contains(where: { $0.id == finish.id }) else { return }
        unlogged.append(finish)
        Files.write(unlogged, to: prefix + "-finished.json")
    }

    /// Logs what waits. One that can't be saved yet stays for the next time.
    func log(_ save: (StoreCopy.Save) async throws -> Void) async {
        guard !isLogging else { return }
        isLogging = true
        defer { isLogging = false }
        for finish in unlogged {
            do {
                try await save(.intervals(finish))
            } catch StoreCopy.SaveError.refused {
                // It's in Waiting to Send, with the reason.
            } catch {
                problem = "\(finish.workout.name): \(error.localizedDescription)"
                continue
            }
            problem = nil
            unlogged.removeAll { $0.id == finish.id }
            Files.write(unlogged, to: prefix + "-finished.json")
        }
    }
}

extension StoreCopy.Save {
    static func intervals(_ finish: IntervalFinish) -> Self {
        let workout = finish.workout
        let list = workout.shares.map { JSONValue.object(["name": .string($0.name), "seconds": .number(Double($0.seconds)), "rounds": .number(Double($0.rounds))]) }
        return .change(.init(kind: "interval_log", id: finish.id,
                             data: .object(["name": .string(workout.name), "date": .string(finish.date), "watch": .bool(workout.countedByWatch), "exercises": .array(list)]),
                             canWait: true, label: workout.name))
    }
}

/// Training › Interval Workouts: what the watch offers under Intervals.
struct IntervalWorkoutRows: View {
    let edit: (IntervalWorkout, _ new: Bool) -> Void
    private var book: IntervalBook { .shared }

    var body: some View {
        ForEach(book.workouts) { workout in
            Button { edit(workout, false) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(workout.name).foregroundStyle(Color.primary)
                    Text("\(workout.rounds) rounds · \(IntervalPlan.clock(workout.plan.total)) · \(Set(workout.exercises).count) exercises").font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
            }
        }
        Button("New Interval Workout", systemImage: "plus") { edit(IntervalWorkout(), true) }
        ForEach(book.unlogged) { finish in
            Label("\(finish.workout.name) is waiting to be logged", systemImage: "clock.arrow.circlepath").font(.callout).foregroundStyle(.secondary)
        }
        if let problem = book.problem, !book.unlogged.isEmpty { Text(problem).font(.caption).foregroundStyle(.orange) }
    }
}

struct IntervalWorkoutSheet: View {
    @Environment(StoreCopy.self) private var copy
    @Environment(\.dismiss) private var dismiss
    @State private var workout: IntervalWorkout
    /// The same exercise may come more than once, so each line has its own id.
    @State private var lines: [Line]
    @State private var query = ""
    @State private var removing = false
    private let isNew: Bool

    private struct Line: Identifiable { let id = UUID(); let name: String }

    init(workout: IntervalWorkout, isNew: Bool) {
        _workout = State(initialValue: workout)
        _lines = State(initialValue: workout.exercises.map { Line(name: $0) })
        self.isNew = isNew
    }

    private var typed: String { query.trimmingCharacters(in: .whitespaces) }
    private var made: IntervalWorkout {
        var made = workout
        made.name = workout.name.trimmingCharacters(in: .whitespaces)
        made.exercises = lines.map(\.name)
        return made
    }
    private var hits: [ExerciseAnswer.Hit] { typed.isEmpty ? [] : copy.exercise(["op": "search", "q": typed], as: ExerciseAnswer.self)?.hits ?? [] }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $workout.name)
                Section {
                    ForEach(lines) { Text($0.name) }
                        .onDelete { lines.remove(atOffsets: $0) }
                        .onMove { lines.move(fromOffsets: $0, toOffset: $1) }
                    TextField("Add an exercise", text: $query).autocorrectionDisabled()
                    ForEach(hits) { hit in Button(hit.name, systemImage: "plus.circle") { add(hit.name) } }
                    if !typed.isEmpty { Button("Add “\(typed)” as Typed", systemImage: "plus.circle") { add(typed) } }
                } header: {
                    Text("Exercises")
                } footer: {
                    Text("One each round, in this order, then from the top again. Touch and hold to move one, swipe to remove it.")
                }
                Section {
                    picker("Exercise", $workout.work, IntervalPlan.seconds, IntervalPlan.clock)
                    picker("Break", $workout.rest, IntervalPlan.seconds, IntervalPlan.clock)
                    picker("Rounds", $workout.rounds, IntervalPlan.roundChoices) { "\($0)" }
                } footer: {
                    Text(workout.plan.fits ? "\(IntervalPlan.clock(workout.plan.total)) in all" : "The watch can run an hour at most.")
                        .foregroundStyle(workout.plan.fits ? Color.secondary : Color.orange)
                }
                Section {
                    Toggle("Counted by Apple Watch", isOn: $workout.countedByWatch)
                } footer: {
                    Text(calories)
                }
                if !isNew { Button("Remove Workout", role: .destructive) { removing = true } }
            }
            .navigationTitle(isNew ? "New Interval Workout" : "Interval Workout")
            .navigationBarTitleDisplayMode(.inline)
            // No Done bar: it takes the taps on the results under it. Return closes the keyboard.
            .scrollDismissesKeyboard(.immediately)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { IntervalBook.shared.save(made); dismiss() }.disabled(made.name.isEmpty || lines.isEmpty || !workout.plan.fits)
                }
            }
            .confirmationDialog("Remove this workout?", isPresented: $removing, titleVisibility: .visible) {
                Button("Remove", role: .destructive) { IntervalBook.shared.remove(workout.id); dismiss() }
            } message: {
                Text("What you already logged with it stays.")
            }
        }
    }

    private func add(_ name: String) { lines.append(Line(name: name)); query = "" }

    private func picker(_ title: String, _ value: Binding<Int>, _ choices: [Int], _ text: @escaping (Int) -> String) -> some View {
        Picker(title, selection: value) { ForEach(choices, id: \.self) { Text(text($0)).tag($0) } }
    }

    private var calories: String {
        if workout.countedByWatch { return "Logged with 0 calories, because your Watch's active calories for the day already have it." }
        let each = lines.isEmpty ? [] : made.shares.map { copy.exercise(["op": "edit_calories", "activity": $0.name, "minutes": String(Double($0.seconds) / 60)], as: Estimate.self)?.calories }
        let total = each.compactMap(\.self).reduce(0, +)
        return (total > 0 ? "Logs about \(Int(total)) calories each time. " : "") + "The calories are added to your Watch's active calories, which may already have part of them."
    }
    private struct Estimate: Decodable { let calories: Double? }
}
