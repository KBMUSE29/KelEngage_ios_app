import SwiftUI

// Soul's lessons (Kel, 2026-12-26): four a month from Kel's Audible Lessons doc, one a week, each with a small daily
// practice. Planning a month reads the doc from Google Drive on this iPhone, leaves out the work sections, and asks Claude
// through the Companion (POST /api/draft/lessons). The answer is a draft until Kel saves it.

/// One lesson in Kel's own words.
struct Lesson: Codable, Hashable { let section: String, trigger: String, move: String, source: String }

/// What `KEPhone.soulLessons` returns (derive-soul.js).
struct SoulLessons: Decodable {
    struct Week: Decodable, Identifiable {
        let n: Int, title: String, section: String, trigger: String, move: String, source: String
        let prompt: String, practice: String, lookback: String, done: Int
        /// This week's lesson, on a Sunday: the look-back shows.
        let sunday: Bool?
        var id: Int { n }
    }
    struct Month: Decodable, Identifiable { let id: String, name: String, current: Int?, weeks: [Week] }
    struct Plan: Decodable, Identifiable { let month: String, name: String; var id: String { month } }
    let now: Week?
    let practice_days: Int, journal_days: Int
    let plan: Plan?
    /// Picked while planning the week in Engage web.
    let picked: [Lesson]
    let months: [Month]
}

/// Reads the lessons doc. Nothing is written to it.
struct LessonsDoc {
    /// NA.LESSONS_DOC (rules/soul.js).
    static let id = "1KC1Er60SMhBOSXmcldW0xomOKJQjIZRNNr8J72Z0KlI"
    enum Problem: LocalizedError {
        case drive(Int)
        var errorDescription: String? { if case .drive(let status) = self { "Your Audible Lessons doc couldn't be read (\(status))." } else { nil } }
    }
    let account: GoogleAccount

    func json() async throws -> String {
        var request = URLRequest(url: URL(string: "https://docs.googleapis.com/v1/documents/\(Self.id)?includeTabsContent=true")!)
        request.setValue("Bearer \(try await account.accessToken())", forHTTPHeaderField: "Authorization")
        let (data, response) = try await account.http(request)
        guard response.statusCode == 200 else { throw Problem.drive(response.statusCode) }
        return String(decoding: data, as: UTF8.self)
    }
}

/// Claude's month, with the lessons it was picked from; the rules check it again when it's saved.
struct LessonsDraft {
    struct Data: Codable { let month: String, answer: JSONValue, lessons: [Lesson] }
    let data: Data
    let weeks: [SoulLessons.Week]
}

extension StoreCopy {
    func lessons(fromDoc json: String) throws -> [Lesson] {
        try Rules.shared.derive("lessonsFromDoc", state: state(), revision: revision, today: ISO8601.localDay(), arg: json, as: [Lesson].self)
    }
    func lessonsDraft(month: String, answer: JSONValue, lessons: [Lesson]) throws -> LessonsDraft {
        let data = LessonsDraft.Data(month: month, answer: answer, lessons: lessons)
        let weeks = try Rules.shared.derive("lessonDraft", state: state(), revision: revision, today: ISO8601.localDay(),
                                            arg: String(decoding: JSONEncoder().encode(data), as: UTF8.self), as: [SoulLessons.Week].self)
        return LessonsDraft(data: data, weeks: weeks)
    }
}
extension StoreCopy.Save {
    static func lessons(_ draft: LessonsDraft) -> Self { .change(.init(kind: "lessons_save", data: JSONValue.from(draft.data))) }
}

struct LessonText: View {
    let trigger: String, move: String, source: String
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("**When** ") + Text(verbatim: trigger)
            Text("**Then** ") + Text(verbatim: move)
            if !source.isEmpty { Text(verbatim: source).font(.caption).foregroundStyle(.secondary) }
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
    }
}

/// A week's lesson in full: what it is, the practice, and the questions to think about.
struct LessonWeekRows: View {
    let week: SoulLessons.Week
    var showsPractice = true, showsPrompt = true
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(week.title).font(.headline)
            LessonText(trigger: week.trigger, move: week.move, source: week.source)
        }
        if showsPractice {
            VStack(alignment: .leading, spacing: 2) {
                Text("Daily Practice").font(.caption).foregroundStyle(.secondary)
                Text(week.practice)
            }
        }
        if showsPrompt, !week.prompt.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                Text("To Think About").font(.caption).foregroundStyle(.secondary)
                Text(week.prompt).italic()
            }
        }
    }
}

