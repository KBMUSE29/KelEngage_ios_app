import SwiftUI

/// The app's tabs. Today, Scan and Soul fill in as their Companion parts go live (STATUS.md F-006 to F-009).
enum AppTab: String {
    case today, scan, soul, runs, settings
}

struct ContentView: View {
    @Environment(HealthStore.self) private var healthStore
    @Environment(UploadStore.self) private var uploadStore
    /// Opens on Runs (the only tab with content so far) and then on the last tab used.
    @SceneStorage("tab") private var tab: AppTab = .runs

    var body: some View {
        TabView(selection: $tab) {
            Tab("Today", systemImage: "sun.max", value: AppTab.today) {
                ComingSoonView(
                    title: "Today",
                    systemImage: "sun.max",
                    message: "Calories, today's training and your to-dos from Kel Engage will show here."
                )
            }
            Tab("Scan", systemImage: "barcode.viewfinder", value: AppTab.scan) {
                ComingSoonView(
                    title: "Scan",
                    systemImage: "barcode.viewfinder",
                    message: "Scan a food's barcode with the camera, check the servings and log it. Coming once the Companion can look foods up for the iPhone."
                )
            }
            Tab("Soul", systemImage: "leaf", value: AppTab.soul) {
                ComingSoonView(
                    title: "Soul",
                    systemImage: "leaf",
                    message: "Today's lesson, this week's lessons and a journal prompt will show here and in a widget. Writing stays in the web app."
                )
            }
            Tab("Runs", systemImage: "figure.run", value: AppTab.runs) {
                RunsView()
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
}
