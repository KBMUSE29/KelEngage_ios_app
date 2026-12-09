import Foundation

/// Minimal client for the Kel Engage runs API.
///
/// Contract: `POST {baseURL}/api/runs` with `Authorization: Bearer <token>` and a JSON `Run` body
/// (ISO 8601 dates). The server upserts by `id`, so re-uploading the same run is safe.
struct KelEngageClient {
    let baseURL: URL
    let token: String

    enum UploadError: LocalizedError {
        case invalidResponse
        case server(status: Int, message: String)

        var errorDescription: String? {
            switch self {
            case .invalidResponse:
                "The server returned an invalid response."
            case .server(let status, let message):
                message.isEmpty ? "Server error \(status)." : "Server error \(status): \(message)"
            }
        }
    }

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()

    /// Trades a 6-digit pairing code (from the work page's **Pair a watch**) for this device's own token.
    /// `POST {baseURL}/api/pair/claim {code, name}` → `{token, device_id, name}`; the code is the only auth.
    static func claimPairing(baseURL: URL, code: String, name: String) async throws -> String {
        struct Claim: Encodable { let code: String; let name: String }
        struct Paired: Decodable { let token: String }

        var request = URLRequest(url: baseURL.appending(path: "api/pair/claim"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(Claim(code: code, name: name))

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw UploadError.invalidResponse }
        switch http.statusCode {
        case 201:
            return try JSONDecoder().decode(Paired.self, from: data).token
        case 401:
            // A Companion with pairing answers "wrong code"; one without it treats the route as keyed ("wrong key").
            throw String(decoding: data, as: UTF8.self).contains("wrong code") ? PairingError.wrongCode : PairingError.notSupported
        case 404:
            throw PairingError.notSupported
        default:
            throw UploadError.server(status: http.statusCode, message: String(decoding: data.prefix(300), as: UTF8.self))
        }
    }

    enum PairingError: LocalizedError {
        case wrongCode, notSupported

        var errorDescription: String? {
            switch self {
            case .wrongCode: "That code is wrong or has expired (codes last 5 minutes). Make a new one on the work page."
            case .notSupported: "This Companion doesn't support pairing yet. Use the Companion key for now."
            }
        }
    }

    func upload(_ run: Run) async throws {
        var request = URLRequest(url: baseURL.appending(path: "api/runs"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.httpBody = try Self.encoder.encode(run)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw UploadError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            let message = String(decoding: data.prefix(300), as: UTF8.self)
            throw UploadError.server(status: http.statusCode, message: message)
        }
    }
}
