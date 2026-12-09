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
