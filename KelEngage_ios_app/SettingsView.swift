import SwiftUI

struct SettingsView: View {
    @Environment(UploadStore.self) private var uploadStore
    @Environment(\.dismiss) private var dismiss
    @State private var showKey = false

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
                    Text("Key: \(uploadStore.keyCharacterCount) characters. Runs are sent as JSON to POST /api/runs on the Companion Worker. The key is stored in the iPhone's keychain.")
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
