import SwiftUI

/// Settings, grouped by what they're about: each group opens its own page once it has more than a switch or two.
struct SettingsView: View {
    @Environment(UploadStore.self) private var uploadStore
    @Environment(\.dismiss) private var dismiss
    @Bindable private var feedback = FeedbackCenter.shared
    @AppStorage(DailyCalories.key) private var countsCalories = true
    @AppStorage(Evening.key) private var evening = Evening.standard

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink { SetupGuideView() } label: { Label("Setup Guide", systemImage: "list.number") }
                }
                Section("Your Day") {
                    NavigationLink { NotificationSettingsView { await AppServices.sync.run(refreshingLists: false) } } label: {
                        Label("Notifications", systemImage: "bell")
                    }
                    NavigationLink { CalendarSettingsView { await AppServices.sync.run(refreshingLists: false) } } label: {
                        Label("Calendar & Reminders", systemImage: "calendar")
                    }
                    Picker(selection: $evening) {
                        Text("Off").tag(0)
                        ForEach(17...22, id: \.self) { Text("\($0 - 12) PM").tag($0) }
                    } label: { Label("Tonight Starts", systemImage: "moon.stars") }
                }
                Section {
                    Toggle(isOn: $countsCalories) { Label("Active Calories from Health", systemImage: "flame") }
                        .onChange(of: countsCalories) { if countsCalories { Task { await AppServices.sync.run() } } }
                    if countsCalories, let at = AppServices.dailyCalories.checkedAt {
                        LabeledContent("Today", value: AppServices.dailyCalories.today.map { "\(Num.whole($0)) cal at \(at.formatted(date: .omitted, time: .shortened))" } ?? "None found")
                    }
                    NavigationLink { HeartRateSettingsView() } label: { Label("Heart-Rate Zones", systemImage: "heart") }
                    NavigationLink { RunUploadSettingsView() } label: { Label("Run Uploads", systemImage: "figure.run") }
                } header: {
                    Text("Health")
                } footer: {
                    Text("The day's active calories are saved as Daily activity when you open Kel Engage, and about hourly in the background. If none are found, open the Health app, tap your picture, then Apps › Kel Engage, and turn on Active Energy.")
                }
                Section {
                    Picker(selection: $feedback.buttonMode) {
                        ForEach(FeedbackCenter.ButtonMode.allCases, id: \.self) { Text($0.label).tag($0) }
                    } label: {
                        Label("Markup Button", systemImage: "pencil.and.scribble")
                    }
                } header: {
                    Text("Feedback")
                } footer: {
                    Text("The orange button draws on a picture of the screen you're on, or records your voice as text. Drag it out of the way, or hold it for more.")
                }
                Section("Your Data") {
                    NavigationLink { ExportView() } label: { Label("Export Everything", systemImage: "shippingbox") }
                }
                Section("Connections") {
                    NavigationLink { GoogleSettingsView() } label: { Label("Google Drive", systemImage: "folder") }
                    NavigationLink { CompanionSettingsView() } label: {
                        LabeledContent {
                            Text(uploadStore.configurationProblem == nil ? "Ready" : "Needs Setup")
                        } label: {
                            Label("Kel Engage Companion", systemImage: "link")
                        }
                    }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

private struct HeartRateSettingsView: View {
    @AppStorage(HeartRateZones.storageKey) private var maxHeartRate = HeartRateZones.defaultMaxHeartRate
    @AppStorage(HeartRateZones.restingStorageKey) private var restingHeartRate = HeartRateZones.defaultRestingHeartRate

    var body: some View {
        Form {
            Section {
                Stepper(value: $restingHeartRate, in: 30...100, step: 1) {
                    LabeledContent("Resting", value: "\(Int(restingHeartRate)) bpm")
                }
                Stepper(value: $maxHeartRate, in: 140...220, step: 1) {
                    LabeledContent("Maximum", value: "\(Int(maxHeartRate)) bpm")
                }
                let zones = HeartRateZones(restingHeartRate: restingHeartRate, maxHeartRate: maxHeartRate)
                ForEach(1...5, id: \.self) { zone in
                    LabeledContent("Zone \(zone)", value: Self.zoneRange(zones, zone))
                }
            } footer: {
                Text("Worked out like your Apple Watch's (heart rate reserve). Apple updates resting and maximum on the 1st of each month: copy them from the Watch app › Workout › Heart Rate to keep the zones the same.")
            }
        }
        .navigationTitle("Heart-Rate Zones")
        .navigationBarTitleDisplayMode(.inline)
    }

    private static func zoneRange(_ zones: HeartRateZones, _ zone: Int) -> String {
        switch zones.range(of: zone) {
        case let (nil, high?): return "under \(high)"
        case let (low?, nil): return "\(low)+"
        case let (low?, high?): return "\(low)–\(high - 1)"
        default: return ""
        }
    }
}

private struct RunUploadSettingsView: View {
    @Environment(UploadStore.self) private var uploadStore

    var body: some View {
        @Bindable var uploadStore = uploadStore
        Form {
            Section {
                Toggle("Upload New Runs Automatically", isOn: $uploadStore.autoUpload)
                LabeledContent("Last automatic upload") {
                    if let date = uploadStore.lastAutoUpload {
                        Text(date, format: .relative(presentation: .named))
                    } else {
                        Text("Not yet")
                    }
                }
                LabeledContent("Uploaded runs", value: uploadStore.uploadedIDs.count.formatted())
            } footer: {
                Text("After a run on your Apple Watch, the run reaches this iPhone and Kel Engage uploads it in the background, even when the app is closed. Runs from the last 7 days are sent automatically; use Sync New for older ones. If you swipe Kel Engage away in the app switcher, iOS won't wake it until you open it again.")
            }
        }
        .navigationTitle("Run Uploads")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// How this iPhone reaches the Companion: pairing first, then the address and key.
private struct CompanionSettingsView: View {
    @Environment(UploadStore.self) private var uploadStore
    @State private var showKey = false
    @State private var pairingCode = ""
    @State private var pairingMessage: String?
    @State private var isPairing = false

    var body: some View {
        @Bindable var uploadStore = uploadStore
        Form {
            Section { LabeledContent("Status", value: uploadStore.configurationProblem ?? "Ready") }
            Section {
                TextField("6-digit code", text: $pairingCode)
                    #if os(iOS)
                    .keyboardType(.numberPad)
                    #endif
                    .textContentType(.oneTimeCode)
                Button {
                    Task {
                        isPairing = true
                        let problem = await uploadStore.pair(code: pairingCode)
                        isPairing = false
                        pairingMessage = problem ?? "Paired. Kel Engage now uses its own key, which you can revoke on the work page."
                        if problem == nil {
                            pairingCode = ""
                            #if os(iOS)
                            await AppServices.sync.run()
                            #endif
                        }
                    }
                } label: {
                    if isPairing { ProgressView() } else { Text("Pair") }
                }
                .disabled(isPairing || pairingCode.filter(\.isNumber).count != 6)
                if let pairingMessage {
                    Text(pairingMessage).font(.footnote).foregroundStyle(.secondary)
                }
            } header: {
                Text("Pair with a code")
            } footer: {
                Text("Instead of the master Companion key: on the work page tap Devices › Pair a device, then enter its code here within 5 minutes. A lost phone can then be revoked without changing the key everywhere.")
            }
            Section {
                TextField("https://kel-engage-companion….workers.dev", text: $uploadStore.serverURL)
                    .textContentType(.URL)
                    #if os(iOS)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    #endif
                    .autocorrectionDisabled()
                HStack {
                    // A plain field while shown, so the key can be checked character by character.
                    if showKey {
                        TextField("Companion key", text: $uploadStore.token)
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            #endif
                            .autocorrectionDisabled()
                            .fontDesign(.monospaced)
                    } else {
                        SecureField("Companion key", text: $uploadStore.token)
                    }
                    Button(showKey ? "Hide" : "Show", systemImage: showKey ? "eye.slash" : "eye") {
                        showKey.toggle()
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                }
            } header: {
                Text("Kel Engage Companion")
            } footer: {
                Text("\(uploadStore.usesDeviceToken ? "Paired device token" : "Key"): \(uploadStore.keyCharacterCount) characters. Runs are sent as JSON to POST /api/runs on the Companion Worker. The key is stored in the iPhone's keychain.")
            }
        }
        .navigationTitle("Companion")
        .navigationBarTitleDisplayMode(.inline)
        .keyboardDoneButton()
    }
}

extension View {
    /// A Done button above the keyboard, for number pads, which have no Return key to close them.
    func keyboardDoneButton() -> some View {
        #if os(iOS)
        toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                }
            }
        }
        #else
        self
        #endif
    }
}
