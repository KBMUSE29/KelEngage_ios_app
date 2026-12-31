import SwiftUI

/// The log sheets Today and Body share: scan, meal, weigh-in, exercise and a to-do.
enum LogSheet: Identifiable {
    case scan, meal, weight, todo, exercise
    /// A meal kept for later, to finish.
    case draft(MealDrafts.Draft)
    /// A workout said to the watch, to check.
    case voice(SpokenWorkout)
    var id: String {
        switch self {
        case .draft(let draft): draft.id
        case .voice(let workout): workout.id
        default: String(describing: self)
        }
    }
}

/// Records one change from a screen: after the switch straight to the shared store, as Engage web saves it; before it,
/// or offline, through the inbox as before.
struct LogChange {
    let run: (Change) -> Void
    func callAsFunction(_ change: Change) { run(change) }
}

extension EnvironmentValues {
    @Entry var logChange: LogChange? = nil
}

/// Presents the log sheets and gives the screen `logChange`. Put it inside `.storeSaving()`.
struct LogHost: ViewModifier {
    @Binding var sheet: LogSheet?
    @Environment(TodayStore.self) private var store
    @Environment(\.storeSave) private var storeSave
    @State private var logged = 0

    func body(content: Content) -> some View {
        content
            .environment(\.logChange, LogChange(run: record))
            .sheet(item: $sheet) { sheet in
                switch sheet {
                case .scan: ScanFoodView { record($0) }
                case .meal: LogMealSheet(log: record)
                case .draft(let draft): LogMealSheet(draft: draft, log: record)
                case .weight: WeighInSheet(health: store.snapshot?.health) { record($0) }
                case .todo: if storeSave != nil { AddTaskSheet() } else { AddTodoSheet { record($0) } }
                case .exercise: LogExerciseSheet()
                case .voice(let workout): LogExerciseSheet(spoken: workout)
                }
            }
            .sensoryFeedback(.success, trigger: logged)
    }

    private static func undo(_ request: StoreCopy.Save) -> StoreCopy.Save? {
        switch request {
        case .checkOff(let id): .uncheck(id)
        case .planDone(let id): .planUndone(id)
        default: nil
        }
    }

    private func record(_ change: Change) {
        logged += 1
        if let storeSave, let request = StoreCopy.Save(change) {
            storeSave.run(request, undo: Self.undo(request)) { _ = store.enqueue(change) }
        } else {
            _ = store.enqueue(change)
        }
    }
}

extension View {
    func logSheets(_ sheet: Binding<LogSheet?>) -> some View { modifier(LogHost(sheet: sheet)) }
}

/// A square shortcut: an icon over a short label, for the rows of quick actions.
struct TileButton: View {
    let title: String
    let systemImage: String
    var tint: Color = .accentColor
    let action: () -> Void

    var body: some View {
        Button(action: action) { TileLabel(title: title, systemImage: systemImage, tint: tint) }
            .buttonStyle(.borderless)
    }
}

struct TileLabel: View {
    let title: String
    let systemImage: String
    var tint: Color = .accentColor

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(.title3)
                .frame(width: 44, height: 44)
                .background(tint.opacity(0.12), in: .circle)
                .foregroundStyle(tint)
            Text(title).font(.caption).foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .contentShape(.rect)
    }
}
