import SwiftUI
import UIKit

// Feedback from the phone, by Engage web's rules (derive-feedback.js). About this app, it stays in the store's
// ios_feedback, which Engage web never reads; about Engage web, it goes to feedback. A picture of a screen can be drawn on and
// goes with the item. Nothing is sent until Kel taps Send.

/// One picture on a feedback item, already marked up. Small enough that four fit in one save to the store.
struct FeedbackShot: Codable, Equatable, Identifiable {
    var id = StoreCopy.newID("fp")
    var jpeg: Data
    /// The screen it was taken on.
    var place = ""

    static let maxBytes = 150_000
    static func jpeg(_ image: UIImage) -> Data? {
        let long = max(image.size.width, image.size.height) * image.scale
        for limit in [1600.0, 1200, 900, 600] {
            let k = min(1, limit / max(long, 1)) * image.scale
            let size = CGSize(width: max(1, (image.size.width * k).rounded()), height: max(1, (image.size.height * k).rounded()))
            let format = UIGraphicsImageRendererFormat.default()
            format.scale = 1
            format.opaque = true
            let small = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
            for quality in [0.75, 0.6, 0.45, 0.3] {
                if let data = small.jpegData(compressionQuality: quality), data.count <= maxBytes { return data }
            }
        }
        return nil
    }
}

struct FeedbackDraft: Codable, Equatable {
    enum Kind: String, Codable, CaseIterable { case idea, bug }
    static let maxShots = 4
    var kind = Kind.idea
    var text = ""
    /// Engage web's panel ids: actions, mind, health (Body), soul.
    var panel = "actions"
    var place = ""
    /// About this app; otherwise about Engage web, which the nightly build works on.
    var isAboutPhone = true
    var shots: [FeedbackShot] = []

    var hasContent: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !shots.isEmpty }
}

/// The feedback being written, and the button that marks up the screen on show. The draft is kept on this iPhone, so
/// closing the app never loses it.
@Observable
final class FeedbackCenter {
    static let shared = FeedbackCenter()

    var draft: FeedbackDraft? { didSet { if draft != oldValue { keep(pictures: draft?.shots != oldValue?.shots) } } }
    /// When the orange markup button is on screen (Settings › Feedback).
    enum ButtonMode: String, CaseIterable {
        case whileAdding, always, off
        var label: String { switch self { case .whileAdding: "While Adding Feedback"; case .always: "Always"; case .off: "Off" } }
    }
    var buttonMode: ButtonMode { didSet { defaults.set(buttonMode.rawValue, forKey: Self.modeKey) } }
    private static let modeKey = "feedbackButtonMode"
    /// Kel tapped Mark Up a Screen, so the button shows for this draft whatever the setting.
    var isCollecting = false
    var showsButton: Bool { isCollecting || buttonMode == .always || (buttonMode == .whileAdding && draft != nil) }
    /// The page Feedback was opened from: where a new item is about.
    @ObservationIgnored var origin: (place: String, panel: String?)?

    @ObservationIgnored private let file: URL
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var later: Task<Void, Never>?

