import SwiftUI

/// The Soul tab (D-8): the same read-only card as the widget, plus the Working on list. Talk It Through is a
/// voice conversation in the Claude app (Kel, 2026-12-27).
struct SoulView: View {
    @Environment(UploadStore.self) private var uploadStore
    @Environment(StoreCopy.self) private var copy
    @Environment(\.storeSave) private var save
    @Environment(\.openURL) private var openURL
    /// Soul from the shared store, when this iPhone has the Soul permission (otherwise it's empty and the card is used).
    @State private var live = DerivedModel<SoulData>("soul")
    @State private var newFocus = ""
    @State private var state = SoulWidgetState.load()
    @State private var isRefreshing = false
    @State private var isWriting = false
    @State private var lessonsModel = DerivedModel<SoulLessons>("soulLessons")
    @State private var planning: SoulLessons.Plan?

    var body: some View {
        NavigationStack {
            List {
                if let soul, soul.allowed, let lessons = lessonsModel.lists {
                    fromStore(soul, lessons)
                } else if let card = state.card {
                    if card.today != ISO8601.localDay() {
                        Text("From \(card.today). Open Kel Engage in Claude to bring today's in.").font(.footnote).foregroundStyle(.secondary)
                    }
                    lessonSection(card)
                    Section("This Week") {
                        LabeledContent("Practice", value: "\(card.week.practice) of 7 days")
                        LabeledContent("Journal", value: "\(card.week.journal) \(card.week.journal == 1 ? "day" : "days")")
                    }
                    if let soul, soul.allowed {
                        workingOn(soul)
                    } else if !card.working_on.isEmpty {
                        Section("Working On") {
                            ForEach(card.working_on, id: \.self) { Text($0) }
                        }
                    }
                } else if let soul, soul.allowed {
                    workingOn(soul)
                } else {
                    ContentUnavailableView {
                        Label("Soul", systemImage: "leaf")
                    } description: {
                        Text(state.problem ?? "Nothing has arrived yet. Pull down to check again.")
                    }
                }
                if let soul, soul.allowed, !soul.sessions.isEmpty || !soul.journal.isEmpty {
                    Section("Looking Back") {
                        if !soul.sessions.isEmpty {
                            NavigationLink { SoulSessionsView(sessions: soul.sessions) } label: {
                                LabeledContent("Past Talks", value: "\(soul.sessions.count)")
                            }
                        }
                        if !soul.journal.isEmpty {
                            NavigationLink { JournalDaysView(days: soul.journal) } label: {
                                LabeledContent("Journal Days", value: "\(soul.journal.count)")
                            }
                        }
                    }
                }
                Section {
                    Button("Write in Your Journal", systemImage: "square.and.pencil", action: write)
                    Button("Talk It Through", systemImage: "bubble.left.and.bubble.right") { talk() }
                    Button("Ask My Journal", systemImage: "text.magnifyingglass") { openURL(AskPrompt.soulAsk) }
                } footer: {
                    Text("Talk It Through opens Claude with a first message filled in. Send it, then tap the voice button there to talk out loud. If the chat is empty, press and hold in it and tap Paste.")
                }
                Section {} footer: {
                    if let at = state.fetchedAt {
                        Text("Checked \(at, format: .relative(presentation: .named)). Ask My Journal \(canWriteHere ? "opens" : "and writing open") in Claude.\(canWriteHere ? "" : " To write here instead, sign in under Settings › Google Drive.") With Soul allowed, the shared store copy on this iPhone holds your Soul lists, session summaries and journal first lines, protected until the phone is first unlocked.")
                    }
                }
            }
            .navigationTitle("Soul")
            .appPage()
            .refreshable { await refresh() }
            .task { await refresh() }
            .sheet(isPresented: $isWriting) { JournalWriteView() }
            .sheet(item: $planning) { PlanLessonsSheet(plan: $0) }
            .onChange(of: copy.revision, initial: true) { live.update(copy: copy); lessonsModel.update(copy: copy) }
        }
    }

    private func talk() { Task { await AskPrompt.openTalk(copy) } }
    private func write() { if canWriteHere { isWriting = true } else { openURL(SoulWidgetState.webApp) } }

    /// The whole page from the shared store: always today's, with the lesson in full.
    @ViewBuilder private func fromStore(_ soul: SoulData, _ lessons: SoulLessons) -> some View {
        if let week = lessons.now {
            Section("This Week's Lesson") {
                LessonWeekRows(week: week, showsPractice: false)
                if let practice = soul.practice {
                    CheckRow(title: practice.text, detail: practice.done ? "Done today" : "Today's practice", isDone: practice.done) { save?.run(.practice(!practice.done)) }
                        .disabled(save == nil)
                }
            }
            if week.sunday == true, !week.lookback.isEmpty {
                Section("Sunday Look-Back") {
                    Text(week.lookback)
                    Button("Write About It", systemImage: "square.and.pencil", action: write)
                    Button("Talk It Through", systemImage: "bubble.left.and.bubble.right") { talk() }
                }
            }
        }
        if let plan = lessons.plan, save != nil {
            Section { Button("Plan \(plan.name)'s Lessons", systemImage: "calendar.badge.plus") { planning = plan } } footer: {
                Text("Four lessons from your Audible Lessons doc, one a week, each with a small daily practice.")
            }
        }
        Section("This Week") {
            LabeledContent("Practice", value: "\(lessons.practice_days) of 7 days")
            LabeledContent("Journal", value: "\(lessons.journal_days) \(lessons.journal_days == 1 ? "day" : "days")")
        }
        if !lessons.picked.isEmpty {
            Section("Picked for This Week") {
                ForEach(lessons.picked, id: \.self) { LessonText(trigger: $0.trigger, move: $0.move, source: $0.source) }
            }
        }
        Section {
            if !lessons.months.isEmpty { NavigationLink("All Lessons") { LessonMonthsView(months: lessons.months) } }
            NavigationLink("Songs") { SoulSongsView() }
        }
        workingOn(soul)
    }

