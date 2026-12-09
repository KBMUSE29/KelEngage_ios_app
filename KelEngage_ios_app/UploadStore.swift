import Foundation
import Observation

/// Tracks Kel Engage settings and which runs have been uploaded.
@Observable
final class UploadStore {
    var serverURL: String {
        didSet { UserDefaults.standard.set(serverURL, forKey: Keys.serverURL) }
    }
    var token: String {
        didSet { KeychainStore.set(token, for: Keys.token) }
    }

    private(set) var uploadedIDs: Set<UUID>
    private(set) var inFlight: Set<UUID> = []
    private(set) var isSyncing = false
    var lastError: String?

    private enum Keys {
        static let serverURL = "kelEngageServerURL"
        static let token = "kelEngageToken"
        static let uploadedIDs = "uploadedRunIDs"
    }

    init() {
        serverURL = UserDefaults.standard.string(forKey: Keys.serverURL) ?? ""
        token = KeychainStore.string(for: Keys.token) ?? ""
        let stored = UserDefaults.standard.stringArray(forKey: Keys.uploadedIDs) ?? []
        uploadedIDs = Set(stored.compactMap(UUID.init(uuidString:)))
    }

    /// The server URL with pasted whitespace removed and `https://` added when no scheme was typed.
    private var normalizedURL: URL? {
        var text = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.contains("://") { text = "https://" + text }
        guard let url = URL(string: text), url.scheme == "https", url.host() != nil else { return nil }
        return url
    }

    /// The key as the Companion expects it. Accepts what people usually paste: the bare key, "Bearer <key>"
    /// from the Shortcut, or the whole connector URL ".../mcp/<key>" (whose key may be percent-encoded).
    private var trimmedToken: String {
        var key = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if key.lowercased().hasPrefix("bearer ") {
            key = String(key.dropFirst("bearer ".count)).trimmingCharacters(in: .whitespaces)
        }
        if let range = key.range(of: "/mcp/") {
            key = String(key[range.upperBound...])
        }
        return key.removingPercentEncoding ?? key
    }

    /// Why uploads can't run yet, or nil when they can.
    var configurationProblem: String? {
        if serverURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Enter the Companion URL." }
        if normalizedURL == nil { return "The URL must be an https:// address." }
        if trimmedToken.isEmpty { return "Enter the Companion key." }
        // The Companion refuses any key shorter than 24 characters, so a shorter one can't be right.
        if trimmedToken.count < 24 { return "The key looks too short (24+ characters)." }
        return nil
    }

    /// Length of the key that will actually be sent, to compare against the real key.
    var keyCharacterCount: Int { trimmedToken.count }

    /// A client, if both a valid https URL and a token are configured.
    private var client: KelEngageClient? {
        guard let url = normalizedURL, !trimmedToken.isEmpty else { return nil }
        return KelEngageClient(baseURL: url, token: trimmedToken)
    }

    var isConfigured: Bool { client != nil }

    func isUploaded(_ run: Run) -> Bool { uploadedIDs.contains(run.id) }
    func isUploading(_ run: Run) -> Bool { inFlight.contains(run.id) }

    /// Uploads one run with its route and heart rate samples. Returns true on success.
    @discardableResult
    func upload(_ run: Run, healthStore: HealthStore) async -> Bool {
        guard let client else {
            lastError = (configurationProblem ?? "Uploads aren't set up.") + " Tap the gear on the Runs screen."
            return false
        }
        guard !inFlight.contains(run.id) else { return false }
        inFlight.insert(run.id)
        defer { inFlight.remove(run.id) }

        do {
            let detailed = try await healthStore.loadDetails(for: run)
            try await client.upload(detailed)
            uploadedIDs.insert(run.id)
            UserDefaults.standard.set(uploadedIDs.map(\.uuidString), forKey: Keys.uploadedIDs)
            return true
        } catch let error as URLError where error.code == .cannotFindHost || error.code == .dnsLookupFailed {
            lastError = "Couldn't find \(client.baseURL.host() ?? serverURL). Check the URL in Settings, or try another network."
            return false
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    /// Uploads every run that hasn't been uploaded yet, oldest first. Stops at the first failure.
    func syncNew(_ runs: [Run], healthStore: HealthStore) async {
        guard !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }
        for run in runs.reversed() where !isUploaded(run) {
            guard await upload(run, healthStore: healthStore) else { return }
        }
    }
}
