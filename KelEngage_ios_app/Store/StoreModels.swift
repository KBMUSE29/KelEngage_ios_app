import Foundation

/// Any JSON value. The store's documents are Kel's data as the web app writes them; the phone keeps them as they are
/// and hands them to the rules (Rules.swift), so nothing is lost or reshaped on the way.
enum JSONValue: Codable, Equatable, Sendable {
    case null, bool(Bool), number(Double), string(String), array([JSONValue]), object([String: JSONValue])

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([JSONValue].self) { self = .array(a) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let b): try c.encode(b)
        case .number(let n): try c.encode(n)
        case .string(let s): try c.encode(s)
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }

    var object: [String: JSONValue]? { if case .object(let o) = self { o } else { nil } }
}

/// One document as the store gives it (`GET /api/store/changes`, IPHONE_PLAN §9.2): its place, its version, and its
/// data, or `deleted` for an old briefing the store has dropped.
struct StoreDoc: Codable, Equatable, Sendable {
    let path: String
    let version: Int
    var data: JSONValue?
    var deleted: Bool?

    var collection: String { String(path.prefix { $0 != "/" }) }
    var id: String { path.firstIndex(of: "/").map { String(path[path.index(after: $0)...]) } ?? path }
}

/// A page of `GET /api/store/changes?since=`: ask again from `seq` while `more` is true.
struct StoreChanges: Decodable, Sendable {
    let docs: [StoreDoc]
    let seq: Int
    var more: Bool?
}

extension CompanionAPI {
    enum StoreError: LocalizedError, Equatable {
        /// 401 or 403: this phone may not read the store (Full data is off, or the phone was revoked).
        case notAllowed
        /// 409 reload: the store was restored; everything must be read again.
        case reload
        /// 409 conflict: a document changed since the phone read it.
        case conflict
        /// 409 newer schema: Kel Engage's data is newer than this build's rules.
        case newerSchema

        var errorDescription: String? {
            switch self {
            case .notAllowed: "This iPhone can't open Kel Engage's lists yet. In Kel Engage on claude.ai, open Settings › App and allow this iPhone."
            case .reload: "Kel Engage's store was restored. Loading everything again."
            case .conflict: "That changed somewhere else first. Here's the latest; try again if it still applies."
            case .newerSchema: "Kel Engage's data is newer than this app. Update Engage iOS from TestFlight to save again."
            }
        }
    }

    /// GET /api/store/changes?since=: documents changed after `since`, each once in its latest state. Soul only reaches a
    /// phone with the Soul switch on.
    func storeChanges(since: Int) async throws -> StoreChanges {
        let data: Data
        do {
            data = try await send("api/store/changes", method: "GET", query: [URLQueryItem(name: "since", value: String(since))])
        } catch APIError.unauthorized {
            throw StoreError.notAllowed
        } catch APIError.rejected(let status, _) where status == 403 {
            throw StoreError.notAllowed
        } catch APIError.rejected(let status, let body) where status == 409 && body.contains("reload") {
            throw StoreError.reload
        }
        do {
            return try JSONDecoder().decode(StoreChanges.self, from: data)
        } catch {
            throw APIError.temporary("Couldn't read Kel Engage's lists.")
        }
    }

    /// POST /api/store/commit: all the ops or none (IPHONE_PLAN §9.2). A repeat with the same cid and ops answers as the
    /// first did, so a retry after a lost answer is safe. Only after the switch (S-4); see StoreCopy.save.
    func storeCommit(cid: String, schema: Int, ops: [JSONValue]) async throws -> StoreCommitReply {
        let body: [String: Any] = ["cid": cid, "schema": schema, "ops": try JSONSerialization.jsonObject(with: JSONEncoder().encode(ops))]
        let data: Data
        do {
            data = try await send("api/store/commit", method: "POST", json: body)
        } catch APIError.unauthorized {
            throw StoreError.notAllowed
        } catch APIError.rejected(let status, _) where status == 403 {
            throw StoreError.notAllowed
        } catch APIError.rejected(let status, let body) where status == 409 {
            if body.contains("newer schema") { throw StoreError.newerSchema }
            if body.contains("reload") { throw StoreError.reload }
            throw StoreError.conflict
        }
        do {
            return try JSONDecoder().decode(StoreCommitReply.self, from: data)
        } catch {
            throw APIError.temporary("The save went through, but its answer couldn't be read.")
        }
    }
}

/// The store's answer to a commit: each document's new version, and the store's place after it.
struct StoreCommitReply: Decodable, Sendable {
    struct Result: Decodable, Sendable { let path: String; let version: Int }
    let results: [Result]
    let seq: Int
}
