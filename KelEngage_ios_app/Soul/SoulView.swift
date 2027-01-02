import SwiftUI

/// The Soul tab (D-8): the week's lesson with today's practice, the journal, Working On, and everything to look back at in
/// Library (Kel's layout, 2026-12-30). Talk is a voice conversation in the Claude app (Kel, 2026-12-27).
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
                    journal(prompt: card.prompt, days: card.week.journal)
                    if let soul, soul.allowed {
                        workingOn(soul)
                    } else if !card.working_on.isEmpty {
                        Section("Working On") {
                            ForEach(card.working_on, id: \.self) { Text($0) }
                        }
                    }
                } else if let soul, soul.allowed {
                    journal(prompt: nil, days: nil)
                    workingOn(soul)
                } else {
                    ContentUnavailableView {
                        Label("Soul", systemImage: "leaf")
                    } description: {
                        Text(state.problem ?? "Nothing has arrived yet. Pull down to check again.")
                    }
                    journal(prompt: nil, days: nil)
                }
                if let soul, soul.allowed { library(soul) }
                Section {} footer: {
                    if let at = state.fetchedAt {
                        Text("Checked \(at, format: .relative(presentation: .named)).\(canWriteHere ? "" : " Writing opens in Claude; to write here instead, sign in under Settings › Google Drive.") With Soul allowed, the shared store copy on this iPhone holds your Soul lists, session summaries and journal first lines, protected until the phone is first unlocked.")
                    }
                }
            }
            .listSectionSpacing(.compact)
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

    /// The day's page from the shared store: always today's, with the lesson in full.
    @ViewBuilder private func fromStore(_ soul: SoulData, _ lessons: SoulLessons) -> some View {
        if let week = lessons.now {
            Section("This Week's Lesson") {
                LessonWeekRows(week: week, showsPractice: false, showsPrompt: false)
                if let practice = soul.practice {
                    CheckRow(title: practice.text, detail: "Today's practice · \(lessons.practice_days) of 7 days", isDone: practice.done) { save?.run(.practice(!practice.done)) }
                        .disabled(save == nil)
                }
                if week.sunday == true, !week.lookback.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Sunday Look-Back").font(.caption).foregroundStyle(.secondary)
                        Text(week.lookback)
                    }
                }
            }
        }
        // In a month's last week, or while this month has none. It's always in Lessons.
        if let plan = lessons.plan, save != nil { PlanLessonsSection(plan: plan) { planning = plan } }
        journal(prompt: lessons.now?.prompt, days: lessons.journal_days)
        if !lessons.picked.isEmpty {
            Section("Picked for This Week") {
                ForEach(lessons.picked, id: \.self) { LessonText(trigger: $0.trigger, move: $0.move, source: $0.source) }
            }
        }
        workingOn(soul)
    }

    /// Something to think about, and the three ways to do it.
    private func journal(prompt: String?, days: Int?) -> some View {
        Section {
            if let prompt, !prompt.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text("To Think About").font(.caption).foregroundStyle(.secondary)
                    Text(prompt)
                }
            }
            HStack {
                TileButton(title: "Write", systemImage: "square.and.pencil", action: write).accessibilityLabel("Write in Your Journal")
                TileButton(title: "Talk", systemImage: "bubble.left.and.bubble.right") { talk() }.accessibilityLabel("Talk It Through")
                TileButton(title: "Ask", systemImage: "text.magnifyingglass") { openURL(AskPrompt.soulAsk) }.accessibilityLabel("Ask My Journal")
            }
            .padding(.vertical, 4)
        } header: {
            HStack {
                Text("Journal")
                if let days { Spacer(); Text("\(days) \(days == 1 ? "day" : "days") this week") }
            }
        } footer: {
            Text("Talk and Ask open Claude with a first message filled in. For Talk, send it, then tap the voice button there. If the chat is empty, press and hold in it and tap Paste.")
        }
    }

    private func library(_ soul: SoulData) -> some View {
        Section("Library") {
            if let lessons = lessonsModel.lists, !lessons.months.isEmpty || lessons.plan != nil {
                NavigationLink { LessonMonthsView(months: lessons.months, plan: lessons.plan) } label: { Label("Lessons", systemImage: "book") }
            }
            NavigationLink { LookingBackView(sessions: soul.sessions, journal: soul.journal) } label: {
                LabeledContent { Text("\(soul.sessions.count + soul.journal.count)") } label: { Label("Journal Days and Talks", systemImage: "clock.arrow.circlepath") }
            }
            NavigationLink { SoulSongsView() } label: { Label("Songs", systemImage: "music.note") }
        }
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
                    CheckRow(title: lesson.practice, detail: "Today's practice · \(card.week.practice) of 7 days", isDone: done) {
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
    }

    /// Writing saves to Drive and then to the journal's list, so it needs Google and the Soul permission.
    private var canWriteHere: Bool { GoogleAccount.shared.isSignedIn && soul?.allowed == true && copy.isSwitched }
    private var soul: SoulData? { uploadStore.usesDeviceToken ? live.lists : nil }

    /// The Working on list from the store: swipe right when done, left to drop it, or add one.
    @ViewBuilder private func workingOn(_ soul: SoulData) -> some View {
        Section {
            let month = copy.ask("monthFocus", as: MonthFocus.self)?.id
            ForEach(soul.focus) { item in
                let isMonth = item.id == month
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        if isMonth { Text("This Month’s Focus").font(.caption.bold()).foregroundStyle(.tint) }
                        Text(item.text)
                    }
                    Spacer(minLength: 4)
                    if let save {
                        Button(isMonth ? "Not This Month’s Focus" : "Make This Month’s Focus", systemImage: isMonth ? "star.fill" : "star") { save.run(.monthFocus(item.id, !isMonth)) }
                            .labelStyle(.iconOnly).buttonStyle(.borderless).disabled(save.isBusy)
                    }
                }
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
            if !soul.finished.isEmpty {
                DisclosureGroup("Done Lately (\(soul.finished.count))") { ForEach(soul.finished) { Text($0.text).foregroundStyle(.secondary) } }
            }
        } header: {
            Text("Working On")
        } footer: {
            if save != nil, !soul.focus.isEmpty { Text("Swipe right when it's done, or left to drop it. The star makes one this month’s focus; it shows when you write.") }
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

/// Past talks and the journal's days as one list, newest first. A talk has its mood and the summary the coach wrote with Kel;
/// a day has its first line and its Google Doc (the text stays in Drive, not on this iPhone).
struct LookingBackView: View {
    enum Filter: String, CaseIterable { case all = "All", journal = "Journal", talks = "Talks" }
    enum Entry: Identifiable {
        case talk(SoulData.Session), day(SoulData.JournalDay)
        var id: String { switch self { case .talk(let s): "talk-" + s.id; case .day(let d): "day-" + d.id } }
        var date: String { switch self { case .talk(let s): s.date; case .day(let d): d.date } }
    }

    let sessions: [SoulData.Session]
    let journal: [SoulData.JournalDay]
    @State private var filter = Filter.all

    static func merged(_ sessions: [SoulData.Session], _ journal: [SoulData.JournalDay], _ filter: Filter) -> [Entry] {
        let talks = filter == .journal ? [] : sessions.map(Entry.talk), days = filter == .talks ? [] : journal.map(Entry.day)
        return (days + talks).enumerated().sorted { ($1.element.date, $0.offset) < ($0.element.date, $1.offset) }.map(\.element)
    }

    var body: some View {
        let all = Self.merged(sessions, journal, filter), start = Days.adding(-6, to: ISO8601.localDay())
        List {
            Section {
                Picker("Show", selection: $filter) { ForEach(Filter.allCases, id: \.self) { Text($0.rawValue) } }
                    .pickerStyle(.segmented).listRowBackground(Color.clear).listRowInsets(EdgeInsets())
            }
            if all.isEmpty { Text("Nothing here yet.").foregroundStyle(.secondary) }
            section("Last 7 Days", all.filter { $0.date >= start })
            section("Earlier", all.filter { $0.date < start })
        }
        .listSectionSpacing(.compact)
        .navigationTitle("Looking Back").navigationBarTitleDisplayMode(.inline)
        .appPage()
    }

    @ViewBuilder private func section(_ title: String, _ entries: [Entry]) -> some View {
        if !entries.isEmpty { Section(title) { ForEach(entries) { row($0) } } }
    }

    @ViewBuilder private func row(_ entry: Entry) -> some View {
        switch entry {
        case .talk(let s):
            words(s.date, "bubble.left.and.bubble.right", s.mood.map { "\(s.mood_label) · \($0) of 5" }, s.summary).accessibilityElement(children: .combine)
        case .day(let d):
            VStack(alignment: .leading, spacing: 4) {
                words(d.date, "square.and.pencil", d.entries > 1 ? "\(d.entries) entries" : nil, d.first_line)
                if let link = d.link.flatMap(URL.init(string:)), link.scheme == "https" { Link("Open the Day's Doc", destination: link).font(.callout) }
            }
        }
    }

    private func words(_ date: String, _ image: String, _ note: String?, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Label(DayText.short(date) ?? date, systemImage: image).font(.headline)
                Spacer()
                if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
            }
            if !text.isEmpty { Text(text).font(.callout).foregroundStyle(.secondary) }
        }
    }
}
