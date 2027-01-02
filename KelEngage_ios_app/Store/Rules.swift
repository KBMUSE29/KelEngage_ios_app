import Foundation
import JavaScriptCore

/// Kel Engage's own rules (KBMUSE29/KelEngage `src/rules`, window.NA) running in JavaScriptCore, so the phone works out
/// its lists exactly as the web app does (IPHONE_PLAN §9.4). One context, made once, on the main actor. The rules are
/// pure functions: no page, no network, no storage. Both files ship inside the app and are never downloaded.
///
/// `engage-rules.js` is made from the KelEngage repo by `scripts/rules-bundle.sh` (never committed: that repo is
/// private). Without it the screens say so.
final class Rules {
    static let shared = Rules()

    private var context: JSContext?
    private(set) var loadError: String?
    private var stateRevision: Int?

    var isAvailable: Bool { context != nil }

    private init() {
        guard let rulesURL = Bundle.main.url(forResource: "engage-rules", withExtension: "js"),
              let deriveURL = Bundle.main.url(forResource: "derive-actions", withExtension: "js"),
              let rules = try? String(contentsOf: rulesURL, encoding: .utf8),
              let derive = try? String(contentsOf: deriveURL, encoding: .utf8) else {
            loadError = "This build doesn't include Kel Engage's rules."
            return
        }
        guard let ctx = JSContext() else { loadError = "JavaScriptCore isn't available."; return }
        var thrown: String?
        ctx.exceptionHandler = { _, value in thrown = value?.toString() }
        ctx.evaluateScript(rules, withSourceURL: rulesURL)
        ctx.evaluateScript(derive, withSourceURL: deriveURL)
        // Body, Mind and Briefing (derive-body.js) add to KEPhone.
        // Then training, recipe and Card Palace changes (derive-plan.js), the journal (derive-journal.js) Ask Claude (derive-ask.js), Feedback (derive-feedback.js), lessons and songs (derive-soul.js) and the Weekly Review (derive-week.js).
        for name in ["derive-body", "derive-plan", "derive-journal", "derive-ask", "derive-feedback", "derive-soul", "derive-week", "derive-meals", "derive-activity", "derive-tasks", "derive-now"] {
            if let url = Bundle.main.url(forResource: name, withExtension: "js"), let more = try? String(contentsOf: url, encoding: .utf8) {
                ctx.evaluateScript(more, withSourceURL: url)
            } else {
                thrown = thrown ?? "\(name).js is missing."
            }
        }
        if let thrown { loadError = "The rules didn't load: \(thrown)"; return }
        context = ctx
        info = Bundle.main.url(forResource: "engage-rules", withExtension: "json")
            .flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(Info.self, from: $0) }
    }

    /// engage-rules.json: which commit of the rules this build carries.
    struct Info: Decodable { let commit: String; let schema_version: Int }
    private(set) var info: Info?

    /// Calls `NA.<fn>` or `KH.<fn>` with JSON arguments and returns its result as JSON text ("null" for nothing).
    /// For the tests that replay engage-rules-vectors.json.
    func call(lib: String, fn: String, argsJSON: String) throws -> String {
        guard let ctx = context else { throw RulesError(message: loadError ?? "No rules.") }
        var thrown: String?
        ctx.exceptionHandler = { _, value in thrown = value?.toString() }
        ctx.setObject(argsJSON, forKeyedSubscript: "__args" as NSString)
        let out = ctx.evaluateScript("(function(){var r=(\(lib == "KH" ? "KH" : "NA"))[\"\(fn)\"].apply(null,JSON.parse(__args));return r===undefined?'null':JSON.stringify(r)})()")
        if let thrown { throw RulesError(message: thrown) }
        stateRevision = nil
        return out?.toString() ?? "null"
    }

    /// Calls `KEPhone.<name>(S, today, arg)` on the state of `revision` and decodes what it returns. The state is handed
    /// over as JSON text and parsed once per revision, so nothing is bridged value by value.
    func derive<T: Decodable>(_ name: String, state: @autoclosure () -> [String: JSONValue], revision: Int,
                              today: String, arg: String? = nil, as type: T.Type) throws -> T {
        guard let ctx = context else { throw RulesError(message: loadError ?? "No rules.") }
        var thrown: String?
        ctx.exceptionHandler = { _, value in thrown = value?.toString() }
        if stateRevision != revision {
            let json = String(decoding: try JSONEncoder().encode(state()), as: UTF8.self)
            ctx.setObject(json, forKeyedSubscript: "__state" as NSString)
            ctx.evaluateScript("var S = JSON.parse(__state); __state = null;")
            if let thrown { throw RulesError(message: thrown) }
            stateRevision = revision
        }
        ctx.setObject(today, forKeyedSubscript: "__today" as NSString)
        ctx.setObject(arg ?? NSNull(), forKeyedSubscript: "__arg" as NSString)
        let out = ctx.evaluateScript("JSON.stringify(KEPhone.\(name)(S, __today, __arg))")
        if let thrown { stateRevision = nil; throw RulesError(message: thrown) }
        guard let text = out?.toString(), text != "undefined" else { throw RulesError(message: "\(name) returned nothing.") }
        return try JSONDecoder().decode(T.self, from: Data(text.utf8))
    }

    struct RulesError: LocalizedError {
        let message: String
        var errorDescription: String? { "Kel Engage's rules stopped: \(message)" }
    }
}

