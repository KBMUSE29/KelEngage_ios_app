import Foundation
import Testing
@testable import KelEngage_ios_app

/// Google sign-in and journal writing against a pretend Google. Made-up words, ids and keys only.
@Suite(.serialized) struct JournalTests {
    private final class Google {
        var asked: [URLRequest] = [], answers: [(String, Int, String)] = []
        func on(_ part: String, _ body: String) { answers.append((part, 200, body)) }
        func http(_ r: URLRequest) async throws -> (Data, HTTPURLResponse) {
            asked.append(r)
            guard let hit = answers.first(where: { r.url!.absoluteString.contains($0.0) }) else { throw URLError(.notConnectedToInternet) }
            return (Data(hit.2.utf8), HTTPURLResponse(url: r.url!, statusCode: hit.1, httpVersion: nil, headerFields: nil)!)
        }
        func sent(_ part: String) -> [String] { asked.filter { $0.url!.absoluteString.contains(part) }.map { String(decoding: $0.httpBody ?? Data(), as: UTF8.self) } }
    }
    private static let id = "123456-madeup.apps.googleusercontent.com"
    private static let tokens = #"{"access_token":"made-up-access","expires_in":3600,"refresh_token":"made-up-refresh","scope":"https://www.googleapis.com/auth/drive"}"#

    private func signedIn(_ google: Google) async throws -> GoogleAccount {
        google.on("/token", Self.tokens)
        let account = GoogleAccount(http: google.http, account: "test-" + UUID().uuidString, clientID: Self.id)
        let attempt = try #require(GoogleAccount.Attempt(clientID: Self.id))
        try await account.finish(attempt, callback: URL(string: "\(attempt.redirect)?state=\(attempt.state)&code=made-up")!)
        return account
    }
    private func plan(file: String? = nil) throws -> JournalWriter.Plan {
        try JSONDecoder().decode(JournalWriter.Plan.self, from: JSONEncoder().encode(
            JSONValue.object(["folder": .string("folder1"), "title": .string("Journal 2026-12-25"), "file_id": file.map(JSONValue.string) ?? .null,
                              "first": .string("8:15 PM\nA made-up day."), "next": .string("\n\n8:15 PM\nA made-up day."), "crisis": .bool(false),
                              "safety": .object(["title": .string("t"), "lines": .array([]), "links": .array([])])])))
    }

    @Test func signInUsesPKCEAndRefusesAnAnswerToAnotherAttempt() async throws {
        #expect(GoogleAccount.Attempt(clientID: "not-a-client") == nil)
        let a = try #require(GoogleAccount.Attempt(clientID: " \(Self.id)\n"))
        #expect(a.redirect == "com.googleusercontent.apps.123456-madeup:/oauth2redirect")
        #expect(a.url.absoluteString.contains("code_challenge_method=S256") && !a.url.absoluteString.contains(a.verifier))
        #expect(throws: GoogleAccount.Problem.answer("state")) { try a.code(from: URL(string: "\(a.redirect)?state=other&code=x")!) }
        #expect(throws: GoogleAccount.Problem.notAllowed) { try a.code(from: URL(string: "\(a.redirect)?state=\(a.state)&error=access_denied")!) }
        let google = Google(), account = try await signedIn(google)
        #expect(account.isSignedIn)
        #expect(google.sent("/token").first?.contains("code_verifier=") == true)
        google.on("/revoke", "{}")
        #expect(await account.signOut())
        #expect(!account.isSignedIn)
    }
    @Test func leavingDriveUntickedDoesNotSignIn() async throws {
        let google = Google(); google.on("/token", #"{"access_token":"a","expires_in":3600,"refresh_token":"r","scope":"openid"}"#)
        let account = GoogleAccount(http: google.http, account: "test-" + UUID().uuidString, clientID: Self.id), a = try #require(GoogleAccount.Attempt(clientID: Self.id))
        await #expect(throws: GoogleAccount.Problem.notAllowed) { try await account.finish(a, callback: URL(string: "\(a.redirect)?state=\(a.state)&code=x")!) }
        #expect(!account.isSignedIn)
    }
    @Test func theFirstEntryOfADayMakesItsDocInTheFolder() async throws {
        let google = Google(), account = try await signedIn(google)
        google.on("/upload/", #"{"id":"new1"}"#); google.on("/drive/v3/files?", #"{"files":[]}"#)
        #expect(try await JournalWriter(account: account).write(plan(), again: false) == "new1")
        let body = try #require(google.sent("/upload/").first)
        #expect(body.contains("folder1") && body.contains("8:15 PM\nA made-up day.\r\n--"))
        #expect(await account.signOut() == false)
    }
    @Test func laterEntriesAreAddedToTheEndAndATrashedDocIsNotUsed() async throws {
        let google = Google(), account = try await signedIn(google)
        google.on("/files/old?", #"{"id":"old","trashed":true}"#); google.on("/files/day?", #"{"id":"day","trashed":false}"#)
        google.on("/drive/v3/files?", #"{"files":[{"id":"found"}]}"#); google.on(":batchUpdate", "{}")
        let writer = JournalWriter(account: account)
        #expect(try await writer.write(plan(file: "day"), again: false) == "day")
        #expect(try await writer.write(plan(file: "old"), again: false) == "found")
        #expect(google.sent("day:batchUpdate").first?.contains("endOfSegmentLocation") == true)
        _ = await account.signOut()
    }
    @Test func aSecondTryNeverAddsTheEntryTwice() async throws {
        let google = Google(), account = try await signedIn(google)
        google.on("/export", "\u{FEFF}8:15 PM\r\nA made-up day.\r\n"); google.on("/files/day?", #"{"id":"day"}"#)
        #expect(try await JournalWriter(account: account).write(plan(file: "day"), again: true) == "day")
        #expect(google.sent(":batchUpdate").isEmpty)
        _ = await account.signOut()
    }
    @Test func theDraftStaysUntilItIsCleared() throws {
        let file = URL.temporaryDirectory.appending(path: UUID().uuidString + ".json"), writer = JournalWriter(account: .shared, file: file)
        let draft = JournalWriter.Draft(text: "A made-up day.", date: "2026-12-25", time: "8:15 PM", fileID: "day")
        try writer.keep(draft)
        #expect(try writer.draft() == draft)
        try writer.keep(.init())
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }
    @Test func theWebsRulesWriteTheEntryAndTheListAndCatchDanger() throws {
        func ask(_ text: String, _ docs: [String: StoreDoc] = [:]) throws -> JournalWriter.Plan {
            let arg = String(decoding: try JSONEncoder().encode(["text": text, "date": "2026-12-25", "time": "8:15 PM"]), as: UTF8.self)
            return try Rules.shared.derive("journal", state: StoreCopy.state(from: docs), revision: Int.random(in: 1_000_000...9_000_000), today: "2026-12-25", arg: arg, as: JournalWriter.Plan.self)
        }
        let plain = try ask("A made-up day.")
        #expect(plain.title == "Journal 2026-12-25" && plain.first == "8:15 PM\nA made-up day." && !plain.crisis && plain.file_id == nil && !plain.safety.links.isEmpty)
        #expect(try ask("I want to die").crisis)
        let made = try StoreCopy.plan(.journalIndex(date: "2026-12-25", text: "A made-up day.\nMore.", fileID: "day1"), state: StoreCopy.state(from: [:]), revision: Int.random(in: 1_000_000...9_000_000), today: "2026-12-25", now: .now)
        let data = try #require(made.ops.first?.object?["data"]?.object)
        #expect(data["first_line"] == .string("A made-up day.") && data["drive_file_id"] == .string("day1"))
    }
}
