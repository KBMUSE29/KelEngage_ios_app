import PhotosUI
import SwiftUI

/// Feedback over the page Kel came from.
struct FeedbackSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            FeedbackView()
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        .storeSaving()
    }
}

/// Feedback, as Engage web's screen of the same name: what needs Kel, what's queued, Claude's suggestions, what's done.
struct FeedbackView: View {
    @Environment(StoreCopy.self) private var copy
    private let center = FeedbackCenter.shared
    @State private var model = DerivedModel<FeedbackLists>("feedback", arg: StoreCopy.isoTime(.now))
    @State private var showsSuggested = false
    @State private var showsDone = false

    var body: some View {
        StoreGate(model: model) { lists in
            List {
                if lists.read_only { ReadOnlyBanner() }
                if let draft = center.draft, draft.hasContent {
                    Section {
                        Button { FeedbackOverlay.shared.openDraft() } label: {
                            Label {
                                VStack(alignment: .leading) {
                                    Text("Finish Your Draft")
                                    Text(draft.text.isEmpty ? "\(draft.shots.count) marked-up \(draft.shots.count == 1 ? "screen" : "screens")" : draft.text)
                                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                            } icon: { Image(systemName: "square.and.pencil") }
                        }
                    }
                }
                section("Needs You", lists.needs_you)
                section("Queued", lists.queued)
                if !lists.suggested.isEmpty {
                    Section { DisclosureGroup("Suggested by Claude (\(lists.suggested.count))", isExpanded: $showsSuggested) { rows(lists.suggested) } }
                }
                if !lists.done.isEmpty {
                    Section { DisclosureGroup("Done or Declined (\(lists.done.count))", isExpanded: $showsDone) { rows(lists.done) } }
                }
                if lists.all.isEmpty {
                    Section { Text("Nothing sent yet. Tap + to send a bug or an idea.").foregroundStyle(.secondary) }
                }
            }
        }
        .navigationTitle("Feedback")
        .toolbar { ToolbarItem(placement: .primaryAction) { Button("New Feedback", systemImage: "plus") { FeedbackOverlay.shared.openDraft() } } }
        .refreshable { await copy.refresh() }
        .onChange(of: copy.revision, initial: true) { model.update(copy: copy) }
    }

    @ViewBuilder private func section(_ title: String, _ items: [FeedbackLists.Item]) -> some View {
        if !items.isEmpty { Section(title) { rows(items) } }
    }
    private func rows(_ items: [FeedbackLists.Item]) -> some View {
        ForEach(items) { item in
            // Not a value link: this page is itself opened by an item destination, where value links don't open.
            NavigationLink { FeedbackItemView(id: item.id, model: model).storeSaving() } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.text).lineLimit(3)
                    HStack(spacing: 6) {
                        Text(item.label).foregroundStyle(["needs_answer", "needs_ok", "shipped"].contains(item.status) ? Color.orange : .secondary)
                        Text("· \(item.kind == "bug" ? "Bug" : "Idea")\(item.ios ? " · iPhone" : "") · \(item.place)").foregroundStyle(.secondary).lineLimit(1)
                        if !(item.pictures + item.moved).isEmpty || item.web_pictures > 0 { Image(systemName: "photo").foregroundStyle(.secondary).accessibilityLabel("Has pictures") }
                    }
                    .font(.caption)
                }
            }
        }
    }
}

/// One item: its words, pictures and Claude's notes, with what Kel can do about it now.
private struct FeedbackItemView: View {
    @Environment(StoreCopy.self) private var copy
    @Environment(\.storeSave) private var save
    let id: String
    let model: DerivedModel<FeedbackLists>
    @State private var words = ""
    @State private var saysBroken = false
    @State private var isEditing = false
    @State private var askWithdraw = false
    @State private var shown: Shown?
    @Environment(\.dismiss) private var dismiss
    /// Set once the save that finishes this item is in: shown for a moment, then the page closes.
    @State private var finished: String?
    @State private var isFinishing = false
    @State private var problem: String?
    struct Shown: Identifiable { let id: String; let image: UIImage }

