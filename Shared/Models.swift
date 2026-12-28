import Foundation

// What the Kel Engage app pushes to the Companion (`put_snapshot`, rule `workSnapshot` + `X.workHealth.snapshot()`),
// read here with GET /api/state. Shared by the iPhone and watch apps (watchOS 10 APIs only). Every field the watch doesn't strictly need is optional, so a newer app that adds
// or drops fields can't break decoding. Titles and names are data written by a person: shown as plain text only.

struct StateResponse: Decodable {
    let snapshot: Snapshot?
    let inbox: [InboxItem]
}

struct Snapshot: Codable, Equatable {
    let v: Int
    /// When the app built it (ISO 8601). The app only syncs while it's open, so this can be hours old.
    var at: String?
    let today: String?
    let focus: String?
    let todos: [TodoItem]
    let groups: [TaskGroup]
    let waiting: [Waiting]?
    let health: Health?
    /// Every open task due from yesterday to 30 days ahead, soonest first, at most 64 (contract 4.6). The phone's
    /// reminders and notifications come from it. nil when an older Kel Engage built the snapshot: then nothing is known.
    var due_soon: [DueItem]? = nil

    struct TodoItem: Codable, Equatable, Identifiable {
        let id: String
        let title: String
        let minutes: Int?
        let project: String?
        var due: String? = nil
    }

    struct DueItem: Codable, Equatable, Identifiable {
        let id: String
        let title: String
        /// YYYY-MM-DD.
        let due: String
        let project: String?
    }

    struct TaskGroup: Codable, Equatable, Identifiable {
        let id: String
        let name: String
        let items: [TodoItem]
    }

    struct Waiting: Codable, Equatable, Identifiable {
        let id: String
        let title: String
        let overdue: Bool?
        var person: String? = nil
        var project: String? = nil
        /// YYYY-MM-DD.
        var follow_up: String? = nil
    }

    struct Health: Codable, Equatable {
        let today: String?
        /// "imperial" or "metric".
        let units: String?
        let calories: Calories?
        let weight: Weight?
        let plan: [PlanItem]?
        let recent: [RecentMeal]?

        struct Calories: Codable, Equatable {
            let eaten: Double?
            let target: Double?
        }
        struct Weight: Codable, Equatable {
            let date: String
            let kg: Double
        }
        struct PlanItem: Codable, Equatable, Identifiable {
            let id: String
            let activity: String
            let detail: String?
            let done: Bool?
        }
        struct RecentMeal: Codable, Equatable, Identifiable {
            let key: String
            let name: String
            let calories: Double?
            var id: String { key }
        }

        var usesPounds: Bool { units != "metric" }
    }

    var atDate: Date? { at.flatMap(ISO8601.parse) }
}

/// A change waiting in the Companion's inbox for the phone app (POST /api/inbox echoes one back).
struct InboxItem: Codable, Equatable, Identifiable {
    let id: String
    let at: String?
    let kind: String
    let title: String?
    let task_id: String?
    let item_id: String?
    /// Set on `scanned_food` (and `date` on every Health kind).
    var date: String? = nil
    var calories: Double? = nil
    /// `weight`, `meal_note` and `recent_meal`: what waits on the iPhone's Today for a tap.
    var kg: Double? = nil
    var text: String? = nil
    var key: String? = nil
    var name: String? = nil
    /// True when the Companion saved the change to the shared store at once: it never was in the inbox.
    var applied: Bool? = nil
}

/// A food from the barcode lookup with the servings Kel set: `scanned_food` sends these totals, and Kel Engage logs
/// them without asking again, because he checked them on the phone (IPHONE_PLAN.md D-7).
struct ScannedFood: Codable, Equatable {
    let barcode: String
    let name: String
    let quantity: String?
    let servings: Double
    let calories: Double
    let protein: Double
    let carbs: Double
    let fat: Double
    let date: String
}

/// A change the watch asks for. Encoded as the Companion's `cleanChange` kinds (companion/src/core.mjs).
enum Change: Codable, Equatable {
    case addTodo(title: String, top: Bool)
    case checkOff(taskID: String, title: String)
    case weight(value: Double, unit: String, date: String)
    case mealNote(text: String, date: String)
    case recentMeal(key: String, name: String, calories: Double?, date: String)
    case planDone(itemID: String, title: String, date: String)
    case scannedFood(ScannedFood)

    /// What the queue screen shows.
    var summary: String {
        switch self {
        case .addTodo(let title, _): "To-do: \(title)"
        case .checkOff(_, let title): "Done: \(title)"
        case .weight(let value, let unit, _): "Weight \(value.formatted(.number.precision(.fractionLength(1)))) \(unit)"
        case .mealNote(let text, _): "Meal: \(text)"
        case .recentMeal(_, let name, _, _): "Meal: \(name)"
        case .planDone(_, let title, _): "Done: \(title)"
        case .scannedFood(let food): "\(food.name), \(Int(food.calories.rounded())) cal"
        }
    }

    /// Health changes wait on the phone's Today for a tap (never-happen #5); the others are applied on their own.
    var waitsForPhone: Bool {
        switch self {
        case .weight, .mealNote, .recentMeal: true
        default: false
        }
    }

    /// The request body, with the client id that makes a retried post land once. `from` says where a Health change
    /// was made ("iphone"); the Companion ignores it on the other kinds.
    func body(cid: String, from: String? = nil) -> [String: Any] {
        var b: [String: Any] = ["cid": cid]
        if let from { b["from"] = from }
        switch self {
        case .addTodo(let title, let top):
            b["kind"] = "add_todo"; b["title"] = title; b["top"] = top
        case .checkOff(let id, let title):
            b["kind"] = "check_off"; b["task_id"] = id; b["title"] = title
        case .weight(let value, let unit, let date):
            b["kind"] = "weight"; b["value"] = value; b["unit"] = unit; b["date"] = date
        case .mealNote(let text, let date):
            b["kind"] = "meal_note"; b["text"] = text; b["date"] = date
        case .recentMeal(let key, let name, let calories, let date):
            b["kind"] = "recent_meal"; b["key"] = key; b["name"] = name; b["date"] = date
            if let calories { b["calories"] = calories }
        case .planDone(let id, let title, let date):
            b["kind"] = "plan_done"; b["item_id"] = id; b["title"] = title; b["date"] = date
        case .scannedFood(let food):
            b["kind"] = "scanned_food"; b["barcode"] = food.barcode; b["name"] = food.name; b["servings"] = food.servings
            b["calories"] = food.calories; b["protein"] = food.protein; b["carbs"] = food.carbs; b["fat"] = food.fat
            b["date"] = food.date
            if let quantity = food.quantity { b["quantity"] = quantity }
        }
        return b
    }
}

enum ISO8601 {
    nonisolated static func parse(_ text: String) -> Date? {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return withFraction.date(from: text) ?? ISO8601DateFormatter().date(from: text)
    }

    /// The device's local calendar date at the moment of the tap (design §4), YYYY-MM-DD.
    nonisolated static func localDay(_ date: Date = .now) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}
