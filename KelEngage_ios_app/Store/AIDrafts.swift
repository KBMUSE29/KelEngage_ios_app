import SwiftUI

// Plan or adjust a week, and New Recipe, with Claude (Kel, 2026-12-25): asked through the Companion (POST /api/draft/…,
// KelEngage companion/src/drafts.ts), as a meal estimate is. The rules build the request and check the answer; what comes
// back is a draft Kel looks over and saves (never-happen #5). Never retried by itself: each ask costs money.

/// What `KEPhone.planRequest` returns.
struct PlanAsk: Decodable { let adjust: Bool, week_start: String, was: JSONValue?, request: JSONValue }

/// Claude's week, with what it was asked about, so a newer plan is never written over.
struct PlanAnswer {
    struct Data: Codable { let answer: JSONValue, adjust: Bool, feedback: String, week_start: String, was: JSONValue? }
    let id: String, data: Data
}

/// What `KEPhone.planPreview` returns.
struct PlanPreview: Decodable {
    struct Item: Decodable, Identifiable { let id: String, activity: String, detail: String, note: String }
    struct Day: Decodable, Identifiable { let day: String, changed: Bool, items: [Item]; var id: String { day } }
    let notes: String, days: [Day]
}

struct RecipeAim: Codable {
    struct Macros: Codable { let p: Double, c: Double, f: Double }
    let aim: Double, macros: Macros?
}

extension CompanionAPI {
    struct DraftError: LocalizedError, Equatable {
        let message: String
        var errorDescription: String? { message }

        static func from(status: Int, body: String) -> DraftError? {
            if (200..<300).contains(status) { return nil }
            switch (status, (try? JSONDecoder().decode([String: String].self, from: Data(body.utf8)))?["error"] ?? "") {
            case (404, _), (503, "estimates not set up"): return .init(message: "This isn't set up on the Companion yet.")
            case (503, _): return .init(message: "Claude is busy. Try again in a minute.")
            case (429, _): return .init(message: "That's today's 20 plans and recipes. Try again tomorrow.")
            case (502, "key refused"): return .init(message: "The Companion's Claude key was refused. Kel needs to check it.")
            case (502, "out of credit"): return .init(message: "The Claude account is out of credit.")
            case (502, "unusable answer"), (502, "request refused"): return .init(message: "Claude's answer couldn't be used. Try again, or say it differently.")
            case (403, _): return .init(message: "This iPhone may not ask. Pair it with Full data in Settings.")
            case (401, _): return .init(message: "Kel Engage didn't accept this iPhone's key. Pair it again in Settings.")
            case (500..., _): return .init(message: "Claude can't be reached right now. Try again later.")
            default: return .init(message: "That was refused (\(status)).")
            }
        }
    }

    /// POST /api/draft/<kind> → its `field`.
    func draft(_ kind: String, _ body: some Encodable, field: String) async throws -> JSONValue {
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(body)) as? [String: Any]
        let data: Data
        do {
            data = try await send("api/draft/\(kind)", method: "POST", json: json, timeout: 110) { status, text in
                if let e = DraftError.from(status: status, body: text) { throw e }
            }
        } catch let e as DraftError { throw e } catch {
            throw DraftError(message: "Offline or the Companion can't be reached. Nothing was changed.")
        }
        guard let answer = (try? JSONDecoder().decode(JSONValue.self, from: data))?.object?[field] else {
            throw DraftError(message: "Claude's answer couldn't be read. Try again.")
        }
        return answer
    }
}

private struct ThinkingOverlay: ViewModifier {
    let words: String?
    func body(content: Content) -> some View {
        content.disabled(words != nil).overlay {
            if let words { ProgressView(words).padding(24).background(.regularMaterial, in: .rect(cornerRadius: 16)) }
        }
    }
}

/// Training › Plan or Adjust This Week with AI.
struct PlanWithAISheet: View {
    @Environment(StoreCopy.self) private var copy
    @Environment(UploadStore.self) private var uploadStore
    @Environment(\.dismiss) private var dismiss
    let adjust: Bool
    @State private var feedback = ""
    @State private var answer: PlanAnswer?
    @State private var preview: PlanPreview?
    @State private var problem: String?
    @State private var task: Task<Void, Never>?
    @State private var isAsking = false

