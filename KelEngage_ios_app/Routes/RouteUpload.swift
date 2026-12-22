import Foundation

/// Sends saved routes to the Companion, so Kel Engage lists them on Trends (contract 4.7). Read there only.
struct RouteUpload: Encodable {
    let id: String
    let name: String
    let distance: Double
    let mode: String
    let points: [[Double]]
    let created: Date
    let updated: Date

    init(_ route: SavedRoute, updated: Date = .now) {
        id = route.id.uuidString.lowercased()
        name = String(route.name.prefix(80)).isEmpty ? "Route" : String(route.name.prefix(80))
        distance = (route.distance * 10).rounded() / 10
        mode = route.mode.rawValue
        // ~1 m is plenty for a route outline, and keeps the upload small.
        points = route.points.prefix(20_000).map { [($0.lat * 1e5).rounded() / 1e5, ($0.lon * 1e5).rounded() / 1e5] }
        created = route.created
        self.updated = max(updated, route.created)
    }

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()
}

extension RouteStore {
    /// Sends what changed. Stops at the first network problem and tries again next time.
    func sync(with api: CompanionAPI) async {
        sendAllOnce()
        for id in toDelete {
            do { _ = try await api.send("api/routes/\(id.uuidString.lowercased())", method: "DELETE") } catch CompanionAPI.APIError.rejected { } catch { return }
            markSynced(deleted: id)
        }
        for id in toSend {
            guard let route = routes.first(where: { $0.id == id }), route.points.count >= 2 else { markSynced(sent: id); continue }
            do {
                let data = try RouteUpload.encoder.encode(RouteUpload(route))
                guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                _ = try await api.send("api/routes", method: "POST", json: json)
            } catch CompanionAPI.APIError.rejected {
                // Refused (too big, or a Companion without routes): not retried until it changes again.
            } catch {
                return
            }
            markSynced(sent: id)
        }
    }
}
