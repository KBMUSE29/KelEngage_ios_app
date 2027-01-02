import SwiftUI

/// The app's tabs: Today at a glance, then Actions, Mind, Body and Soul. Settings is at the top of every page.
enum AppTab: String {
    case today, actions, mind, body, soul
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
                TodayView { tab = $0 }.storeSaving().quickAdd()
            }
            Tab("Actions", systemImage: "checklist", value: AppTab.actions) {
                ActionsTab().quickAdd()
            }
            Tab("Mind", systemImage: "brain.head.profile", value: AppTab.mind) {
                MindTab().quickAdd()
            }
            Tab("Body", systemImage: "figure.run", value: AppTab.body) {
                BodyTab().quickAdd()
            }
            Tab("Soul", systemImage: "leaf", value: AppTab.soul) {
                SoulView().storeSaving().quickAdd()
            }
        }
        .tabViewBottomAccessory(isEnabled: FocusTimer.shared.session != nil) { FocusBar() }
        // On the tab view (not one tab) so an upload failure shows wherever Kel is.
        .alert(
            "Upload Failed",
            isPresented: Binding(get: { uploadStore.lastError != nil }, set: { if !$0 { uploadStore.lastError = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(uploadStore.lastError ?? "")
        }
        .sheet(item: Binding(get: { AppRouter.shared.sheet }, set: { AppRouter.shared.sheet = $0 })) { sheet in
            switch sheet {
            case .settings: SettingsView()
            case .feedback: FeedbackSheet()
            case .search: SearchSheet()
            }
        }
        .task {
            await healthStore.authorizeAndLoad()
        }
        #if os(iOS)
        // A Siri or Action button shortcut asked for a screen; Today opens it.
        .onChange(of: AppRouter.shared.place, initial: true) { if AppRouter.shared.place != nil { tab = .today } }
        // Both of the Soul widget's buttons start a voice chat in Claude (Kel, 2026-12-30: Write too); Engram files what's said.
        .onOpenURL { url in
            guard url.scheme == "kelengage" else { return }
            if url == SoulWidgetState.talkURL || url == SoulWidgetState.writeURL { Task { await AskPrompt.openTalk(AppServices.storeCopy) } }
            if url == TodayWidgetState.addURL { AppRouter.shared.place = .addTodo }
            if url == TodayWidgetState.foodURL { AppRouter.shared.place = .meal }
        }
        .onChange(of: scenePhase, initial: true) {
            switch scenePhase {
            case .active:
                FeedbackOverlay.shared.start()
                Task { await AppServices.sync.run() }
            case .background:
                Task { await VoiceNote.shared.stop() }
                if FeedbackCenter.shared.draft != nil { FeedbackCenter.shared.write() }
                AppServices.sync.scheduleBackgroundRun()
            default: break
            }
        }
        #endif
    }
}

/// Body › Exercise › Running: the runs with their stats, and the saved routes to run.
struct RunningView: View {
    enum Part: String, CaseIterable { case runs = "Runs", routes = "Routes" }
    @State private var part: Part

    init(section: Part) { _part = State(initialValue: section) }

    var body: some View {
        Group {
            switch part {
            case .runs: RunsList(part: $part)
            case .routes: RoutesList(part: $part)
            }
        }
        .navigationTitle("Running")
        .navigationBarTitleDisplayMode(.inline)
        .appPage()
    }
}

/// Runs or Routes, at the top of either list.
struct RunningPicker: View {
    @Binding var part: RunningView.Part
    var body: some View {
        Section {
            Picker("Show", selection: $part) { ForEach(RunningView.Part.allCases, id: \.self) { Text($0.rawValue) } }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
        }
    }
}

private struct RunsList: View {
    @Environment(HealthStore.self) private var healthStore
    @Environment(UploadStore.self) private var uploadStore
    @Environment(StoreCopy.self) private var copy
    @Binding var part: RunningView.Part
    @State private var stats = DerivedModel<RunStats?>("runStats")

    var body: some View {
        List {
            RunningPicker(part: $part)
            if uploadStore.usesDeviceToken { RunStatsSection(stats: stats.lists ?? nil) }
            Section("Runs") {
                switch healthStore.state {
                case .idle, .loading: ProgressView("Loading runs…")
                case .failed(let message): Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
                case .loaded where healthStore.runs.isEmpty:
                    Text("Running workouts recorded on your Apple Watch will appear here.").foregroundStyle(.secondary)
                case .loaded:
                    ForEach(healthStore.runs) { run in NavigationLink { RunDetailView(run: run) } label: { RunRow(run: run) } }
                }
            }
        }
        .listSectionSpacing(.compact)
        .refreshable { try? await healthStore.loadRuns() }
        .onChange(of: copy.revision, initial: true) { stats.update(copy: copy) }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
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
    /// Average minutes per mile over the run's own time, so pauses don't count.
    static func pace(_ run: Run) -> String {
        RouteFormat.pace(seconds: run.duration, meters: run.distance ?? 0)
    }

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
        .environment(StoreCopy.preview)
        #if os(iOS)
        .environment(AppleCalendarStore())
        .environment(NotificationScheduler())
        #endif
}
