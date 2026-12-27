#if os(iOS)
import AppIntents
import CoreLocation
import GeoToolbox
import UniformTypeIdentifiers

// "Add call the plumber to Engage" in ordinary words (Kel, 2026-12-27: Siri put it in Apple's Reminders instead). Apple's own
// shape for making a reminder, so Siri knows that Engage can take one. Two lists: To-Dos and Groceries.

@AppEnum(schema: .reminders.listType)
enum SiriListType: String {
    case standard
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [.standard: "List"]
}

@AppEntity(schema: .reminders.list)
struct SiriList {
    static let defaultQuery = SiriListQuery()
    static let todos = "todos", groceries = "groceries"
    let id: String
    var name: String
    var type: SiriListType
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }

    init(_ id: String) {
        self.id = id
        self.name = id == Self.groceries ? "Groceries" : "To-Dos"
        self.type = .standard
    }
    struct SiriListQuery: EntityStringQuery {
        func entities(for identifiers: [SiriList.ID]) async throws -> [SiriList] { identifiers.filter { [SiriList.todos, SiriList.groceries].contains($0) }.map { SiriList($0) } }
        func suggestedEntities() async throws -> [SiriList] { [SiriList(SiriList.todos), SiriList(SiriList.groceries)] }
        func entities(matching string: String) async throws -> [SiriList] { SiriList.named(string).map { [SiriList($0)] } ?? [] }
    }
    /// The list Kel means by "grocery list", "shopping" or "to-do".
    static func named(_ words: String) -> String? {
        let w = words.lowercased()
        if w.contains("grocer") || w.contains("shopping") { return groceries }
        return ["to-do", "to do", "todo", "task", "reminder", "engage"].contains { w.contains($0) } ? todos : nil
    }
}

@AppEntity(schema: .reminders.section)
struct SiriSection {
    static let defaultQuery = SiriSectionQuery()
    let id: String
    var name: String
    var list: SiriList
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
    /// Engage's lists have no sections.
    struct SiriSectionQuery: EntityStringQuery {
        func entities(for identifiers: [SiriSection.ID]) async throws -> [SiriSection] { [] }
        func entities(matching string: String) async throws -> [SiriSection] { [] }
    }
}

@AppEnum(schema: .reminders.locationTriggerEvent)
enum SiriPlaceEvent: String {
    case arrive, depart
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [.arrive: "Arrive", .depart: "Depart"]
}

@AppEntity(schema: .reminders.locationTrigger)
struct SiriPlace {
    static let defaultQuery = SiriPlaceQuery()
    let id: String
    var place: GeoToolbox.PlaceDescriptor
    var event: SiriPlaceEvent
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(place.commonName ?? "Place")") }
    struct SiriPlaceQuery: EntityStringQuery {
        func entities(for identifiers: [SiriPlace.ID]) async throws -> [SiriPlace] { [] }
        func entities(matching string: String) async throws -> [SiriPlace] { [] }
    }
}

@AppEntity(schema: .reminders.reminder)
struct SiriReminder {
    static let defaultQuery = SiriReminderQuery()
    let id: String
    var title: String
    var note: AttributedString?
    var tags: Set<String>
    var urls: [URL]
    var dueDate: DateComponents?
    var recurrence: Calendar.RecurrenceRule?
    var isCompleted: Bool
    var isFlagged: Bool?
    var creationDate: Date?
    var completionDate: Date?
    var list: SiriList
    var locationTrigger: SiriPlace?
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)", subtitle: "\(list.name)") }

    init(id: String, title: String, note: AttributedString?, urls: [URL], dueDate: DateComponents?, recurrence: Calendar.RecurrenceRule?, list: SiriList) {
        self.id = id
        self.title = title
        self.note = note
        self.tags = []
        self.urls = urls
        self.dueDate = dueDate
        self.recurrence = recurrence
        self.isCompleted = false
        self.isFlagged = nil
        self.creationDate = .now
        self.completionDate = nil
        self.list = list
        self.locationTrigger = nil
    }
    /// Only what was just added is handed back; Siri can't look through Kel's lists.
    struct SiriReminderQuery: EntityQuery { func entities(for identifiers: [SiriReminder.ID]) async throws -> [SiriReminder] { [] } }
}

@AppIntent(schema: .reminders.createReminder)
struct CreateEngageReminderIntent {
    static let title: LocalizedStringResource = "Add to Engage"
    var title: String
    var list: SiriList?
    var note: AttributedString?
    var isFlagged: Bool?
    // Empty unless told: without a default, the shortcut stops to ask for each.
    @Parameter(default: [], supportedContentTypes: [.image]) var images: [IntentFile]
    @Parameter(default: []) var tags: Set<String>
    @Parameter(default: []) var urls: [URL]
    var dueDate: DateComponents?
    var recurrence: Calendar.RecurrenceRule?
    var locationTrigger: SiriPlace?
    var section: SiriSection?