    private var words: String { feedback.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                if let preview { review(preview) } else {
                    Section {
                        TextField(adjust ? "Knee is sore, swap Thursday's run for the bike" : "Anything to plan around? (optional)", text: $feedback, axis: .vertical).lineLimit(3...8)
                    } footer: {
                        Text((adjust ? "Say what to change. Past days and days you've logged stay as they are. " : "")
                             + "Your goals, schedule, latest weight and recent exercise go to Claude for this. Nothing changes until you save.")
                    }
                }
                if let problem { Text(problem).foregroundStyle(.red) }
            }
            .modifier(ThinkingOverlay(words: isAsking ? "Claude is planning…" : nil))
            .navigationTitle(preview != nil ? "Check the Plan" : adjust ? "Adjust This Week" : "Plan This Week")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { task?.cancel(); dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if let answer { SaveFormButton(problem: $problem) { .planDraft(answer) } done: { _ in dismiss() } } else {
                        Button(adjust ? "Adjust" : "Plan") { ask() }.disabled(isAsking || (adjust && words.isEmpty))
                    }
                }
            }
        }
        .interactiveDismissDisabled(isAsking || answer != nil)
    }

    @ViewBuilder private func review(_ preview: PlanPreview) -> some View {
        if !preview.notes.isEmpty { Section("Claude Says") { Text(preview.notes) } }
        ForEach(preview.days) { day in
            Section {
                if day.items.isEmpty { Text("Rest day").foregroundStyle(.secondary) }
                ForEach(day.items) { item in
                    VStack(alignment: .leading, spacing: 2) {
                        LabeledContent(item.activity, value: item.detail)
                        if !item.note.isEmpty { Text(item.note).font(.caption).foregroundStyle(.secondary) }
                    }
                }
            } header: {
                HStack {
                    Text(DayText.short(day.day) ?? day.day)
                    if day.changed { Spacer(); Text("Changed").foregroundStyle(.orange) }
                }
            }
        }
        Section { Button("Ask Again", systemImage: "arrow.counterclockwise") { answer = nil; self.preview = nil; problem = nil } } footer: {
            Text("Plans are general guidance, not medical advice. If something hurts, ease off and ask a professional.")
        }
    }

    private func ask() {
        guard let api = uploadStore.companion else { problem = uploadStore.configurationProblem ?? "Set up the Companion in Settings."; return }
        problem = nil
        isAsking = true
        let words = words
        task = Task {
            defer { isAsking = false }
            do {
                await copy.refresh()
                let ask = try Rules.shared.derive("planRequest", state: copy.state(), revision: copy.revision, today: ISO8601.localDay(), arg: words, as: PlanAsk.self)
                let plan = try await api.draft("plan", ["request": ask.request], field: "plan")
                guard !Task.isCancelled else { return }
                let made = PlanAnswer(id: UUID().uuidString.lowercased(), data: .init(answer: plan, adjust: ask.adjust, feedback: words, week_start: ask.week_start, was: ask.was))
                preview = try copy.planPreview(made)
                answer = made
            } catch {
                if !Task.isCancelled { problem = (error as? Rules.RulesError)?.plain ?? error.localizedDescription }
            }
        }
    }
}

extension Rules.RulesError {
    /// The sentence a rule threw, without JavaScript's "Error: ".
    var plain: String { message.hasPrefix("Error: ") ? String(message.dropFirst(7)) : message }
}

extension StoreCopy {
    func planPreview(_ answer: PlanAnswer) throws -> PlanPreview {
        let arg = JSONValue.object(["id": .string(answer.id), "now": .string(Date.now.formatted(.iso8601)), "data": JSONValue.from(answer.data) ?? .null])
        return try Rules.shared.derive("planPreview", state: state(), revision: revision, today: ISO8601.localDay(),
                                       arg: String(decoding: JSONEncoder().encode(arg), as: UTF8.self), as: PlanPreview.self)
    }
}

/// Recipes › New with AI: say what to make, then check Claude's draft in the ordinary recipe form.
struct RecipeWithAISheet: View {
    @Environment(StoreCopy.self) private var copy
    @Environment(UploadStore.self) private var uploadStore
    @Environment(\.dismiss) private var dismiss
    let made: (String) -> Void
    @State private var words = ""
    @State private var draft: RecipeForm?
    @State private var problem: String?
    @State private var task: Task<Void, Never>?
    @State private var isAsking = false

    private var trimmed: String { words.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        if let draft { RecipeFormSheet(id: nil, draft: draft, made: made) } else {
            NavigationStack {
                Form {
                    Section {
                        TextField("A high-protein chicken burrito bowl", text: $words, axis: .vertical).lineLimit(3...8)
                    } header: {
                        Text("What would you like to make?")
                    } footer: {
                        Text("Claude sizes one serving for a meal from your daily targets. You check the draft before it's saved.")
                    }
                    if let problem { Text(problem).foregroundStyle(.red) }
                }
                .modifier(ThinkingOverlay(words: isAsking ? "Claude is writing…" : nil))
                .navigationTitle("New with AI").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { task?.cancel(); dismiss() } }
                    ToolbarItem(placement: .confirmationAction) { Button("Write It") { ask() }.disabled(isAsking || trimmed.isEmpty) }
                }
            }
            .interactiveDismissDisabled(isAsking)
        }
    }

    private func ask() {
        guard let api = uploadStore.companion else { problem = uploadStore.configurationProblem ?? "Set up the Companion in Settings."; return }
        struct Body: Encodable { let ask: String, aim: Double, macros: RecipeAim.Macros? }
        problem = nil
        isAsking = true
        let words = String(trimmed.prefix(500))
        task = Task {
            defer { isAsking = false }
            do {
                let aim = try Rules.shared.derive("recipeAim", state: copy.state(), revision: copy.revision, today: ISO8601.localDay(), as: RecipeAim.self)
                let recipe = try await api.draft("recipe", Body(ask: words, aim: aim.aim, macros: aim.macros), field: "recipe")
                guard !Task.isCancelled else { return }
                let form = try Rules.shared.derive("recipeDraft", state: copy.state(), revision: copy.revision, today: ISO8601.localDay(),
                                                   arg: String(decoding: JSONEncoder().encode(recipe), as: UTF8.self), as: RecipeForm?.self)
                guard let form else { throw CompanionAPI.DraftError(message: "Claude's answer couldn't be used. Try again, or say it differently.") }
                draft = form
            } catch {
                if !Task.isCancelled { problem = (error as? Rules.RulesError)?.plain ?? error.localizedDescription }
            }
        }
    }
}
