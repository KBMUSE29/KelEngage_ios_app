import SwiftUI

enum WatchPage: Hashable { case clock, now, projects, health, more }

/// What the Dwarven Clock complication opens (its `ClockComplication.url`; keep the two in step).
enum ClockLink {
    static let url = URL(string: "kelengage-watch://clock")!
    static func opens(_ url: URL) -> Bool { url == Self.url }
}

/// Pair on first run (or after a 401); then five vertical pages: the clock, Now, Projects, Health, More.
struct ContentView: View {
    @Environment(WatchStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @State private var page: WatchPage = UserDefaults.standard.object(forKey: "opensOnClock") as? Bool ?? true ? .clock : .now
    @State private var notingMeal = false
    /// Raised to start the pages afresh, which closes any screen or sheet opened from them.
    @State private var visit = 0
    /// Taps on the Dwarven Clock complication since the app started.
    @State private var clockTaps = 0

    var body: some View {
        Group {
            if GearClock.isPosing {
                clock
            } else if store.isPaired || isDemo {
                // One stack around all the pages: with one in each, jumping to a page that has a toolbar button crashes.
                NavigationStack {
                    TabView(selection: $page) {
                        clock
                            .task(id: scenePhase == .background) { if scenePhase == .background { HeartRate.shared.stop() } else if needsHeart { await HeartRate.shared.start() } }
                            .onDisappear { HeartRate.shared.stop() }
                            .tag(WatchPage.clock)
                        NowView().tag(WatchPage.now)
                        ProjectsView().tag(WatchPage.projects)
                        HealthView().tag(WatchPage.health)
                        MoreView().tag(WatchPage.more)
                    }
                    .tabViewStyle(.verticalPage)
                    .environment(\.showClock) { withAnimation { page = .clock } }
                    .sheet(isPresented: $notingMeal) { MealNoteView() }
                }
                .id(visit)
            } else {
                PairView()
            }
        }
        // Over every page, so a running timer is what the watch shows when the wrist comes up.
        .fullScreenCover(isPresented: Binding(get: { IntervalRunner.shared.isShown }, set: { if !$0 { IntervalRunner.shared.close() } })) {
            IntervalRunView(runner: .shared).interactiveDismissDisabled()
        }
        // A run guide cue from the phone, for a few seconds.
        .overlay {
            if let note = RunCues.shared.shown {
                RunCueView(cue: note.cue, meters: note.meters)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.black).ignoresSafeArea()
                    .onTapGesture { RunCues.shared.hide() }
            }
        }
        .onOpenURL { if ClockLink.opens($0) { clockTaps += 1 } }
        // A tap that starts the app arrives before the pages, which would then overwrite the page: a task runs once they're up.
        .task(id: clockTaps) {
            guard clockTaps > 0 else { return }
            notingMeal = false
            // Already on the clock, there's nothing above it to close, and a fresh start would interrupt the heart rate.
            if page != .clock { page = .clock; visit += 1 }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await store.refresh() } } else { store.sendBeforeLeaving() }
        }
        .task { await store.refresh() }
        .task(id: store.isPaired) { if store.isPaired || isDemo { RunCues.shared.askToNotify() } }
    }

    private var clock: some View {
        let open = { (to: WatchPage) in withAnimation { page = to } }
        #if DEBUG
        if ClockDemo.isOn {
            ClockDemo.export()
            return ClockView(readings: ClockDemo.example, shift: ClockDemo.shift, dim: ClockDemo.isDim, bpm: ClockDemo.bpm ?? heartBPM, noteMeal: { notingMeal = true }, open: open)
        }
        #endif
        return ClockView(readings: readings, bpm: heartBPM, noteMeal: { notingMeal = true }, open: open)
    }

    private var heartBPM: Double? { HeartRate.shared.bpm(at: .now) }

    private var readings: ClockReadings { ClockReadings(snapshot: store.snapshot, unsent: store.queue.filter { $0.applied != true }.count, isCheckedOff: store.isCheckedOff, isPlanDone: store.isPlanDone) }

    /// Not for posed pictures, where the question would cover the clock.
    private var needsHeart: Bool {
        #if DEBUG
        !ClockDemo.isOn || UserDefaults.standard.bool(forKey: "clockHeart")
        #else
        true
        #endif
    }

    private var isDemo: Bool {
        #if DEBUG
        ClockDemo.isOn
        #else
        false
        #endif
    }
}

extension EnvironmentValues {
    @Entry var showClock: () -> Void = {}
}

extension View {
    /// A button at the top left that goes straight back to the clock, however far the page is scrolled.
    func clockButton() -> some View { modifier(ClockButton()) }
}

private struct ClockButton: ViewModifier {
    @Environment(\.showClock) private var showClock

    func body(content: Content) -> some View {
        content.toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Back to the clock", systemImage: "clock", action: showClock).labelStyle(.iconOnly)
            }
        }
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