    init(file: URL = URL.applicationSupportDirectory.appending(path: "feedback-draft.json"), defaults: UserDefaults = .standard) {
        self.file = file
        self.defaults = defaults
        // Before build 20 there was only on or off: on stays on.
        buttonMode = defaults.string(forKey: Self.modeKey).flatMap(ButtonMode.init) ?? (defaults.bool(forKey: "feedbackButton") ? .always : .whileAdding)
        draft = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(FeedbackDraft.self, from: $0) }
    }

    /// Pictures are written at once; typing a moment after it stops.
    private func keep(pictures: Bool) {
        later?.cancel()
        if pictures || draft == nil { write(); return }
        later = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            if !Task.isCancelled { self?.write() }
        }
    }
    func write() {
        guard let draft, let data = try? JSONEncoder().encode(draft) else { try? FileManager.default.removeItem(at: file); return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    func add(_ shot: FeedbackShot, panel: String?) {
        var next = draft ?? FeedbackDraft()
        guard next.shots.count < FeedbackDraft.maxShots else { return }
        if next.place.isEmpty { next.place = shot.place; if let panel { next.panel = panel } }
        next.shots.append(shot)
        draft = next
    }
    /// The open draft, or a new one about the page Kel came from.
    func begin() {
        guard draft == nil else { return }
        var new = FeedbackDraft()
        if let origin { new.place = origin.place; if let panel = origin.panel { new.panel = panel } }
        draft = new
    }
    /// Spoken words, after what's written.
    func append(_ words: String) {
        begin()
        let text = draft?.text.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        draft?.text = text.isEmpty ? words : text + "\n" + words
    }
    func finish() {
        draft = nil
        isCollecting = false
    }
}

/// Copies of the pictures sent from this iPhone: Engage web takes those on its own items out of the store.
enum FeedbackPictures {
    private static var folder: URL { URL.applicationSupportDirectory.appending(path: "feedback-pictures", directoryHint: .isDirectory) }
    private static func file(_ id: String) -> URL { folder.appending(path: id.filter { $0.isLetter || $0.isNumber || $0 == "-" } + ".jpg") }

    static func keep(_ shots: [FeedbackShot]) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for shot in shots { try? shot.jpeg.write(to: file(shot.id), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) }
    }
    static func image(_ id: String, in copy: StoreCopy) -> UIImage? {
        if let image = UIImage(contentsOfFile: file(id).path()) { return image }
        guard case .string(let text)? = copy.docs["feedback_pictures/" + id]?.data?.object?["data"], let data = Data(base64Encoded: text) else { return nil }
        return UIImage(data: data)
    }
}

extension StoreCopy.Save {
    static func feedbackAdd(_ draft: FeedbackDraft) -> Self {
        let words = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return .change(.init(kind: "feedback_add", data: .object([
            "kind": .string(draft.kind.rawValue), "text": .string(words), "panel": .string(draft.panel), "screen": .string(draft.place),
            "app": .string(draft.isAboutPhone ? "ios" : "web"),
            "pictures": .array(draft.shots.map { .object(["id": .string($0.id), "data": .string($0.jpeg.base64EncodedString()), "place": .string($0.place)]) }),
        ]), newID: StoreCopy.newID("fb"), canWait: true, label: "Feedback: \(words.isEmpty ? "marked-up screen" : words)"))
    }
    static func feedbackEdit(_ id: String, kind: FeedbackDraft.Kind, text: String, was: String) -> Self {
        .change(.init(kind: "feedback_edit", id: id, data: .object(["kind": .string(kind.rawValue), "text": .string(text), "was": .string(was)])))
    }
    static func feedbackAnswer(_ id: String, _ text: String) -> Self { .change(.init(kind: "feedback_answer", id: id, data: .object(["text": .string(text)]))) }
    static func feedbackResult(_ id: String, works: Bool, text: String = "") -> Self {
        .change(.init(kind: "feedback_result", id: id, data: .object(["works": .bool(works), "text": .string(text)])))
    }
    static func feedbackApprove(_ id: String) -> Self { .change(.init(kind: "feedback_approve", id: id)) }
    static func feedbackWithdraw(_ id: String) -> Self { .change(.init(kind: "feedback_withdraw", id: id)) }
    static func feedbackPick(_ id: String) -> Self { .change(.init(kind: "feedback_pick", id: id)) }
    static func feedbackSkip(_ id: String) -> Self { .change(.init(kind: "feedback_skip", id: id)) }
}

/// What `KEPhone.feedback` returns (derive-feedback.js).
struct FeedbackLists: Decodable, Equatable {
    struct Item: Decodable, Equatable, Identifiable, Hashable {
        let id: String, kind: String, step: Bool, ios: Bool, text: String, place: String, panel: String, status: String, label: String
        let version: String?, created: String?, note: String?, question: String?, answer: String?, broken: String?
        let can_edit: Bool
        /// Pictures from a phone, still in the store or already moved; `web_pictures` counts those in Engage web.
        let pictures: [String], moved: [String], web_pictures: Int
    }
    let read_only: Bool
    let needs_you: [Item], queued: [Item], suggested: [Item], done: [Item]
    var all: [Item] { needs_you + queued + suggested + done }
}