    var body: some View {
        Group {
            if let finished {
                ContentUnavailableView {
                    Label { Text(finished) } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                } description: {
                    Text("It's under Done or Declined.")
                }
                .transition(.scale(scale: 0.8).combined(with: .opacity))
            } else {
                page
            }
        }
        .sensoryFeedback(.success, trigger: finished) { $1 != nil }
        .alert("Couldn't Save", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) { Button("OK") {} } message: { Text(problem ?? "") }
        .onChange(of: copy.revision) { model.update(copy: copy) }
    }

    /// Saves what ends this item, says so, and closes the page. If it can't be saved, the page stays as it was.
    private func finish(_ request: StoreCopy.Save, _ says: String) {
        guard !isFinishing else { return }
        isFinishing = true
        Task {
            defer { isFinishing = false }
            do {
                _ = try await copy.save(request)
            } catch StoreCopy.SaveError.offline {
                problem = "Saving needs a connection. Nothing was changed."
                return
            } catch {
                if case CompanionAPI.APIError.temporary = error { problem = "Saving needs a connection. Nothing was changed." } else { problem = error.localizedDescription }
                return
            }
            withAnimation(.bouncy) { finished = says }
            try? await Task.sleep(for: .seconds(1.3))
            dismiss()
        }
    }

    @ViewBuilder private var page: some View {
        if let item = model.lists?.all.first(where: { $0.id == id }) {
            List {
                Section {
                    Text(item.text).textSelection(.enabled)
                    let mine = (item.moved + item.pictures).compactMap { id in FeedbackPictures.image(id, in: copy).map { Shown(id: id, image: $0) } }
                    if !mine.isEmpty {
                        ScrollView(.horizontal) {
                            HStack {
                                ForEach(mine) { p in
                                    Button { shown = p } label: { Image(uiImage: p.image).resizable().scaledToFit().frame(height: 180).clipShape(.rect(cornerRadius: 8)) }
                                        .buttonStyle(.plain).accessibilityLabel("Picture, opens larger")
                                }
                            }
                        }
                    }
                    if item.web_pictures > mine.count {
                        Text("\(item.web_pictures - mine.count) more \(item.web_pictures - mine.count == 1 ? "picture" : "pictures") in Engage web").font(.footnote).foregroundStyle(.secondary)
                    }
                    LabeledContent("Status", value: item.label + (item.version.map { " (\($0))" } ?? ""))
                    LabeledContent("About", value: item.ios ? "Engage iOS" : "Engage web")
                    LabeledContent("Where", value: item.place)
                    if let day = item.created { LabeledContent("Sent", value: DayText.short(day) ?? day) }
                }
                if let note = item.note { Section("Claude") { Text(note).textSelection(.enabled) } }
                if let broken = item.broken { Section(item.kind == "bug" ? "Still Wrong" : "Needs Tweaks") { Text(broken) } }
                if let question = item.question {
                    Section("Question") {
                        Text(question)
                        if let answer = item.answer { LabeledContent("Your answer", value: answer) }
                    }
                }
                if let save { actions(item, save) }
            }
            .navigationTitle(item.kind == "bug" ? "Bug" : "Idea")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $isEditing) { FeedbackEditSheet(item: item) }
            .sheet(item: $shown) { p in
                NavigationStack {
                    ScrollView([.vertical]) { Image(uiImage: p.image).resizable().scaledToFit() }
                        .navigationTitle("Picture").navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { shown = nil } } }
                }
            }
        } else {
            ContentUnavailableView("Not in Feedback Anymore", systemImage: "bubble")
        }
    }

    @ViewBuilder private func actions(_ item: FeedbackLists.Item, _ save: StoreSaveAction) -> some View {
        let blank = words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        Section {
            switch item.status {
            case "needs_answer":
                TextField("Your answer", text: $words, axis: .vertical).lineLimit(2...6)
                Button("Send Answer") { save.run(.feedbackAnswer(id, words)) }.disabled(blank)
            case "needs_ok":
                Button("OK, Build It") { save.run(.feedbackApprove(id)) }
            case "shipped":
                Button("Works", systemImage: "checkmark") { finish(.feedbackResult(id, works: true), "Done. Thanks for Testing!") }
                if saysBroken {
                    TextField(item.kind == "bug" ? "What is still wrong?" : "What should change?", text: $words, axis: .vertical).lineLimit(2...6)
                    Button("Send Back") { save.run(.feedbackResult(id, works: false, text: words)) }
                } else {
                    Button(item.kind == "bug" ? "Still Broken" : "Needs Tweaks", systemImage: "arrow.uturn.backward") { saysBroken = true }
                }
            case "suggested":
                Button("Build This") { save.run(.feedbackPick(id)) }
                Button("Not This One") { finish(.feedbackSkip(id), "Skipped") }
            default: EmptyView()
            }
            if item.can_edit {
                Button("Edit") { isEditing = true }
                Button("Withdraw", role: .destructive) { askWithdraw = true }
                    .confirmationDialog("Withdraw this feedback?", isPresented: $askWithdraw, titleVisibility: .visible) {
                        Button("Withdraw", role: .destructive) { finish(.feedbackWithdraw(id), "Withdrawn") }
                    } message: { Text("It won't be built. It stays under Done or Declined.") }
            }
        }
        .disabled(save.isBusy || isFinishing)
    }
}

