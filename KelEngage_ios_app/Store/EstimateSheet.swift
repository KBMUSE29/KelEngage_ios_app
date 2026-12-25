import PhotosUI
import SwiftUI
import UIKit

// Estimate with AI (IPHONE_PLAN §11, D-13; Kel's yes 2026-12-24): the meal's words and/or a photo go to the Companion's
// POST /api/estimate, which asks Claude with Engage web's own instructions (the key stays on the Companion, never here).
// The answer is a draft: Kel checks each item and taps Save (never-happen #5). The photo lives only in memory while the
// sheet is open and is never stored (#15). Meals only; exercise calories never come from AI (#7). Never retried by itself:
// each ask costs money.

/// What Claude estimated, as KH.estimate.checkEstimate returns it.
struct MealEstimate: Codable, Equatable {
    var items: [StoreCopy.Save.MealItem]
    var calories: Double, protein: Double, carbs: Double, fat: Double
    var notes: String?
}

extension CompanionAPI {
    /// The estimate errors in Kel's words (estimate.ts). A 404 or 503 "estimates not set up" means the route or the key
    /// isn't there yet.
    struct EstimateError: LocalizedError, Equatable {
        let message: String
        var notSetUp = false
        var errorDescription: String? { message }

        static func from(status: Int, body: String) -> EstimateError? {
            let error = (try? JSONDecoder().decode([String: String].self, from: Data(body.utf8)))?["error"] ?? ""
            switch (status, error) {
            case (200..<300, _): return nil
            case (404, _), (503, "estimates not set up"): return .init(message: "Estimates aren't set up yet. Enter the meal by hand for now.", notSetUp: true)
            case (503, _): return .init(message: "Claude is busy with another estimate. Try again in a minute.")
            case (429, _): return .init(message: "That's today's 40 estimates. Enter the meal by hand, or try again tomorrow.")
            case (502, "key refused"): return .init(message: "The Companion's Claude key was refused. Kel needs to check it.")
            case (502, "out of credit"): return .init(message: "The Claude account is out of credit.")
            case (502, "request refused"): return .init(message: "Claude couldn't estimate that. Try different words or another photo.")
            case (502, "unusable answer"): return .init(message: "Claude's answer couldn't be read. Try again, or enter it by hand.")
            case (502, _), (500..., _): return .init(message: "Claude can't be reached right now. Try again later.")
            case (403, _): return .init(message: "This iPhone may not ask for estimates. Pair it with Full data in Settings.")
            case (413, _): return .init(message: "The photo is too big. Try another one.")
            case (401, _): return .init(message: "Kel Engage didn't accept this iPhone's key. Pair it again in Settings.")
            default: return .init(message: "The estimate was refused (\(status)). Try different words.")
            }
        }
    }

    /// POST /api/estimate {desc?, photo?} → {estimate, usage}. Allows 100 seconds, as the contract asks.
    func estimate(desc: String, photoJPEG: Data?) async throws -> JSONValue {
        var body: [String: Any] = [:]
        if !desc.isEmpty { body["desc"] = String(desc.prefix(1000)) }
        if let photoJPEG { body["photo"] = ["media_type": "image/jpeg", "data": photoJPEG.base64EncodedString()] }
        let data: Data
        do {
            data = try await send("api/estimate", method: "POST", json: body, timeout: 100) { status, text in
                if let e = EstimateError.from(status: status, body: text) { throw e }
            }
        } catch let e as EstimateError {
            throw e
        } catch {
            throw EstimateError(message: "Offline or the Companion can't be reached. Nothing was estimated.")
        }
        struct Answer: Decodable { let estimate: JSONValue }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else {
            throw EstimateError(message: "Claude's answer couldn't be read. Try again, or enter it by hand.")
        }
        return answer.estimate
    }
}

enum MealPhoto {
    /// A JPEG at most 1568 px on its long side (what Claude reads at full detail), under the Companion's size limit.
    static func jpeg(_ image: UIImage) -> Data? {
        let long = max(image.size.width, image.size.height)
        let scale = min(1, 1568 / max(long, 1))
        let size = CGSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let resized = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        for quality in [0.8, 0.6, 0.4] {
            if let data = resized.jpegData(compressionQuality: quality), data.count * 4 / 3 < 1_900_000 { return data }
        }
        return nil
    }
}

