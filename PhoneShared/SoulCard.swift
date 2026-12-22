import Foundation

/// The card the Soul widget shows (`GET /api/soul-card`, contract 4.4). Kel Engage builds it; this phone only reads it.
/// Lesson titles and Working on items are words Kel wrote: shown as plain text, never acted on.
nonisolated struct SoulCard: Codable, Equatable {
    struct Lesson: Codable, Equatable {
        let title: String
        let move: String?
        let practice: String
        let prompt: String?
        let done: Bool
    }

    struct Week: Codable, Equatable {
        /// Days this week (Sunday on) with the practice ticked.
        let practice: Int
        /// Days this week with a journal entry.
        let journal: Int
    }

    let v: Int
    let at: String
    /// YYYY-MM-DD, the day Kel Engage built it.
    let today: String
    let lesson: Lesson?
    let week: Week
    let prompt: String?
    let working_on: [String]
    let journaled_today: Bool
}

/// What the app leaves in the App Group for the widget: the last card, and why there is none or it is old.
nonisolated struct SoulWidgetState: Codable, Equatable {
    var card: SoulCard?
    var fetchedAt: Date?
    var problem: String?

    static let appGroup = "group.com.lucidape.kelengage"
    static let widgetKind = "SoulWidget"
    private static let fileName = "soul-card.json"

    /// The Kel Engage web app, where Soul's writing and coach live (D-8).
    static let webApp = URL(string: "https://claude.ai/artifact/DViwNjvjEJbyGd46UHe64y")!
    /// The widget's buttons open the app with these; it opens the web app.
    static let writeURL = URL(string: "kelengage://soul/write")!
    static let talkURL = URL(string: "kelengage://soul/talk")!

    private static var url: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?.appending(path: fileName)
    }

    static func load() -> SoulWidgetState {
        guard let url, let data = try? Data(contentsOf: url), let state = try? JSONDecoder().decode(Self.self, from: data) else { return .init() }
        return state
    }

    /// Saves it; returns whether anything the widget shows changed.
    @discardableResult
    func save() -> Bool {
        guard let url = Self.url else { return false }
        let old = Self.load()
        guard old.card != card || old.problem != problem || (fetchedAt != nil && old.fetchedAt == nil) else {
            if let data = try? JSONEncoder().encode(self) { try? data.write(to: url, options: .atomic) }
            return false
        }
        guard let data = try? JSONEncoder().encode(self) else { return false }
        try? data.write(to: url, options: .atomic)
        return true
    }
}