private struct FeedbackEditSheet: View {
    @Environment(\.storeSave) private var save
    @Environment(\.dismiss) private var dismiss
    let item: FeedbackLists.Item
    @State private var kind = FeedbackDraft.Kind.idea
    @State private var text = ""

    var body: some View {
        NavigationStack {
            Form {
                KindPicker(kind: $kind)
                TextField("What would you like?", text: $text, axis: .vertical).lineLimit(4...12)
            }
            .navigationTitle("Edit Feedback").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save?.run(.feedbackEdit(item.id, kind: kind, text: text, was: item.text)); dismiss() }
                }
            }
            .onAppear { kind = item.kind == "bug" ? .bug : .idea; text = item.text == "(see pictures)" ? "" : item.text }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct KindPicker: View {
    @Binding var kind: FeedbackDraft.Kind
    var body: some View {
        Picker("Kind", selection: $kind) {
            Text("Idea").tag(FeedbackDraft.Kind.idea)
            Text("Bug").tag(FeedbackDraft.Kind.bug)
        }
        .pickerStyle(.segmented)
    }
}

/// Record Voice: speech becomes text in the draft, with the keyboard away.
private struct VoiceRow: View {
    private let voice = VoiceNote.shared

    var body: some View {
        Button {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            if voice.isOn { Task { await voice.stop() } } else { voice.start() }
        } label: {
            Label(voice.phase == .starting ? "Getting Ready…" : voice.phase == .finishing ? "Finishing…" : voice.isOn ? "Stop Recording" : "Record Voice",
                  systemImage: voice.isOn ? "stop.circle.fill" : "mic")
                .foregroundStyle(voice.isOn ? Color.red : Color.accentColor)
        }
        .disabled(voice.phase == .finishing)
        if voice.isOn, !voice.words.isEmpty { Text(voice.words).foregroundStyle(.secondary) }
    }
}

/// New feedback: words, up to four marked-up screens in order, and where in the app. Closing keeps the draft.
struct FeedbackComposer: View {
    @Environment(StoreCopy.self) private var copy
    @Bindable var center: FeedbackCenter
    let markUp: () -> Void
    let edit: (FeedbackShot) -> Void
    let close: () -> Void
    @State private var pick: PhotosPickerItem?
    @State private var isSending = false
    @State private var problem: String?
    @State private var sent: String?
    @State private var askDelete = false
    private let voice = VoiceNote.shared

    private var draft: Binding<FeedbackDraft> { Binding(get: { center.draft ?? FeedbackDraft() }, set: { center.draft = $0 }) }

    var body: some View {
        NavigationStack {
            if let sent {
                ContentUnavailableView(sent, systemImage: "checkmark.circle")
            } else {
                form
            }
        }
        .interactiveDismissDisabled(isSending)
        .sensoryFeedback(.success, trigger: sent) { $1 != nil }
    }