/// What `KEPhone.actions` returns (derive-actions.js).
struct ActionsLists: Decodable, Equatable {
    struct Item: Decodable, Equatable, Identifiable, Hashable {
        let id: String
        let title: String
        let due: String?
        let minutes: Double?
        let places: [String]
        let `repeat`: String?
        let project: String?
        let hidden_until: String?
        /// The next checklist item, and whether the web's Quick and Due soon filters keep it.
        var next: String? = nil
        var quick: Bool? = nil
        var soon: Bool? = nil
        var priority: String? = nil
        /// It's in Next Action.
        var pinned: Bool? = nil
    }
    struct Todos: Decodable, Equatable { let top: [Item]; let total: Int }
    struct Group: Decodable, Equatable, Identifiable { let id: String; let name: String; let total: Int; let items: [Item] }
    struct Project: Decodable, Equatable, Identifiable { let id: String; let name: String; let open: Int; let waiting: Bool; let week: Bool; let steps: [Item] }
    struct ProjectGroup: Decodable, Equatable, Identifiable { let id: String; let name: String; let projects: [Project] }

    let schema: Int
    let read_only: Bool
    let focus: String
    let waiting: Int
    let follow_ups: Int
    let next_five: [Item]
    let todos: Todos
    let past_due: Int
    let due_today: Int
    let done_today: Int
    let groups: [Group]
    let projects: [ProjectGroup]
    let all_todos: [Item]
    /// Checked off today, project steps too, the latest first.
    var done: [Item]? = nil
    /// The same to-dos' ids with a due day first, soonest on top (NA.dueFirst).
    let due_first: [String]
    /// And in Kel's own order. In both, High is first and Low last.
    let my_order: [String]
    let later: [Item]
    let todos_time: String
}

/// What `KEPhone.projects` returns: every group's projects in priority order (the web app's Projects tab).
struct ProjectsLists: Decodable, Equatable {
    struct Project: Decodable, Equatable, Identifiable, Hashable {
        let id: String
        let name: String
        let status: String
        let priority: Double
        let closed: String?
        /// The next action, or "Closed", "Parked", "Waiting on someone", "Plan is empty".
        let line: String
        /// "amber" or "muted", as the web app colours the line.
        let tone: String
        let minutes: Double?
        let left: Int
        let done: Int
        let total: Int
        let pct: Double?
        let quiet: Int
        /// Minutes the open steps add up to.
        var minutes_left: Double? = nil
    }
    struct Group: Decodable, Equatable, Identifiable { let id: String; let name: String; let projects: [Project] }
    let schema: Int
    let read_only: Bool
    let groups: [Group]

    /// Every group's active projects, in Kel's order.
    var active: [Project] { groups.flatMap(\.projects).filter { !["parked", "done", "archived"].contains($0.status) } }
    var activeCount: Int { active.count }
}

/// What `KEPhone.project` returns: one project's header and plan.
struct ProjectPage: Decodable, Equatable {
    struct Step: Decodable, Equatable, Identifiable {
        let id: String
        let n: Int
        let title: String
        let status: String
        let minutes: Double?
        let places: String
        let checklist: String
        let took: String
        var next: String? = nil
        /// "Waiting on Sam, 10 days".
        var waiting: String? = nil, pinned: Bool? = nil
    }
    let id: String
    let name: String
    let group: String?
    let priority: Double
    let status: String
    let done: Int
    let total: Int
    let last_done: String?
    let last_ago: Int?
    var minutes_left: Double? = nil
    let time_left: String
    let time_done: String
    let plan: [Step]
}

/// What `KEPhone.waiting` returns: the web app's Waiting screen.
struct WaitingLists: Decodable, Equatable {
    struct Row: Decodable, Equatable, Identifiable {
        let id: String
        let person: String
        let task: String
        let project: String?
        let since: String?
        let ago: String
        let days: Int
        let follow_up: String?
        let overdue: Bool
    }
    let schema: Int
    let read_only: Bool
    let soon: [Row]
    let later: [Row]
    /// Everyone's ids as Actions shows them.
    let order: [String]
}

/// One to-do or step's sheet (`KEPhone.task`, H-20261224-4): its words cut into plain text and https links by the web's
/// `NA.taskLinkView`, so an address in the notes, a checklist item or the link opens in the browser.
struct TaskDetail: Decodable, Equatable {
    struct Part: Decodable, Equatable, Hashable {
        let text: String
        let url: String?
    }
    struct CheckItem: Decodable, Equatable, Identifiable {
        let id: String
        let words: String
        let done: Bool
        /// The step's sentence with its links in place; an address linked before it stays plain words.
        let parts: [Part]
        /// Exactly as saved, for changing it.
        var text: String? = nil
    }
    let id: String
    let title: String
    let status: String
    let project: String?
    let notes: [Part]
    let link: Part?
    let checklist: [CheckItem]
    var pinned: Bool? = nil
    var due: String? = nil, minutes: Double? = nil, places: [String]? = nil, `repeat`: String? = nil
}