    @ViewBuilder
    private func lessonSection(_ card: SoulCard) -> some View {
        if let lesson = card.lesson {
            Section("This Week's Lesson") {
                VStack(alignment: .leading, spacing: 4) {
                    Text(lesson.title).font(.headline)
                    if let move = lesson.move { Text(move).foregroundStyle(.secondary) }
                }
                let done = soul?.practice?.done ?? (lesson.done && card.today == ISO8601.localDay())
                if let save, soul?.practice != nil {
                    // Kel's own tick, as on the web's Soul page.
                    CheckRow(title: lesson.practice, detail: done ? "Done today" : "Tap when you've done it today", isDone: done) {
                        save.run(.practice(!done))
                    }
                } else {
                    Label {
                        Text(lesson.practice)
                    } icon: {
                        Image(systemName: done ? "checkmark.circle.fill" : "circle").foregroundStyle(done ? .green : .secondary)
                    }
                    .accessibilityValue(done ? "Done today" : "Not done yet")
                }
            }
        }
        if let prompt = card.prompt {
            Section("Today's Prompt") { Text(prompt).italic() }
        }
    }

    /// Writing saves to Drive and then to the journal's list, so it needs Google and the Soul permission.
    private var canWriteHere: Bool { GoogleAccount.shared.isSignedIn && soul?.allowed == true && copy.isSwitched }
    private var soul: SoulData? { uploadStore.usesDeviceToken ? live.lists : nil }

    /// The Working on list from the store: swipe right when done, left to drop it, or add one.
    @ViewBuilder private func workingOn(_ soul: SoulData) -> some View {
        Section {
            ForEach(soul.focus) { item in
                Text(item.text)
                    .swipeActions(edge: .leading, allowsFullSwipe: true) {
                        if let save { Button("Done", systemImage: "checkmark") { save.run(.soulFocusSet(item.id, status: "done"), undo: .soulFocusSet(item.id, status: "active")) }.tint(.green) }
                    }
                    .swipeActions(edge: .trailing) {
                        if let save { Button("Drop", systemImage: "xmark") { save.run(.soulFocusSet(item.id, status: "dropped"), undo: .soulFocusSet(item.id, status: "active")) }.tint(.gray) }
                    }
            }
            if let save {
                HStack {
                    TextField("Something to work on", text: $newFocus).submitLabel(.done).onSubmit(addFocus)
                    Button("Add", action: addFocus).disabled(newFocus.trimmingCharacters(in: .whitespaces).isEmpty || save.isBusy)
                }
            }
        } header: {
            Text("Working On")
        } footer: {
            if save != nil, !soul.focus.isEmpty { Text("Swipe right when it's done, or left to drop it.") }
        }
        if !soul.finished.isEmpty {
            Section("Done Lately") {
                ForEach(soul.finished) { Text($0.text).foregroundStyle(.secondary) }
            }
        }
    }

    private func addFocus() {
        let text = newFocus.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let save else { return }
        save.run(.soulFocusAdd(text))
        newFocus = ""
    }

    private func refresh() async {
        if uploadStore.usesDeviceToken { await copy.refresh() }
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        #if os(iOS)
        await SoulCardSync.refresh(api: uploadStore.companion, usesDeviceToken: uploadStore.usesDeviceToken)
        #endif
        state = SoulWidgetState.load()
    }
}

/// What `KEPhone.soul` returns (derive-body.js).
struct SoulData: Decodable {
    struct Focus: Decodable, Identifiable { let id: String, text: String }
    struct Practice: Decodable { let title: String, text: String, done: Bool }
    struct Session: Decodable, Identifiable { let id: String, date: String, mood: Int?, mood_label: String, summary: String }
    struct JournalDay: Decodable, Identifiable { let id: String, date: String, first_line: String, entries: Int, link: String? }
    let allowed: Bool
    let focus: [Focus], finished: [Focus]
    let practice: Practice?
    let sessions: [Session]
    let journal: [JournalDay]
}

/// Past Talk it through sessions: the day, the check-in mood and the summary the coach wrote with Kel.
struct SoulSessionsView: View {
    let sessions: [SoulData.Session]
    var body: some View {
        List(sessions) { s in
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(DayText.short(s.date) ?? s.date).font(.headline)
                    Spacer()
                    if let mood = s.mood { Text("\(s.mood_label) · \(mood) of 5").font(.caption).foregroundStyle(.secondary) }
                }
                Text(s.summary).font(.callout)
            }
            .accessibilityElement(children: .combine)
        }
        .navigationTitle("Past Talks")
        .appPage()
    }
}

/// The journal's days: each day's first line, with its Google Doc (the text stays in Drive, not on this iPhone).
struct JournalDaysView: View {
    let days: [SoulData.JournalDay]
    var body: some View {
        List(days) { d in
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(DayText.short(d.date) ?? d.date).font(.headline)
                    Spacer()
                    if d.entries > 1 { Text("\(d.entries) entries").font(.caption).foregroundStyle(.secondary) }
                }
                if !d.first_line.isEmpty { Text(d.first_line).font(.callout).foregroundStyle(.secondary) }
                if let link = d.link.flatMap(URL.init(string:)), link.scheme == "https" {
                    Link("Open the Day's Doc", destination: link).font(.callout)
                }
            }
        }
        .navigationTitle("Journal Days")
        .appPage()
    }
}
