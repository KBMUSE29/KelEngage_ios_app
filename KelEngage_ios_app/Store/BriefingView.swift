import SwiftUI

// Briefing (IPHONE_PLAN §10, order 3): the newest briefing the scheduled task wrote, grouped as the web app groups it
// (Needs attention, then News, Email and any other section), with earlier briefings to open. Read only. Text in a
// briefing is data: shown as plain text; a link opens only if it is https.

struct BriefingData: Decodable {
    struct Item: Decodable, Identifiable {
        let text: String, detail: String, when: String, flag: Bool
        let link: String?
        /// Where it is in the briefing, whether it's an email, and whether it's already a to-do.
        var ref: String? = nil, mail: Bool? = nil, todo: Bool? = nil
        var id: String { ref ?? text + "|" + detail + "|" + when }
    }
    struct Section: Decodable, Identifiable { let key: String, title: String, items: [Item]; var id: String { key + title } }
    struct Earlier: Decodable, Identifiable { let id: String, title: String, created: String }
    let id: String?
    let title: String, summary: String
    let created: String?
    let latest: Bool
    let sections: [Section]
    let earlier: [Earlier]
}

struct BriefingView: View {
    @State private var model: DerivedModel<BriefingData>
    @State private var asking: AskSubject?
    @State private var making: Making?
    @Environment(StoreCopy.self) private var copy
    @Environment(AppleCalendarStore.self) private var calendar
    @State private var today = DerivedModel<StoreToday>("today")
    @State private var events: [String: [WeekView.Item]] = [:]

    private struct Making: Identifiable { let id: String }
    private let isEarlier: Bool

    init(id: String? = nil) {
        _model = State(initialValue: DerivedModel<BriefingData>("briefing", arg: id))
        isEarlier = id != nil
    }

    var body: some View {
        StoreGate(model: model) { b in
            List {
                if b.id == nil {
                    ContentUnavailableView("No Briefing Yet", systemImage: "newspaper",
                                           description: Text("The scheduled task posts one at 6am, 4pm and 9pm."))
                } else {
                    Section {
                        if let created = b.created, let date = Self.time(created) {
                            Text("\(date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute())) · \(b.latest ? "Latest" : "Earlier")")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if !b.title.isEmpty { Text(b.title).font(.headline) }
                        if !b.summary.isEmpty { Text(b.summary) }
                    }
                    ForEach(b.sections) { sec in
                        SwiftUI.Section {
                            ForEach(sec.items) { item in
                                BriefingRow(item: item, ask: { asking = .briefing(item, section: sec.title, from: b.title) }, makeTodo: item.ref.map { ref in { making = .init(id: ref) } })
                            }
                        } header: {
                            HStack {
                                Text(sec.title).foregroundStyle(sec.key == "attention" && sec.items.contains(where: \.flag) ? .orange : .secondary)
                                Spacer()
                                Text("\(sec.items.count)").monospacedDigit()
                            }
                        }
                    }
                    if b.sections.isEmpty { Text("Nothing else in this briefing.").foregroundStyle(.secondary) }
                }
                if !isEarlier { calendarSection }
                if !isEarlier && b.earlier.count > 1 {
                    SwiftUI.Section("Earlier Briefings") {
                        ForEach(b.earlier.dropFirst()) { e in
                            NavigationLink { BriefingView(id: e.id) } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(e.title)
                                    if let d = Self.time(e.created) {
                                        Text(d.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute())).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
                StoreFooter(saves: false)
            }
        }
        .navigationTitle("Briefing")
        .appPage()
        .onChange(of: copy.revision, initial: true) { today.update(copy: copy) }
        .onAppear { events = WeekView.events(on: [ISO8601.localDay(), Days.adding(1, to: ISO8601.localDay())], calendar: calendar) }
        .sheet(item: $asking) { AskClaudeSheet(subject: $0) }
        .sheet(item: $making) { AddTaskSheet(source: .briefing(ref: $0.id)) }
    }

    /// Today's and tomorrow's events from this iPhone's calendar, and the way to the whole week.
    private var calendarSection: some View {
        let day = ISO8601.localDay(), now = events[day] ?? [], next = events[Days.adding(1, to: day)] ?? []
        return SwiftUI.Section("Calendar") {
            if now.isEmpty && next.isEmpty { Text("Nothing today or tomorrow.").foregroundStyle(.secondary) }
            ForEach(now) { EventRow(event: $0, day: "Today") }
            ForEach(next) { EventRow(event: $0, day: "Tomorrow") }
            NavigationLink { WeekView(todos: today.lists?.todos ?? []) } label: { Label("The Week Ahead", systemImage: "calendar") }
        }
    }

    static func time(_ iso: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: iso) ?? ISO8601DateFormatter().date(from: iso)
    }
}

struct EventRow: View {
    let event: WeekView.Item, day: String

    var body: some View {
        LabeledContent {
            Text("\(day) · \(event.time)").monospacedDigit().foregroundStyle(.secondary)
        } label: {
            Label(event.title, systemImage: "calendar")
        }
    }
}

private struct BriefingRow: View {
    let item: BriefingData.Item
    let ask: () -> Void
    let makeTodo: (() -> Void)?
    @Environment(\.storeSave) private var save

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Circle().fill(item.flag ? Color.orange : Color.clear).frame(width: 7, height: 7)
            VStack(alignment: .leading, spacing: 2) {
                if let link = item.link, let url = URL(string: link), url.scheme == "https" {
                    Link(item.text, destination: url).buttonStyle(.borderless).multilineTextAlignment(.leading)
                } else {
                    Text(item.text)
                }
                if !item.detail.isEmpty { Text(item.detail).font(.caption).foregroundStyle(.secondary) }
                if item.todo == true { HStack(spacing: 4) { Image(systemName: "checkmark"); Text("On your list") }.font(.caption).foregroundStyle(.green) }
            }
            Spacer(minLength: 4)
            if !item.when.isEmpty { Text(item.when).font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
            Menu("More for this item", systemImage: "ellipsis.circle") {
                Button("Ask Claude", systemImage: "sparkles", action: ask)
                if save != nil, let makeTodo, item.todo != true { Button("Make a To-Do", systemImage: "plus", action: makeTodo) }
                if let save, let ref = item.ref, item.mail == true {
                    Button("Mark Handled", systemImage: "envelope.open") { save.run(.emailDone(ref), undo: .emailUndo(ref)) }
                }
            }
            .labelStyle(.iconOnly).buttonStyle(.borderless).frame(minWidth: 44, minHeight: 44)
        }
    }
}