    private var form: some View {
        Form {
            Section {
                KindPicker(kind: draft.kind)
                TextField(draft.wrappedValue.kind == .bug ? "What happened?" : "What would you like?", text: draft.text, axis: .vertical).lineLimit(3...10)
                VoiceRow()
            }
            Section {
                let shots = draft.wrappedValue.shots
                if !shots.isEmpty {
                    ScrollView(.horizontal) {
                        HStack(alignment: .top, spacing: 12) {
                            ForEach(Array(shots.enumerated()), id: \.element.id) { i, shot in picture(i, shot) }
                        }
                        .padding(.vertical, 4)
                    }
                }
                if shots.count < FeedbackDraft.maxShots {
                    Button(shots.isEmpty ? "Mark Up a Screen" : "Mark Up Another Screen", systemImage: "pencil.and.scribble", action: markUp)
                    PhotosPicker(selection: $pick, matching: .images) { Label("Add a Picture", systemImage: "photo") }
                }
            } header: {
                Text("Pictures")
            } footer: {
                Text("Mark Up a Screen closes this: go to the screen, then tap the orange button. Hold that button to record your voice instead. Add up to four, in order, to show a flow. A picture is saved with everything on that screen, so nothing from work.")
            }
            Section {
                Picker("About", selection: draft.isAboutPhone) {
                    Text("Engage iOS").tag(true)
                    Text("Engage web").tag(false)
                }
                Picker("Tab", selection: draft.panel) {
                    Text("Actions").tag("actions")
                    Text("Mind").tag("mind")
                    Text("Body").tag("health")
                    Text("Soul").tag("soul")
                }
                TextField("Where in the app", text: draft.place)
            }
            Section { Button("Delete Draft", role: .destructive) { askDelete = true } }
        }
        .disabled(isSending)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("New Feedback").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Close") {
                    Task {
                        await voice.stop()   // what was said goes into the draft first
                        if !draft.wrappedValue.hasContent { center.finish() }
                        center.write()
                        close()
                    }
                }
                .disabled(isSending)
            }
            ToolbarItem(placement: .confirmationAction) {
                if isSending { ProgressView() } else { Button("Send", action: send).disabled(!draft.wrappedValue.hasContent || voice.isOn) }
            }
        }
        .confirmationDialog("Delete this draft?", isPresented: $askDelete, titleVisibility: .visible) {
            Button("Delete Draft", role: .destructive) { center.finish(); close() }
        }
        .alert("Not Sent", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) { Button("OK") {} } message: { Text(problem ?? "") }
        .alert("Couldn't Record", isPresented: Binding(get: { voice.problem != nil }, set: { if !$0 { voice.problem = nil } })) { Button("OK") {} } message: { Text(voice.problem ?? "") }
        .onChange(of: pick) {
            guard let item = pick else { return }
            pick = nil
            Task {
                guard let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data), let jpeg = FeedbackShot.jpeg(image) else {
                    problem = "That picture couldn't be read. Try a screenshot."
                    return
                }
                let shot = FeedbackShot(jpeg: jpeg)
                center.add(shot, panel: nil)
                edit(shot)
            }
        }
    }

    private func picture(_ i: Int, _ shot: FeedbackShot) -> some View {
        VStack(spacing: 4) {
            Button { edit(shot) } label: {
                if let image = UIImage(data: shot.jpeg) { Image(uiImage: image).resizable().scaledToFit().frame(height: 190).clipShape(.rect(cornerRadius: 8)) }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Picture \(i + 1)\(shot.place.isEmpty ? "" : ", \(shot.place)")")
            .accessibilityHint("Draw more on it")
            Text("\(i + 1)\(shot.place.isEmpty ? "" : ". \(shot.place)")").font(.caption).foregroundStyle(.secondary).lineLimit(1).frame(maxWidth: 110)
            Button("Remove", role: .destructive) { center.draft?.shots.removeAll { $0.id == shot.id } }
                .font(.caption).buttonStyle(.borderless).frame(minHeight: 32)
                .accessibilityLabel("Remove picture \(i + 1)")
        }
    }

    private func send() {
        guard let sending = center.draft else { return }
        isSending = true
        Task {
            defer { isSending = false }
            var note = "Sent"
            do {
                if let text = try await copy.save(.feedbackAdd(sending)), text != "Feedback sent" { note = text }
            } catch StoreCopy.SaveError.refused(let why) {
                note = "Kept on this iPhone. \(why)"   // it's in Waiting to Send, so sending again would make two
            } catch {
                problem = error.localizedDescription
                return
            }
            FeedbackPictures.keep(sending.shots)
            center.finish()
            sent = note
            try? await Task.sleep(for: .seconds(note == "Sent" ? 1 : 2.5))
            close()
        }
    }
}
