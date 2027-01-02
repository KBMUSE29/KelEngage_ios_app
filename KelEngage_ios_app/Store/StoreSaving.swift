import SwiftUI
import os

/// Saving from the screens (S-4, H-20261223-2). Rows ask `storeSave` for a save; it is nil until the web app has marked
/// the switch, so before that the screens look and work exactly as they did (read only).
struct StoreSaveAction {
    let save: (StoreCopy.Save, (() -> Void)?, StoreCopy.Save?) -> Void
    let isBusy: Bool
    /// Saves and says when it's over, saved or not.
    var track: ((StoreCopy.Save, StoreCopy.Save, @escaping () -> Void) -> Void)? = nil
    func run(_ request: StoreCopy.Save) { save(request, nil, nil) }
    /// `offline` runs instead of the alert when nothing could be sent (Today keeps the change in its inbox queue).
    func run(_ request: StoreCopy.Save, offline: @escaping () -> Void) { save(request, offline, nil) }
    /// Today's check-offs: kept in the inbox when nothing could be sent, and with Undo when it was saved.
    func run(_ request: StoreCopy.Save, undo: StoreCopy.Save?, offline: @escaping () -> Void) { save(request, offline, undo) }
    /// The note after the save offers Undo, which saves `undo` (a delete's restore).
    func run(_ request: StoreCopy.Save, undo: StoreCopy.Save) { save(request, nil, undo) }
    func run(_ request: StoreCopy.Save, undo: StoreCopy.Save, finished: @escaping () -> Void) {
        if let track { track(request, undo, finished) } else { save(request, nil, undo); finished() }
    }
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
    @State private var undo: StoreCopy.Save?
    @State private var saved = 0

    func body(content: Content) -> some View {
        content
            .environment(\.storeSave, copy.isSwitched && copy.commit != nil ? StoreSaveAction(save: { run($0, offline: $1, undo: $2) }, isBusy: copy.isSaving,
                                                                                                            track: { run($0, offline: nil, undo: $1, finished: $2) }) : nil)
            .alert("Couldn't Save", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(problem ?? "")
            }
            .overlay(alignment: .bottom) {
                if let note {
                    HStack(spacing: 12) {
                        Text(note)
                        if let undo {
                            Button("Undo") { self.undo = nil; self.note = nil; run(undo, offline: nil, undo: nil) }.bold()
                        }
                    }
                        .font(.callout)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(.regularMaterial, in: Capsule())
                        .padding(.horizontal, 76)   // clear of the + button
                        .padding(.bottom, 12)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .accessibilityAddTraits(.updatesFrequently)
                }
            }
            .sensoryFeedback(.success, trigger: saved)
    }