/// Every month's lessons, newest first, and planning the next month's.
struct LessonMonthsView: View {
    @Environment(\.storeSave) private var save
    let months: [SoulLessons.Month]
    var plan: SoulLessons.Plan? = nil
    @State private var planning: SoulLessons.Plan?
    @State private var shown: String?
    private var month: SoulLessons.Month? { months.first { $0.id == shown } ?? months.first { $0.current != nil } ?? months.first }

    var body: some View {
        List {
            if let plan, save != nil { PlanLessonsSection(plan: plan) { planning = plan } }
            if months.isEmpty { Text("No lessons planned yet.").foregroundStyle(.secondary) }
            if months.count > 1 {
                Picker("Month", selection: Binding(get: { month?.id }, set: { shown = $0 })) {
                    ForEach(months) { Text($0.name).tag(Optional($0.id)) }
                }
            }
            if let month {
                ForEach(month.weeks) { week in
                    Section {
                        LessonWeekRows(week: week)
                        if !week.lookback.isEmpty {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Sunday Look-Back").font(.caption).foregroundStyle(.secondary)
                                Text(week.lookback)
                            }
                        }
                        if week.done > 0 { LabeledContent("Practiced", value: "\(week.done) \(week.done == 1 ? "day" : "days")") }
                    } header: {
                        Text("Week \(week.n)\(week.n == month.current ? " · Now" : "") · \(week.section)")
                    }
                }
            }
        }
        .navigationTitle("Lessons")
        .sheet(item: $planning) { PlanLessonsSheet(plan: $0) }
        .appPage()
    }
}

struct PlanLessonsSection: View {
    let plan: SoulLessons.Plan
    let action: () -> Void
    var body: some View {
        Section { Button("Plan \(plan.name)'s Lessons", systemImage: "calendar.badge.plus", action: action) } footer: {
            Text("Four lessons from your Audible Lessons doc, one a week, each with a small daily practice.")
        }
    }
}

/// Plan a month: Claude picks four lessons from the doc, and Kel saves them or asks again.
struct PlanLessonsSheet: View {
    @Environment(StoreCopy.self) private var copy
    @Environment(UploadStore.self) private var uploadStore
    @Environment(\.dismiss) private var dismiss
    let plan: SoulLessons.Plan
    @State private var draft: LessonsDraft?
    @State private var problem: String?
    @State private var task: Task<Void, Never>?
    @State private var isAsking = false
    @State private var google = GoogleAccount.shared

    var body: some View {
        NavigationStack {
            Form {
                if let draft {
                    ForEach(draft.weeks) { week in
                        Section("Week \(week.n) · \(week.section)") {
                            LessonWeekRows(week: week)
                            LabeledContent("Sunday") { Text(week.lookback).multilineTextAlignment(.leading) }
                        }
                    }
                    Section { Button("Ask Again", systemImage: "arrow.counterclockwise") { ask() }.disabled(isAsking) } footer: { Text("Nothing is saved until you tap Save.") }
                } else if google.isSignedIn {
                    Section {
                        Text("Claude picks four lessons from your Audible Lessons doc, one for each week, and gives each a small daily practice.")
                    } footer: {
                        Text("This iPhone reads the doc and sends its lessons to Claude. The work sections are left out.")
                    }
                } else {
                    Section {
                        Text("Your lessons are in a Google Doc, so this needs your Google sign-in.")
                        NavigationLink("Google Drive") { GoogleSettingsView() }
                    }
                }
                if let problem { Text(problem).foregroundStyle(.red) }
            }
            .modifier(ThinkingOverlay(words: isAsking ? "Claude is choosing your lessons…" : nil))
            .navigationTitle("\(plan.name)'s Lessons").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { task?.cancel(); dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if let draft { SaveFormButton(problem: $problem) { .lessons(draft) } done: { _ in dismiss() } } else {
                        Button("Plan") { ask() }.disabled(isAsking || !google.isSignedIn)
                    }
                }
            }
        }
        .interactiveDismissDisabled(isAsking || draft != nil)
    }

    private func ask() {
        guard let api = uploadStore.companion else { problem = uploadStore.configurationProblem ?? "Set up the Companion in Settings."; return }
        struct Body: Encodable { let month: String, lessons: [Lesson] }
        problem = nil
        isAsking = true
        task = Task {
            defer { isAsking = false }
            do {
                let lessons = try copy.lessons(fromDoc: await LessonsDoc(account: google).json())
                let answer = try await api.draft("lessons", Body(month: plan.month, lessons: lessons), field: "plan")
                guard !Task.isCancelled else { return }
                draft = try copy.lessonsDraft(month: plan.month, answer: answer, lessons: lessons)
            } catch {
                if !Task.isCancelled { problem = (error as? Rules.RulesError)?.plain ?? (error is URLError ? "This needs a connection. Nothing was changed." : error.localizedDescription) }
            }
        }
    }
}