/// Estimate with AI: describe the meal, add a photo, or both; then check Claude's draft and Save.
struct EstimateMealSheet: View {
    @Environment(StoreCopy.self) private var copy
    @Environment(UploadStore.self) private var uploadStore
    @Environment(\.storeSave) private var save
    @Environment(\.dismiss) private var dismiss
    let startText: String
    let startDay: Date
    /// Keeps the words on this iPhone for later; false when they couldn't be stored.
    let keep: (String, Date) -> Bool
    /// After Save, so Log Meal closes too.
    var saved: () -> Void = {}

    enum Stage: Equatable { case asking, estimating, review }
    @State private var stage = Stage.asking
    @State private var text = ""
    @State private var day = Date.now
    @State private var photo: UIImage?
    @State private var pick: PhotosPickerItem?
    @State private var showCamera = false
    @State private var problem: String?
    @State private var notSetUp = false
    // The draft
    @State private var name = ""
    @State private var items: [StoreCopy.Save.MealItem] = []
    @State private var numbers = ["", "", "", ""]
    @State private var notes: String?
    @State private var raw: JSONValue?
    @State private var asRecipe = false
    @State private var task: Task<Void, Never>?
    private static let fields = [("Calories", "cal"), ("Protein", "g"), ("Carbs", "g"), ("Fat", "g")]