    private func run(_ request: StoreCopy.Save, offline: (() -> Void)?, undo: StoreCopy.Save?, finished: (() -> Void)? = nil) {
        // A new entry is kept on the phone first, so it never has to wait its turn (its sheet has already closed).
        guard !copy.isSaving || request.canWait else { offline?(); finished?(); return }
        Task {
            defer { finished?() }
            do {
                let text = try await copy.save(request)
                saved += 1
                show(text?.isEmpty == false ? text! : Self.done(request), undo: text == nil ? nil : undo)
            } catch StoreCopy.SaveError.offline where offline != nil {
                offline?()
                show("Saved on this iPhone; it goes to Kel Engage when you're back online")
            } catch let error as CompanionAPI.APIError {
                Self.log.error("save \(request.kind, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
                if case .temporary = error { problem = "Saving needs a connection. Nothing was changed." } else { problem = error.localizedDescription }
            } catch {
                Self.log.error("save \(request.kind, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
                problem = error.localizedDescription
            }
        }
    }

    private func show(_ text: String, undo: StoreCopy.Save? = nil) {
        withAnimation { note = text; self.undo = undo }
        Task {
            try? await Task.sleep(for: .seconds(undo == nil ? 2.5 : 8))
            withAnimation { if note == text { note = nil; self.undo = nil } }
        }
    }

    static let log = Logger(subsystem: "com.lucidape.kelengage", category: "store-save")

    static func done(_ request: StoreCopy.Save) -> String {
        switch request {
        case .checkOff: "Done"
        case .received: "Received"
        case .nudged: "Nudged"
        case .snooze(_, let days): days == 1 ? "Snoozed to tomorrow" : "Snoozed \(days) days"
        case .mindScore: "Score saved"
        default: "Saved"
        }
    }
}

extension View {
    func storeSaving() -> some View { modifier(StoreSaving()) }

    /// Swipe right to check off a to-do or a project step (the rules move the next step up).
    func checkOffSwipe(_ id: String, isDone: Bool = false) -> some View { modifier(CheckOffSwipe(id: id, isDone: isDone)) }
}

/// What was checked off today; tapping one puts it back on its list.
struct DoneTodayRows: View {
    let items: [ActionsLists.Item]
    @Environment(\.storeSave) private var save
    @AppStorage("doneTodayOpen") private var isOpen = false

    var body: some View {
        if let save, !items.isEmpty {
            DisclosureGroup("Done Today (\(items.count))", isExpanded: $isOpen) {
                ForEach(items) { item in
                    Button { save.run(.uncheck(item.id)) } label: {
                        HStack(alignment: .firstTextBaseline) {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title).strikethrough().foregroundStyle(.secondary)
                                if let project = item.project, !project.isEmpty { Text(project).font(.caption).foregroundStyle(.secondary) }
                            }
                            Spacer()
                            Image(systemName: "arrow.uturn.backward").foregroundStyle(.tint)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .disabled(save.isBusy)
                    .accessibilityElement(children: .combine)
                    .accessibilityValue("Done")
                    .accessibilityHint("Puts it back on your list")
                }
            }
        }
    }
}

/// The circle that checks off a to-do or a next action; tapping the rest of the row opens its details.
/// Not shown while the lists are read only.
struct CheckOffCircle: View {
    @Environment(\.storeSave) private var save
    @Environment(\.checkedOff) private var checkedOff
    @Environment(\.isCrossedOut) private var isCrossedOut
    let id: String
    let title: String

    var body: some View {
        if let save {
            Button { checkedOff?(id); save.run(.checkOff(id), undo: .uncheck(id)) } label: {
                Image(systemName: isCrossedOut ? "checkmark.circle.fill" : "circle").font(.title3)
                    .foregroundStyle(isCrossedOut ? Color.green : Color.secondary)
                    .frame(width: 44, height: 44).contentShape(.rect)
            }
            .buttonStyle(.borderless)
            .disabled(save.isBusy && !isCrossedOut)
            .accessibilityLabel("Check off \(title)")
            .padding(.leading, -11)
            .padding(.vertical, -6)
        }
    }
}

private struct CheckOffSwipe: ViewModifier {
    @Environment(\.storeSave) private var save
    @Environment(\.checkedOff) private var checkedOff
    let id: String
    let isDone: Bool

    func body(content: Content) -> some View {
        if let save, !isDone {
            content.swipeActions(edge: .leading, allowsFullSwipe: true) {
                Button("Done", systemImage: "checkmark") { checkedOff?(id); save.run(.checkOff(id), undo: .uncheck(id)) }.tint(.green).disabled(save.isBusy)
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
    var nudge: () -> Void = {}

    func body(content: Content) -> some View {
        if let save {
            content
                .swipeActions(edge: .leading, allowsFullSwipe: true) {
                    Button("Received", systemImage: "tray.and.arrow.down") { save.run(.received(id)) }.tint(.green)
                }
                .swipeActions(edge: .trailing) {
                    Button("Nudge", systemImage: "hand.wave", action: nudge).tint(.blue)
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
                    Button("Nudge…", systemImage: "hand.wave", action: nudge)
                    Button("Already Nudged · follow up in a week", systemImage: "hand.wave") { save.run(.nudged(id)) }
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
