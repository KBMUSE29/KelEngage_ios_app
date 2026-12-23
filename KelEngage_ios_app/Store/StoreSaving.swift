import SwiftUI

/// Saving from the screens (S-4, H-20261223-2). Rows ask `storeSave` for a save; it is nil until the web app has marked
/// the switch, so before that the screens look and work exactly as they did (read only).
struct StoreSaveAction {
    let run: (StoreCopy.Save) -> Void
    let isBusy: Bool
}

extension EnvironmentValues {
    @Entry var storeSave: StoreSaveAction? = nil
}

/// Gives a screen `storeSave`, a short note after each save ("Next: …"), a tap of feedback, and an alert when a save
/// can't be made (offline, changed elsewhere first, newer data).
struct StoreSaving: ViewModifier {
    @Environment(StoreCopy.self) private var copy
    @State private var problem: String?
    @State private var note: String?
    @State private var saved = 0

    func body(content: Content) -> some View {
        content
            .environment(\.storeSave, copy.isSwitched && copy.commit != nil ? StoreSaveAction(run: run, isBusy: copy.isSaving) : nil)
            .alert("Couldn't Save", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(problem ?? "")
            }
            .overlay(alignment: .bottom) {
                if let note {
                    Text(note)
                        .font(.callout)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(.regularMaterial, in: Capsule())
                        .padding(.bottom, 12)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .accessibilityAddTraits(.updatesFrequently)
                }
            }
            .sensoryFeedback(.success, trigger: saved)
    }

    private func run(_ request: StoreCopy.Save) {
        guard !copy.isSaving else { return }
        Task {
            do {
                let text = try await copy.save(request)
                saved += 1
                show(text?.isEmpty == false ? text! : Self.done(request))
            } catch let error as CompanionAPI.APIError {
                if case .temporary = error { problem = "Saving needs a connection. Nothing was changed." } else { problem = error.localizedDescription }
            } catch {
                problem = error.localizedDescription
            }
        }
    }

    private func show(_ text: String) {
        withAnimation { note = text }
        Task {
            try? await Task.sleep(for: .seconds(2.5))
            withAnimation { if note == text { note = nil } }
        }
    }

    static func done(_ request: StoreCopy.Save) -> String {
        switch request {
        case .checkOff: "Done"
        case .received: "Received"
        case .nudged: "Nudged"
        case .snooze(_, let days): days == 1 ? "Snoozed to tomorrow" : "Snoozed \(days) days"
        case .mindScore: "Score saved"
        }
    }
}

extension View {
    func storeSaving() -> some View { modifier(StoreSaving()) }

    /// Swipe right to check off a to-do or a project step (the rules move the next step up).
    func checkOffSwipe(_ id: String, isDone: Bool = false) -> some View { modifier(CheckOffSwipe(id: id, isDone: isDone)) }
}

private struct CheckOffSwipe: ViewModifier {
    @Environment(\.storeSave) private var save
    let id: String
    let isDone: Bool

    func body(content: Content) -> some View {
        if let save, !isDone {
            content.swipeActions(edge: .leading, allowsFullSwipe: true) {
                Button("Done", systemImage: "checkmark") { save.run(.checkOff(id)) }.tint(.green).disabled(save.isBusy)
            }
        } else {
            content
        }
    }
}

/// Received, Nudged and Snooze on a Waiting item, as the web app's Waiting screen has them.
struct WaitingSwipes: ViewModifier {
    @Environment(\.storeSave) private var save
    let id: String

    func body(content: Content) -> some View {
        if let save {
            content
                .swipeActions(edge: .leading, allowsFullSwipe: true) {
                    Button("Received", systemImage: "tray.and.arrow.down") { save.run(.received(id)) }.tint(.green)
                }
                .swipeActions(edge: .trailing) {
                    Button("Nudged", systemImage: "hand.wave") { save.run(.nudged(id)) }.tint(.blue)
                    Menu {
                        ForEach([(1, "Tomorrow"), (2, "2 Days"), (7, "1 Week"), (14, "2 Weeks"), (30, "1 Month")], id: \.0) { days, label in
                            Button(label) { save.run(.snooze(id, days: days)) }
                        }
                    } label: {
                        Label("Snooze", systemImage: "moon.zzz")
                    }
                    .tint(.indigo)
                }
                .contextMenu {
                    Button("Received", systemImage: "tray.and.arrow.down") { save.run(.received(id)) }
                    Button("Nudged · follow up in a week", systemImage: "hand.wave") { save.run(.nudged(id)) }
                    Menu("Snooze", systemImage: "moon.zzz") {
                        ForEach([(1, "Tomorrow"), (2, "2 Days"), (7, "1 Week"), (14, "2 Weeks"), (30, "1 Month")], id: \.0) { days, label in
                            Button(label) { save.run(.snooze(id, days: days)) }
                        }
                    }
                }
        } else {
            content
        }
    }
}
