import Foundation

/// The Kel Engage Companion routes the watch and the iPhone use (KelEngage docs/apps/DESIGN.md › Contracts), with the
/// device's own token.
struct CompanionAPI {
    let baseURL: URL
    let token: String?
    /// Sent with Health changes so Kel Engage can say where they came from. nil on the watch.
    var from: String? = nil

    enum APIError: LocalizedError, Equatable {
        /// 401: the token was revoked or never valid; the watch goes back to pairing.
        case unauthorized
        case wrongCode
        case pairingNotSupported
        /// 4xx other than 401/408/429: the change itself is refused, retrying won't help.
        case rejected(Int, String)
        /// Network, 408, 429 or 5xx: worth retrying later.
        case temporary(String)

        var errorDescription: String? {
            switch self {
            case .unauthorized:
                #if os(watchOS)
                "This watch isn't paired any more. Pair it again."
                #else
                "Kel Engage didn't accept this iPhone's key. Pair it again in Settings."
                #endif
            case .wrongCode: "Wrong or expired code. Make a new one on the work page."
            case .pairingNotSupported: "This Companion doesn't support pairing yet."
            case .rejected(let status, let message): "Refused (\(status)) \(message)"
            case .temporary(let message): message
            }
        }
    }

    nonisolated static let production = URL(string: "https://kel-engage-companion.kellin-bershinsky.workers.dev")!
    nonisolated static let staging = URL(string: "https://kel-engage-companion-staging.kellin-bershinsky.workers.dev")!

    // MARK: - Routes

    /// POST /api/pair/claim {code, name} → {token, device_id, name}. The code is the only auth.
    func claim(code: String, name: String) async throws -> String {
        struct Paired: Decodable { let token: String }
        let data = try await send("api/pair/claim", method: "POST", json: ["code": code, "name": name], authorized: false) { status, body in
            if status == 401 { throw body.contains("wrong code") ? APIError.wrongCode : APIError.pairingNotSupported }
            if status == 404 { throw APIError.pairingNotSupported }
        }
        return try JSONDecoder().decode(Paired.self, from: data).token
    }

    /// `today` (the device's day) asks for lists made from the shared store now, which needs Full data; otherwise, or
    /// from an older Companion, they are the copy Engage web last sent.
    func state(today: String? = nil) async throws -> StateResponse {
        let data = try await send("api/state", method: "GET", query: today.map { [URLQueryItem(name: "today", value: $0)] } ?? [])
        do {
            return try JSONDecoder().decode(StateResponse.self, from: data)
        } catch {
            throw APIError.temporary("Couldn't read the Kel Engage lists.")
        }
    }

    /// POST /api/inbox. A repeat with the same cid answers with the first change (200), so retries are safe.
    /// `liveToday` (the device's day) asks for it to be saved to the shared store at once; `applied` says it was.
    func post(_ change: Change, cid: String, liveToday: String? = nil) async throws -> InboxItem {
        var body = change.body(cid: cid, from: from)
        if let liveToday { body["live"] = true; body["today"] = liveToday }
        let data = try await send("api/inbox", method: "POST", json: body)
        return try JSONDecoder().decode(InboxItem.self, from: data)
    }

    func cancel(inboxID: String) async throws {
        _ = try await send("api/inbox/\(inboxID)", method: "DELETE")
    }

    // MARK: - Transport

    func send(
        _ path: String, method: String, query: [URLQueryItem] = [], json: [String: Any]? = nil, authorized: Bool = true,
        timeout: TimeInterval = 20,
        special: (Int, String) throws -> Void = { _, _ in }
    ) async throws -> Data {
        var url = baseURL.appending(path: path)
        if !query.isEmpty { url.append(queryItems: query) }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let json {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            // Sorted, so a repeat is the same text as the first: the store compares them to know a resend.
            request.httpBody = try JSONSerialization.data(withJSONObject: json, options: .sortedKeys)
        }
        if authorized, let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }

        let data: Data, response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw APIError.temporary("Offline or the Companion can't be reached.")
        }
        guard let http = response as? HTTPURLResponse else { throw APIError.temporary("No answer from the Companion.") }
        let body = String(decoding: data.prefix(200), as: UTF8.self)
        try special(http.statusCode, body)
        switch http.statusCode {
        case 200..<300: return data
        case 401: throw APIError.unauthorized
        case 408, 429, 500...: throw APIError.temporary("The Companion is busy (\(http.statusCode)). Trying again later.")
        default: throw APIError.rejected(http.statusCode, body)
        }
    }
}
