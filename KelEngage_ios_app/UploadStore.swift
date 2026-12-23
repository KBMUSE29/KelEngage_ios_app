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

    /// Upload new runs automatically when HealthKit reports a new workout (on by default).
    var autoUpload: Bool {
        didSet { UserDefaults.standard.set(autoUpload, forKey: Keys.autoUpload) }
    }
    /// When an automatic upload last sent at least one run.
    private(set) var lastAutoUpload: Date? {
        didSet { UserDefaults.standard.set(lastAutoUpload, forKey: Keys.lastAutoUpload) }
    }

    private(set) var uploadedIDs: Set<UUID>
    /// Runs sent before their GPS route was in HealthKit; re-sent (the server replaces by id) when it arrives.
    private var uploadedWithoutRoute: Set<UUID>
    private(set) var inFlight: Set<UUID> = []
    private(set) var isSyncing = false
    var lastError: String?

    private enum Keys {
        static let serverURL = "kelEngageServerURL"
        static let token = "kelEngageToken"
        static let uploadedIDs = "uploadedRunIDs"
        static let autoUpload = "autoUploadRuns"
        static let lastAutoUpload = "lastAutoUpload"
        static let uploadedWithoutRoute = "uploadedWithoutRoute"
    }

    /// Only recent runs are sent automatically; older ones still go with Sync New.
    private static let autoUploadWindow: TimeInterval = 7 * 24 * 3600

    init() {
        serverURL = UserDefaults.standard.string(forKey: Keys.serverURL) ?? ""
        token = KeychainStore.string(for: Keys.token) ?? ""
        autoUpload = UserDefaults.standard.object(forKey: Keys.autoUpload) as? Bool ?? true
        lastAutoUpload = UserDefaults.standard.object(forKey: Keys.lastAutoUpload) as? Date
        let stored = UserDefaults.standard.stringArray(forKey: Keys.uploadedIDs) ?? []
        uploadedIDs = Set(stored.compactMap(UUID.init(uuidString:)))
        let noRoute = UserDefaults.standard.stringArray(forKey: Keys.uploadedWithoutRoute) ?? []
        uploadedWithoutRoute = Set(noRoute.compactMap(UUID.init(uuidString:)))
    }

    /// The server URL with pasted whitespace removed and `https://` added when no scheme was typed.
    private var normalizedURL: URL? {
        var text = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.contains("://") { text = "https://" + text }
        guard let url = URL(string: text), url.host() != nil else { return nil }
        #if DEBUG
        // A Companion running on this Mac (wrangler dev) for tests with made-up data; never in a TestFlight build.
        if url.scheme == "http", ["127.0.0.1", "localhost"].contains(url.host()) { return url }
        #endif
        guard url.scheme == "https" else { return nil }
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

    /// The lists, inbox, food and calendar routes, with the same address and key as the runs. nil until both are set.
    var companion: CompanionAPI? {
        guard let url = normalizedURL, !trimmedToken.isEmpty else { return nil }
        return CompanionAPI(baseURL: url, token: trimmedToken, from: "iphone")
    }

    var isConfigured: Bool { client != nil }

    /// True when the saved key is this phone's own device token (from pairing) rather than the master key.
    var usesDeviceToken: Bool { trimmedToken.hasPrefix("kew_") }

    /// Pairs this phone with a 6-digit code from the work page and replaces the saved key with the device token.
    /// Returns nil on success, or what went wrong.
    func pair(code: String) async -> String? {
        guard let url = normalizedURL else { return "Enter the Companion URL first." }
        let digits = code.filter(\.isNumber)
        guard digits.count == 6 else { return "Enter the 6-digit code from the work page." }
        do {
            token = try await KelEngageClient.claimPairing(baseURL: url, code: digits, name: "Kel's iPhone (Kel Engage)")
            return nil
        } catch {
            return error.localizedDescription
        }
    }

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
            let zones = HeartRateZones.current
            let map = await RunMapSnapshot.dataURI(route: detailed.route, samples: detailed.heartRateSamples, zones: zones)
            try await client.upload(detailed, mapImage: map, zones: zones)
            uploadedIDs.insert(run.id)
            UserDefaults.standard.set(uploadedIDs.map(\.uuidString), forKey: Keys.uploadedIDs)
            if detailed.route.isEmpty { uploadedWithoutRoute.insert(run.id) } else { uploadedWithoutRoute.remove(run.id) }
            UserDefaults.standard.set(uploadedWithoutRoute.map(\.uuidString), forKey: Keys.uploadedWithoutRoute)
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
        await send(runs.filter { !isUploaded($0) }, healthStore: healthStore)
    }

    /// Uploads the given runs oldest first, stopping at the first failure. Returns how many were sent.
    @discardableResult
    private func send(_ runs: [Run], healthStore: HealthStore) async -> Int {
        guard !isSyncing else { return 0 }
        isSyncing = true
        defer { isSyncing = false }
        var sent = 0
        for run in runs.sorted(by: { $0.start < $1.start }) {
            guard await upload(run, healthStore: healthStore) else { break }
            sent += 1
        }
        return sent
    }

    /// Called when HealthKit reports a workout change (including in the background after a Watch run syncs):
    /// reloads the run list and uploads recent runs that haven't been sent yet.
    func autoSync(healthStore: HealthStore) async {
        guard autoUpload, isConfigured else { return }
        try? await healthStore.loadRuns()
        let cutoff = Date.now.addingTimeInterval(-Self.autoUploadWindow)
        // New runs, plus recent ones sent before their route was saved (a treadmill run simply never gets one).
        let pending = healthStore.runs.filter { $0.end >= cutoff && (!isUploaded($0) || uploadedWithoutRoute.contains($0.id)) }
        guard !pending.isEmpty else { return }
        if await send(pending, healthStore: healthStore) > 0 { lastAutoUpload = .now }
    }
}
