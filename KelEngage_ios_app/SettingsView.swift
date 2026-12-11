import SwiftUI

struct SettingsView: View {
    @Environment(UploadStore.self) private var uploadStore
    @Environment(\.dismiss) private var dismiss
    @State private var showKey = false
    @State private var pairingCode = ""
    @State private var pairingMessage: String?
    @State private var isPairing = false
    @AppStorage(HeartRateZones.storageKey) private var maxHeartRate = HeartRateZones.defaultMaxHeartRate

    var body: some View {
        @Bindable var uploadStore = uploadStore
        NavigationStack {
            Form {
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
                            pairingMessage = problem ?? "Paired. RunSync now uses its own key, which you can revoke on the work page."
                            if problem == nil { pairingCode = "" }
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
                    Text("Instead of the master Companion key: on the work page tap Pair a watch, then enter its code here within 5 minutes. A lost phone can then be revoked without changing the key everywhere.")
                }

                Section {
                    Stepper(value: $maxHeartRate, in: 140...220, step: 1) {
                        LabeledContent("Maximum heart rate", value: "\(Int(maxHeartRate)) bpm")
                    }
                } header: {
                    Text("Heart-rate zones")
                } footer: {
                    Text("Zones 1–5 start at 60, 70, 80 and 90 % of this. 177 is the age estimate; change it after a tested maximum.")
                }

                Section {
                    Toggle("Upload new runs automatically", isOn: $uploadStore.autoUpload)
                    LabeledContent("Last automatic upload") {
                        if let date = uploadStore.lastAutoUpload {
                            Text(date, format: .relative(presentation: .named))
                        } else {
                            Text("Not yet")
                        }
                    }
                } footer: {
                    Text("After a run on your Apple Watch, the run reaches this iPhone and RunSync uploads it in the background, even when the app is closed. Runs from the last 7 days are sent automatically; use Sync New for older ones. If you swipe RunSync away in the app switcher, iOS won't wake it until you open it again.")
                }

                Section {
                    LabeledContent("Uploaded runs", value: uploadStore.uploadedIDs.count.formatted())
                    LabeledContent("Status", value: uploadStore.configurationProblem ?? "Ready")
                }
            }
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
