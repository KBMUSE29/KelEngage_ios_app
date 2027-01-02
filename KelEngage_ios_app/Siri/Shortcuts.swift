#if os(iOS)
import AppIntents
import SwiftUI

// Siri, Shortcuts and the Action button (Kel, 2026-12-26). Each one saves as the app does, through StoreCopy, or opens the
// screen for it. A new to-do or weigh-in is kept on this iPhone first, so it works with no signal.

/// A place a shortcut asks the app to open.
@Observable final class AppRouter {
    static let shared = AppRouter()
    enum Place: Equatable { case meal, scan, review, week, todos, voice, addTodo }
    var place: Place?
    /// Settings or Feedback, over whatever page is showing.
    var sheet: AppSheet?
}

struct SiriProblem: LocalizedError, CustomLocalizedStringResourceConvertible {
    let message: String
    var errorDescription: String? { message }
    var localizedStringResource: LocalizedStringResource { "\(message)" }
}

enum SiriSave {
    static func ready() async throws -> StoreCopy {
        let copy = AppServices.storeCopy
        if !copy.isComplete { await copy.refresh() }
        guard copy.isComplete, copy.isSwitched else { throw SiriProblem(message: "Open Kel Engage once first, so your lists are on this iPhone.") }
        return copy
    }
    /// `after`: what to say; saved with no signal, it says that it's waiting.
    static func run(_ request: StoreCopy.Save, said: String) async throws -> IntentDialog {
        let copy = try await ready()
        do {
            _ = try await copy.save(request)
        } catch StoreCopy.SaveError.offline {
            throw SiriProblem(message: "That needs a connection. Nothing was changed.")
        } catch let error where !(error is StoreCopy.SaveError) {
            throw SiriProblem(message: error.localizedDescription)
        }
        return copy.waiting.isEmpty ? "\(said)" : "\(said) It will sync when you're back online."
    }
}

struct AddTodoIntent: AppIntent {
    static let title: LocalizedStringResource = "Add a To-Do"
    static let description = IntentDescription("Adds a to-do to Kel Engage without opening it.")
    @Parameter(title: "To-Do", requestValueDialog: "What's the to-do?") var text: String
    @Parameter(title: "Top of the List", default: false) var top: Bool
    static var parameterSummary: some ParameterSummary { Summary("Add \(\.$text) to my to-dos") { \.$top } }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let title = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
        guard !title.isEmpty else { throw $text.needsValueError("What's the to-do?") }
        return .result(dialog: try await SiriSave.run(.addTodo(title: title, top: top), said: "Added “\(title)”."))
    }
}

struct LogWeightIntent: AppIntent {
    static let title: LocalizedStringResource = "Log My Weight"
    static let description = IntentDescription("Saves today's weight in Kel Engage.")
    @Parameter(title: "Weight", requestValueDialog: "What's your weight?") var weight: Double
    static var parameterSummary: some ParameterSummary { Summary("Log my weight as \(\.$weight)") }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let copy = try await SiriSave.ready()
        let unit = SiriWeight.unit(copy), day = ISO8601.localDay()
        let request = { StoreCopy.Save.weight(value: weight, unit: unit, date: day, confirm: $0) }
        // Far from the last weigh-in: Kel says yes first, as in the app.
        var sure = false
        if case .confirm(let message) = copy.check(request(false)) {
            try await requestConfirmation(dialog: "\(message.replacingOccurrences(of: " Check the number, or tap Save Anyway.", with: "")) Save it anyway?")
            sure = true
        }
        return .result(dialog: try await SiriSave.run(request(sure), said: "Saved \(weight.formatted(.number.precision(.fractionLength(0...1)))) \(unit == "lb" ? "pounds" : "kilograms")."))
    }
}
enum SiriWeight {
    static func unit(_ copy: StoreCopy) -> String {
        (try? Rules.shared.derive("weekReview", state: copy.state(), revision: copy.revision, today: ISO8601.localDay(), as: WeekReview.self))?.weight_unit ?? "lb"
    }
}

struct WhatsNextIntent: AppIntent {
    static let title: LocalizedStringResource = "What's Next"
    static let description = IntentDescription("Reads the next few things on your Kel Engage list.")
    /// It reads your list out, so the iPhone has to be unlocked.
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
    struct Next: Decodable { let titles: [String], more: Int }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let copy = try await SiriSave.ready()
        await copy.refresh()
        let next = try Rules.shared.derive("whatsNext", state: copy.state(), revision: copy.revision, today: ISO8601.localDay(), as: Next.self)
        return .result(dialog: "\(Self.words(next))")
    }
    static func words(_ next: Next) -> String {
        next.titles.isEmpty ? "Nothing is due. Enjoy the day." : next.titles.formatted(.list(type: .and)) + (next.more > 0 ? ", and \(next.more) more." : ".")
    }
}

struct LogMealIntent: AppIntent {
    static let title: LocalizedStringResource = "Log a Meal"
    static let description = IntentDescription("Opens Log Food in Kel Engage.")
    static let openAppWhenRun = true
    func perform() async throws -> some IntentResult { AppRouter.shared.place = .meal; return .result() }
}
struct ScanFoodIntent: AppIntent {
    static let title: LocalizedStringResource = "Scan Food"
    static let description = IntentDescription("Opens the barcode scanner in Kel Engage.")
    static let openAppWhenRun = true
    func perform() async throws -> some IntentResult { AppRouter.shared.place = .scan; return .result() }
}
struct WeeklyReviewIntent: AppIntent {
    static let title: LocalizedStringResource = "Weekly Review"
    static let description = IntentDescription("Opens your Weekly Review in Kel Engage.")
    static let openAppWhenRun = true
    func perform() async throws -> some IntentResult { AppRouter.shared.place = .review; return .result() }
}

struct EngageShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: AddTodoIntent(), phrases: ["Add a to-do in \(.applicationName)", "Add a to-do to \(.applicationName)", "New \(.applicationName) to-do", "Add a task in \(.applicationName)", "Add a task to \(.applicationName)", "Quick add in \(.applicationName)"], shortTitle: "Add a To-Do", systemImageName: "plus.circle")
        AppShortcut(intent: LogWeightIntent(), phrases: ["Log my weight in \(.applicationName)", "Log my weight with \(.applicationName)"], shortTitle: "Log My Weight", systemImageName: "scalemass")
        AppShortcut(intent: WhatsNextIntent(), phrases: ["What's next in \(.applicationName)", "What's on my \(.applicationName) list"], shortTitle: "What's Next", systemImageName: "list.bullet")
        AppShortcut(intent: LogMealIntent(), phrases: ["Log a meal in \(.applicationName)", "Log food in \(.applicationName)"], shortTitle: "Log a Meal", systemImageName: "fork.knife")
        AppShortcut(intent: ScanFoodIntent(), phrases: ["Scan food in \(.applicationName)", "Scan a barcode in \(.applicationName)"], shortTitle: "Scan Food", systemImageName: "barcode.viewfinder")
        AppShortcut(intent: WeeklyReviewIntent(), phrases: ["Open my \(.applicationName) weekly review", "Start my weekly review in \(.applicationName)"], shortTitle: "Weekly Review", systemImageName: "calendar.badge.checkmark")
    }
}
#endif