    func perform() async throws -> some ReturnsValue<SiriReminder> & ProvidesDialog {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw SiriProblem(message: "Say what to add.") }
        let list = list ?? SiriList(SiriList.todos), dialog: IntentDialog
        if list.id == SiriList.groceries {
            dialog = try await SiriSave.run(.groceryAdd(String(name.prefix(200))), said: "Added “\(name)” to your Engage grocery list.")
        } else {
            let form = SiriTodo(title: name, note: note.map { String($0.characters) }, urls: urls, due: dueDate, recurrence: recurrence, place: locationTrigger.map { ($0.place.commonName ?? "a place", $0.event == .depart) }, hasImages: !images.isEmpty)
            dialog = try await SiriSave.run(.siriTodo(form), said: "Added “\(form.title)” to Engage.\(form.leftOut.map { " " + $0 } ?? "")")
        }
        return .result(value: SiriReminder(id: UUID().uuidString, title: name, note: note, urls: urls, dueDate: dueDate, recurrence: recurrence, list: list), dialog: dialog)
    }
}

/// What Siri heard as a to-do. Anything a to-do has no place for goes in its notes, so nothing Kel said is lost.
struct SiriTodo: Equatable {
    let title: String, notes: String, link: String?, due: String?, every: Int?, unit: String?
    /// What Engage won't do, to say aloud.
    let leftOut: String?

    init(title words: String, note: String? = nil, urls: [URL] = [], due: DateComponents? = nil, recurrence: Calendar.RecurrenceRule? = nil, place: (name: String, leaving: Bool)? = nil, hasImages: Bool = false) {
        let words = words.trimmingCharacters(in: .whitespacesAndNewlines)
        var lines: [String] = [], cannot: [String] = []
        title = String(words.prefix(200))
        if words.count > 200 { lines.append(words) }
        if let note, !note.isEmpty { lines.append(note) }
        let first = urls.first { $0.scheme == "https" }?.absoluteString
        link = first
        lines += urls.map(\.absoluteString).filter { $0 != first }
        let calendar = Calendar(identifier: .gregorian)
        let date = due.flatMap { d -> Date? in
            if d.day != nil { return calendar.date(from: DateComponents(year: d.year ?? calendar.component(.year, from: .now), month: d.month ?? calendar.component(.month, from: .now), day: d.day)) }
            return d.hour == nil ? d.date : .now
        }
        self.due = date.map { ISO8601.localDay($0) }
        if let hour = due?.hour, let at = calendar.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: hour, minute: due?.minute ?? 0)) {
            lines.append("At \(at.formatted(date: .omitted, time: .shortened))")
            cannot.append("Engage won't alert you at that time; it's in the notes.")
        }
        // Engage repeats by days, weeks and months.
        let units: [Calendar.RecurrenceRule.Frequency: (String, Int)] = [.daily: ("days", 1), .weekly: ("weeks", 1), .monthly: ("months", 1), .yearly: ("months", 12)]
        if let r = recurrence, let u = units[r.frequency], r.weekdays.count <= 1, r.daysOfTheMonth.count <= 1 {
            every = max(1, r.interval) * u.1
            unit = u.0
        } else {
            every = nil
            unit = nil
            if recurrence != nil { lines.append("Repeats, as told to Siri"); cannot.append("Set how it repeats in Engage.") }
        }
        if let place { lines.append("When \(place.leaving ? "leaving" : "arriving at") \(place.name)"); cannot.append("Engage can't remind you by place; it's in the notes.") }
        if hasImages { cannot.append("The picture wasn't kept.") }
        notes = lines.joined(separator: "\n")
        leftOut = cannot.isEmpty ? nil : cannot.joined(separator: " ")
    }
}

extension StoreCopy.Save {
    static func siriTodo(_ t: SiriTodo) -> Self {
        var data: [String: JSONValue] = ["title": .string(t.title), "notes": .string(t.notes)]
        if let due = t.due { data["due"] = .string(due) }
        if let link = t.link { data["link"] = .string(link) }
        if let every = t.every, let unit = t.unit { data["repeat"] = .object(["every": .number(Double(every)), "unit": .string(unit)]) }
        return .change(.init(kind: "siri_todo", id: StoreCopy.newID("t"), data: .object(data), canWait: true, label: "To-do: \(t.title)"))
    }
}
#endif
