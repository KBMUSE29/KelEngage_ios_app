import SwiftUI

/// The app's tabs: Today at a glance, then Mind, Body and Soul. Feedback and Settings are at the top of every page.
enum AppTab: String {
    case today, mind, body, soul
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

struct RunsView: View {
    @Environment(HealthStore.self) private var healthStore
    @Environment(UploadStore.self) private var uploadStore
    /// Pushed inside another stack (Body › Exercise) instead of being a tab of its own.
    var embedded = false

    var body: some View {
        InStack(embedded) {
            content
                .navigationTitle("Runs")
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
                .appPage()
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
                NavigationLink { RunDetailView(run: run) } label: { RunRow(run: run) }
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

/// A NavigationStack, unless the screen is pushed inside one already.
struct InStack<Content: View>: View {
    let embedded: Bool
    @ViewBuilder let content: () -> Content
    init(_ embedded: Bool, @ViewBuilder content: @escaping () -> Content) {
        self.embedded = embedded
        self.content = content
    }
    var body: some View {
        if embedded { content() } else { NavigationStack { content() } }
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
