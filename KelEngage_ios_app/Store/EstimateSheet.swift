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