    init(text: String = "", day: Date = .now, keep: @escaping (String, Date) -> Bool, saved: @escaping () -> Void = {}) {
        startText = text
        startDay = day
        self.keep = keep
        self.saved = saved
    }

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                switch stage {
                case .asking, .estimating: asking
                case .review: review
                }
                if let problem { Section { Text(problem).foregroundStyle(notSetUp ? Color.secondary : Color.red) } }
            }
            .disabled(stage == .estimating)
            .navigationTitle(stage == .review ? "Check the Estimate" : "Estimate with AI")
            .navigationBarTitleDisplayMode(.inline)
            .keyboardDoneButton()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { task?.cancel(); dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if stage == .review {
                        Button("Save") { submit() }.disabled(save == nil || name.trimmingCharacters(in: .whitespaces).isEmpty)
                    } else {
                        Button("Estimate") { ask() }.disabled(stage == .estimating || (trimmed.isEmpty && photo == nil) || notSetUp)
                    }
                }
            }
            .overlay {
                if stage == .estimating {
                    ProgressView("Claude is estimating…").padding(24).background(.regularMaterial, in: .rect(cornerRadius: 16))
                }
            }
            .fullScreenCover(isPresented: $showCamera) { CameraPicker { photo = $0 }.ignoresSafeArea() }
            .onChange(of: pick) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) { photo = image }
                    pick = nil
                }
            }
            .onAppear {
                if text.isEmpty { text = startText }
                day = startDay
            }
        }
        .presentationDetents([.large])
        .interactiveDismissDisabled(stage == .estimating)
    }

    @ViewBuilder private var asking: some View {
        Section {
            TextField("What did you eat?", text: $text, axis: .vertical).lineLimit(3...8)
        } footer: {
            Text("Say how much if you can (2 slices, a large bowl). Tap the microphone on the keyboard to dictate.")
        }
        Section {
            if let photo {
                HStack {
                    Image(uiImage: photo).resizable().scaledToFill().frame(width: 72, height: 72).clipShape(.rect(cornerRadius: 10))
                    Text("Photo added").foregroundStyle(.secondary)
                    Spacer()
                    Button("Remove", role: .destructive) { self.photo = nil }.buttonStyle(.borderless)
                }
            } else {
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    Button("Take a Photo", systemImage: "camera") { showCamera = true }
                }
                PhotosPicker(selection: $pick, matching: .images) { Label("Choose a Photo", systemImage: "photo") }
            }
        } footer: {
            Text("The photo goes to Claude for this estimate only. It isn't kept on this iPhone or anywhere else.")
        }
        LogDayRow(day: $day)
        if problem != nil, !trimmed.isEmpty {
            Section {
                Button("Keep for Later", systemImage: "tray.and.arrow.down") {
                    if keep(trimmed, day) { dismiss() } else { problem = "This iPhone couldn't store it. Free up some space and try again." }
                }
            } footer: {
                Text("Your words stay on this iPhone, under Meals to Finish. A photo isn't kept.")
            }
        }
    }

    @ViewBuilder private var review: some View {
        Section {
            TextField("Name", text: $name)
        } footer: {
            if let notes, !notes.isEmpty { Text(notes) }
        }
        MealItemsEditor(items: $items, numbers: $numbers, problem: $problem, title: "What Claude Counted")
        Section {
            ForEach(Self.fields.indices, id: \.self) { i in NumberRow(Self.fields[i].0, text: $numbers[i], unit: Self.fields[i].1) }
        } header: {
            Text("Totals")
        } footer: {
            Text("An estimate, not a measurement: check the amounts before you save. Totals move with the items.")
        }
        if !items.isEmpty {
            Toggle(isOn: $asRecipe) {
                Text("Also Save as a Recipe")
                Text("Under its name in Recipes, to log again with amounts you can change.")
            }
        }
        LogDayRow(day: $day)
        Section { Button("Start Over", systemImage: "arrow.counterclockwise") { stage = .asking; problem = nil } }
    }

    private func ask() {
        guard let api = uploadStore.companion else { problem = uploadStore.configurationProblem ?? "Set up the Companion in Settings."; return }
        let jpeg = photo.flatMap(MealPhoto.jpeg)
        if photo != nil, jpeg == nil { problem = "That photo couldn't be made small enough. Try another one."; return }
        problem = nil
        stage = .estimating
        let desc = trimmed
        task = Task {
            do {
                let answer = try await api.estimate(desc: desc, photoJPEG: jpeg)
                guard !Task.isCancelled else { return }
                let data = try JSONEncoder().encode(answer)
                let checked = try Rules.shared.derive("checkEstimate", state: copy.state(), revision: copy.revision, today: ISO8601.localDay(),
                                                      arg: String(decoding: data, as: UTF8.self), as: MealEstimate?.self)
                guard let checked else { throw CompanionAPI.EstimateError(message: "Claude's answer couldn't be read. Try again, or enter it by hand.") }
                raw = answer
                items = checked.items
                numbers = [Typed.text(checked.calories, digits: 0), Typed.text(checked.protein), Typed.text(checked.carbs), Typed.text(checked.fat)]
                notes = checked.notes
                if name.isEmpty { name = desc.isEmpty ? (checked.items.first?.name ?? "Meal") : String(desc.prefix(300)) }
                stage = .review
            } catch {
                guard !Task.isCancelled else { return }
                notSetUp = (error as? CompanionAPI.EstimateError)?.notSetUp == true
                problem = (error as? CompanionAPI.EstimateError)?.message ?? (error as? Rules.RulesError)?.message ?? error.localizedDescription
                stage = .asking
            }
        }
    }

    private func submit() {
        guard let save else { return }
        let meal = StoreCopy.Save.EstimatedMeal(description: name.trimmingCharacters(in: .whitespacesAndNewlines), date: ISO8601.localDay(day),
                                                calories: numbers[0], protein: numbers[1], carbs: numbers[2], fat: numbers[3],
                                                items: items, raw: raw, as_recipe: asRecipe, recipe_id: asRecipe ? StoreCopy.newID("rc") : nil)
        let request = StoreCopy.Save.estimatedMeal(meal)
        if case .problem(let message) = copy.check(request) { problem = message; return }
        save.run(request)
        photo = nil
        dismiss()
        saved()
    }
}

/// The camera, for a photo of a meal. The picture stays in memory only.
struct CameraPicker: UIViewControllerRepresentable {
    let took: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ picker: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker
        init(_ parent: CameraPicker) { self.parent = parent }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage { parent.took(image) }
            parent.dismiss()
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.dismiss() }
    }
}
