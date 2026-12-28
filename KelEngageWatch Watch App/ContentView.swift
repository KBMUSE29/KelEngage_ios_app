import SwiftUI

/// Pair on first run (or after a 401); then four vertical pages: Now, Projects, Health, More.
struct ContentView: View {
    @Environment(WatchStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if store.isPaired {
                TabView {
                    NowView()
                    ProjectsView()
                    HealthView()
                    MoreView()
                }
                .tabViewStyle(.verticalPage)
            } else {
                PairView()
            }
        }
        // Over every page, so a running timer is what the watch shows when the wrist comes up.
        .fullScreenCover(isPresented: Binding(get: { IntervalRunner.shared.isShown }, set: { if !$0 { IntervalRunner.shared.close() } })) {
            IntervalRunView(runner: .shared).interactiveDismissDisabled()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await store.refresh() } } else { store.sendBeforeLeaving() }
        }
        .task { await store.refresh() }
    }
}

/// "as of 6:02 PM" from the snapshot, amber when older than 3 hours, plus when the watch last checked (design §4).
struct FreshnessLine: View {
    @Environment(WatchStore.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let at = store.snapshot?.atDate {
                Text("as of \(at.formatted(Calendar.current.isDateInToday(at) ? .dateTime.hour().minute() : .dateTime.weekday().hour().minute()))")
                    .foregroundStyle(Date.now.timeIntervalSince(at) > 3 * 3600 ? Color.orange : Color.secondary)
            }
            if let error = store.lastError {
                Text(error).foregroundStyle(.orange)
            } else if let checked = store.fetchedAt {
                Text("checked \(checked, format: .relative(presentation: .named))").foregroundStyle(.secondary)
            }
        }
        .font(.footnote)
    }
}

/// A task row: tap the circle to check it off (no confirmation; Undo for 3 seconds).
struct TaskRow: View {
    let task: Snapshot.TodoItem
    @Environment(WatchStore.self) private var store
    @State private var undoCID: String?

    var body: some View {
        let done = store.isCheckedOff(task.id)
        HStack(alignment: .top, spacing: 8) {
            Button {
                guard !done else { return }
                undoCID = store.enqueue(.checkOff(taskID: task.id, title: task.title))
                Task {
                    try? await Task.sleep(for: .seconds(3))
                    undoCID = nil
                }
            } label: {
                Image(systemName: done ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(done ? "Checked off" : "Check off \(task.title)")

            VStack(alignment: .leading, spacing: 2) {
                if let project = task.project {
                    Text(project).font(.caption2).foregroundStyle(.secondary)
                }
                Text(task.title)
                    .strikethrough(done)
                    .foregroundStyle(done ? .secondary : .primary)
                if done {
                    if let undoCID {
                        Button("Undo") {
                            Task { await store.cancel(undoCID) }
                            self.undoCID = nil
                        }
                        .font(.caption)
                    } else {
                        Label(store.isWaitingForPhone(task.id) ? "waiting for your phone" : "saving", systemImage: "clock").font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}
