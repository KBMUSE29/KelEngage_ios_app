import Foundation
#if canImport(AppIntents)
import AppIntents
#endif
#if canImport(ActivityKit)
import ActivityKit
#endif

/// What the Today widget shows: the thing to do now, what comes after it, and the calories left. The app leaves it in the
/// App Group after every change; the widget only reads it. Titles are words Kel wrote: shown as plain text.
nonisolated struct TodayWidgetState: Codable, Equatable {
    struct Item: Codable, Equatable, Identifiable { let id: String, title: String, detail: String }
    /// YYYY-MM-DD it was made for.
    var day = ""
    var items: [Item] = []
    var caloriesLeft: Int?

    static let widgetKind = "TodayWidget"
    static let addURL = URL(string: "kelengage://add/todo")!
    static let foodURL = URL(string: "kelengage://add/food")!
    private static var url: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: SoulWidgetState.appGroup)?.appending(path: "today-card.json")
    }

    static func load() -> TodayWidgetState? {
        url.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(Self.self, from: $0) }
    }

    /// Saves it; returns whether anything the widget shows changed.
    @discardableResult
    func save() -> Bool {
        guard self != Self.load(), let url = Self.url, let data = try? JSONEncoder().encode(self) else { return false }
        return (try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])) != nil
    }

    /// This iPhone may no longer read the lists: nothing of them stays on the Home Screen.
    static func clear() -> Bool {
        guard let url, FileManager.default.fileExists(atPath: url.path()) else { return false }
        return (try? FileManager.default.removeItem(at: url)) != nil
    }
}

#if os(iOS)
/// What the widget's and the Lock Screen's buttons do. The app fills these in when it starts; the intents run in the app, never
/// in the widget, because only the app can save.
@MainActor
enum PhoneActions {
    static var checkOff: ((String) async -> Void)?
    static var focusDone: (() async -> Void)?
    static var focusMore: (() async -> Void)?
}

/// A check-off from the Today widget. `LiveActivityIntent` is what makes iOS run it in the app.
struct CheckOffIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Check Off"
    static let isDiscoverable = false
    @Parameter(title: "To-Do") var id: String

    init() {}
    init(id: String) { self.id = id }
    func perform() async throws -> some IntentResult { await PhoneActions.checkOff?(id); return .result() }
}

struct FocusDoneIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Done"
    static let isDiscoverable = false
    func perform() async throws -> some IntentResult { await PhoneActions.focusDone?(); return .result() }
}

struct FocusMoreIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "5 More Minutes"
    static let isDiscoverable = false
    func perform() async throws -> some IntentResult { await PhoneActions.focusMore?(); return .result() }
}

/// The focus timer on the Lock Screen and in the Dynamic Island.
nonisolated struct FocusActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable { var start: Date, end: Date }
    let title: String
}
#endif
