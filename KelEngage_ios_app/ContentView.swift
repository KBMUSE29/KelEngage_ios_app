import SwiftUI

/// The app's tabs. Soul fills in when its Companion part goes live (STATUS.md F-009). Scanning is on Today; five tabs is
/// the most the iPhone shows without "More".
enum AppTab: String {
    case today, routes, soul, runs, settings
}

struct ContentView: View {
    @Environment(HealthStore.self) private var healthStore
    @Environment(UploadStore.self) private var uploadStore
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    /// Opens on Today at first and then on the last tab used.
    @SceneStorage("tab") private var tab: AppTab = .today

    var body: some View {
        TabView(selection: $tab) {
            Tab("Today", systemImage: "sun.max", value: AppTab.today) {
                TodayView { tab = .settings }
            }
            Tab("Routes", systemImage: "point.topleft.down.to.point.bottomright.curvepath", value: AppTab.routes) {
                RoutesView()
            }
            Tab("Runs", systemImage: "figure.run", value: AppTab.runs) {
                RunsView()
            }
            Tab("Soul", systemImage: "leaf", value: AppTab.soul) {
                ComingSoonView(
                    title: "Soul",
                    systemImage: "leaf",
                    message: "Today's lesson, this week's lessons and a journal prompt will show here and in a widget. Writing stays in the web app."
                )
            }
            Tab("Settings", systemImage: "gearshape", value: AppTab.settings) {
                SettingsView()
            }
        }
        // On the tab view (not one tab) so an upload failure shows wherever Kel is.
        .alert(
            "Upload Failed",
            isPresented: Binding(get: { uploadStore.lastError != nil }, set: { if !$0 { uploadStore.lastError = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(uploadStore.lastError ?? "")
        }
        .task {
            await healthStore.authorizeAndLoad()
        }
        #if os(iOS)
        // The Soul widget's Write and Talk it through: Soul's writing and coach are in the web app (D-8).
        .onOpenURL { url in
            if url.scheme == "kelengage" { openURL(SoulWidgetState.webApp) }
        }
        .onChange(of: scenePhase, initial: true) {
            switch scenePhase {
            case .active: Task { await AppServices.sync.run() }
            case .background: AppServices.sync.scheduleBackgroundRun()
            default: break
            }
        }
        #endif
    }
}

/// A tab whose feature isn't built yet: says what will be there.
struct ComingSoonView: View {
    let title: String
    let systemImage: String
    let message: String

    var body: some View {
        NavigationStack {
            ContentUnavailableView(title, systemImage: systemImage, description: Text(message))
                .navigationTitle(title)
        }
    }
}

struct RunsView: View {
    @Environment(HealthStore.self) private var healthStore
    @Environment(UploadStore.self) private var uploadStore

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Runs")
                .navigationDestination(for: Run.self) { run in
                    RunDetailView(run: run)
                }
                .refreshable {
                    try? await healthStore.loadRuns()
                }
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        if uploadStore.isSyncing {
                            ProgressView()
                        } else {
                            Button("Sync New", systemImage: "arrow.up.circle") {
                                Task { await uploadStore.syncNew(healthStore.runs, healthStore: healthStore) }
                            }
                            .disabled(healthStore.runs.isEmpty)
                        }
                    }
                }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch healthStore.state {
        case .idle, .loading:
            ProgressView("Loading runs…")
        case .failed(let message):
            ContentUnavailableView("Couldn't Load Runs", systemImage: "exclamationmark.triangle", description: Text(message))
        case .loaded where healthStore.runs.isEmpty:
            ContentUnavailableView("No Runs", systemImage: "figure.run", description: Text("Running workouts recorded on your Apple Watch will appear here."))
        case .loaded:
            List(healthStore.runs) { run in
                NavigationLink(value: run) {
                    RunRow(run: run)
                }
            }
        }
    }
}

struct RunRow: View {
    let run: Run

    @Environment(UploadStore.self) private var uploadStore

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(run.start, format: .dateTime.weekday(.abbreviated).month().day().year().hour().minute())
                    .font(.headline)
                Spacer()
                if uploadStore.isUploading(run) {
                    ProgressView()
                } else if uploadStore.isUploaded(run) {
                    Image(systemName: "checkmark.icloud.fill")
                        .foregroundStyle(.green)
                        .accessibilityLabel("Uploaded")
                }
            }
            HStack(spacing: 16) {
                Label(RunFormat.miles(run.distanceMiles), systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                Label(RunFormat.duration(run.duration), systemImage: "stopwatch")
                Label(RunFormat.bpm(run.avgHeartRate), systemImage: "heart.fill")
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .labelStyle(.titleAndIcon)
        }
    }
}

/// Shared display formatting for run values.
enum RunFormat {
    static func miles(_ miles: Double?) -> String {
        guard let miles else { return "— mi" }
        return miles.formatted(.number.precision(.fractionLength(2))) + " mi"
    }

    static func duration(_ seconds: TimeInterval) -> String {
        Duration.seconds(seconds).formatted(.time(pattern: seconds >= 3600 ? .hourMinuteSecond : .minuteSecond))
    }

    static func bpm(_ bpm: Double?) -> String {
        guard let bpm else { return "— bpm" }
        return bpm.formatted(.number.precision(.fractionLength(0))) + " bpm"
    }
}

#Preview {
    ContentView()
        .environment(HealthStore())
        .environment(UploadStore())
        .environment(RouteStore())
        .environment(TodayStore(snapshot: nil))
        #if os(iOS)
        .environment(AppleCalendarStore())
        .environment(NotificationScheduler())
        #endif
}
