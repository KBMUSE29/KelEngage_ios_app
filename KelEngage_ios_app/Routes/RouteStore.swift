import Foundation
import Observation

/// A planned running route. Kept only on this iPhone in Phase 1 (IPHONE_PLAN §3.6).
struct SavedRoute: Codable, Identifiable, Hashable {
    enum Mode: String, Codable { case freehand, snapped, imported }

    var id = UUID()
    var name: String
    var created = Date()
    var mode: Mode
    var points: [GeoPoint]
    /// Meters.
    var distance: Double

    init(name: String, mode: Mode, points: [GeoPoint]) {
        self.name = name
        self.mode = mode
        self.points = points
        distance = RouteGeometry.length(points)
    }
}

/// Saved routes, as JSON in Application Support (`routes.json`).
@Observable final class RouteStore {
    private(set) var routes: [SavedRoute] = []
    var lastError: String?
    /// Called after every change, so the app can send it to the Companion (`RouteUpload`).
    @ObservationIgnored var onChange: (() -> Void)?
    /// Routes to send, and ids to delete, on the Companion (contract 4.7). Kept until it has them.
    @ObservationIgnored private(set) var toSend: Set<UUID> { get { Self.ids("routesToSend") } set { Self.setIDs(newValue, "routesToSend") } }
    @ObservationIgnored private(set) var toDelete: Set<UUID> { get { Self.ids("routesToDelete") } set { Self.setIDs(newValue, "routesToDelete") } }

    private let url: URL

    init(fileName: String = "routes.json") {
        let dir = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? FileManager.default.temporaryDirectory
        url = dir.appendingPathComponent(fileName)
        load()
    }

    func load() {
        guard let data = try? Data(contentsOf: url) else { return }
        do {
            routes = try JSONDecoder.routes.decode([SavedRoute].self, from: data)
        } catch {
            lastError = "Couldn't read saved routes: \(error.localizedDescription)"
        }
    }

    /// The saved routes' file as it is, for an export; nil when none was ever saved.
    static func exported() -> Data? { try? Data(contentsOf: URL.applicationSupportDirectory.appending(path: "routes.json")) }

    func save(_ route: SavedRoute) {
        if let i = routes.firstIndex(where: { $0.id == route.id }) { routes[i] = route } else { routes.insert(route, at: 0) }
        write()
        changed(route.id)
    }

    func rename(_ id: SavedRoute.ID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let i = routes.firstIndex(where: { $0.id == id }) else { return }
        routes[i].name = String(trimmed.prefix(80))
        write()
        changed(id)
    }

    func delete(_ id: SavedRoute.ID) {
        routes.removeAll { $0.id == id }
        write()
        toSend.remove(id)
        toDelete.insert(id)
        onChange?()
    }

    private func changed(_ id: UUID) {
        toSend.insert(id)
        toDelete.remove(id)
        onChange?()
    }

    /// The Companion has this one (sent or deleted).
    func markSynced(sent id: UUID) { toSend.remove(id) }
    func markSynced(deleted id: UUID) { toDelete.remove(id) }

    /// Routes saved before they were sent anywhere go once, the first time the app can send.
    func sendAllOnce() {
        guard !UserDefaults.standard.bool(forKey: "routesSentAll") else { return }
        UserDefaults.standard.set(true, forKey: "routesSentAll")
        toSend.formUnion(routes.map(\.id))
    }

    private static func ids(_ key: String) -> Set<UUID> { Set((UserDefaults.standard.stringArray(forKey: key) ?? []).compactMap(UUID.init(uuidString:))) }
    private static func setIDs(_ ids: Set<UUID>, _ key: String) { UserDefaults.standard.set(ids.map(\.uuidString), forKey: key) }

    /// A route from a GPX file (Strava, Garmin, AllTrails, or one exported here).
    @discardableResult
    func importGPX(_ data: Data, fallbackName: String) -> SavedRoute? {
        guard let parsed = GPX.parse(data) else {
            lastError = "That file has no route or track points."
            return nil
        }
        // About one point every 5 m, like a drawn route; keeps long tracks small.
        let pts = RouteGeometry.thinned(parsed.points, spacing: 5)
        let route = SavedRoute(name: parsed.name ?? fallbackName, mode: .imported, points: pts)
        save(route)
        return route
    }

    private func write() {
        do {
            let data = try JSONEncoder.routes.encode(routes)
            try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            lastError = "Couldn't save routes: \(error.localizedDescription)"
        }
    }
}

extension JSONEncoder {
    static var routes: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }
}

extension JSONDecoder {
    static var routes: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}

/// Distances in miles, like the rest of the app.
enum RouteFormat {
    static func miles(_ meters: Double) -> String {
        (meters / 1609.344).formatted(.number.precision(.fractionLength(2))) + " mi"
    }

    static func shortDistance(_ meters: Double) -> String {
        meters < 160 ? "\(Int((meters / 10).rounded() * 10)) m" : miles(meters)
    }

    /// Minutes per mile, "8:42 /mi".
    static func pace(seconds: TimeInterval, meters: Double) -> String {
        guard meters > 50, seconds > 0 else { return "—:— /mi" }
        let perMile = seconds / (meters / 1609.344)
        guard perMile < 60 * 60 else { return "—:— /mi" }
        let m = Int(perMile) / 60, s = Int(perMile) % 60
        return String(format: "%d:%02d /mi", m, s)
    }

    static func clock(_ seconds: TimeInterval) -> String {
        let t = Int(seconds), h = t / 3600, m = (t % 3600) / 60, s = t % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}
