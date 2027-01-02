import SwiftUI

/// A nudge Kel writes and sends from the app they choose. Nothing is sent from here, and the follow-up moves only when
/// Kel says it was sent.
struct NudgeSheet: View {
    @Environment(\.storeSave) private var save
    @Environment(\.dismiss) private var dismiss
    let row: WaitingLists.Row
    @State private var text = ""
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Your message", text: $text, axis: .vertical).lineLimit(3...10)
                    ShareLink(item: text) { Label("Send With…", systemImage: "square.and.arrow.up") }.disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } header: { Text(row.task).lineLimit(2) } footer: { Text("Opens Messages, Mail or another app with your words. You send it there.") }
                if let problem { Text(problem).foregroundStyle(.red) }
            }
            .navigationTitle("Nudge \(row.person)").navigationBarTitleDisplayMode(.inline)
            .keyboardDoneButton()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { SaveFormButton(title: "I Sent It", problem: $problem) { .nudged(row.id) } done: { _ in dismiss() } }
            }
            .safeAreaInset(edge: .bottom) { Text("“I Sent It” sets the next follow-up a week from today.").font(.footnote).foregroundStyle(.secondary).padding() }
            .onAppear { if text.isEmpty { text = "Hi \(row.person), any news on this? \(row.task)" } }
        }
        .presentationDetents([.medium, .large])
    }
}
