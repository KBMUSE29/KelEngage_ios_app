import AuthenticationServices
import CryptoKit
import Observation
import SwiftUI

/// Kel's own Google sign-in, used to save journal entries to Drive (KelEngage IPHONE_PLAN D-8, option C)
/// and to read the Audible Lessons doc when a month's lessons are planned.
/// Google's iOS flow: its own sign-in page, a one-time code with PKCE, and no client secret. The refresh token stays in
/// this iPhone's keychain; neither the Companion nor Claude ever sees it.
@Observable
final class GoogleAccount {
    typealias HTTP = (URLRequest) async throws -> (Data, HTTPURLResponse)
    static let shared = GoogleAccount()
    /// Engage web makes some of the days' docs and the Journal Entries folder. The narrower drive.file scope can't add to
    /// a file another app made, so this one is needed.
    static let scope = "https://www.googleapis.com/auth/drive"
    static let live: HTTP = { request in
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, http)
    }

    private(set) var isSignedIn: Bool
    var clientID: String { didSet { UserDefaults.standard.set(clientID, forKey: "googleClientID") } }
    @ObservationIgnored let http: HTTP
    @ObservationIgnored private let account: String
    @ObservationIgnored private var access: (token: String, until: Date)?

    init(http: @escaping HTTP = GoogleAccount.live, account: String = "googleRefreshToken", clientID: String? = nil) {
        self.http = http
        self.account = account
        self.clientID = clientID ?? UserDefaults.standard.string(forKey: "googleClientID") ?? ""
        isSignedIn = KeychainStore.string(for: account) != nil
    }

    enum Problem: LocalizedError, Equatable {
        case clientID, notAllowed, signInAgain, answer(String)
        var errorDescription: String? {
            switch self {
            case .clientID: "That isn't an iOS client ID. It ends in .apps.googleusercontent.com."
            case .notAllowed: "Google Drive wasn't allowed. Sign in again and allow it."
            case .signInAgain: "Google needs you to sign in again, in Settings › Google Drive."
            case .answer(let what): "Google didn't accept that (\(what))."
            }
        }
    }

    /// One sign-in: the page to open, and what must match when it comes back.
    struct Attempt {
        let clientID: String, scheme: String, verifier: String, state: String
        var redirect: String { scheme + ":/oauth2redirect" }

        init?(clientID raw: String) {
            let id = raw.trimmingCharacters(in: .whitespacesAndNewlines), end = ".apps.googleusercontent.com"
            guard id.wholeMatch(of: /[0-9]+-[A-Za-z0-9_]+\.apps\.googleusercontent\.com/) != nil else { return nil }
            clientID = id
            scheme = "com.googleusercontent.apps." + id.dropLast(end.count)
            verifier = Self.random()
            state = Self.random()
        }
        private static func random() -> String {
            var rng = SystemRandomNumberGenerator()
            return base64url(Data((0..<32).map { _ in UInt8.random(in: .min ... .max, using: &rng) }))
        }
        static func base64url(_ data: Data) -> String {
            data.base64EncodedString().replacing("+", with: "-").replacing("/", with: "_").replacing("=", with: "")
        }
        var url: URL {
            var parts = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
            parts.queryItems = [
                .init(name: "client_id", value: clientID), .init(name: "redirect_uri", value: redirect), .init(name: "response_type", value: "code"),
                .init(name: "scope", value: GoogleAccount.scope), .init(name: "state", value: state), .init(name: "code_challenge_method", value: "S256"),
                .init(name: "code_challenge", value: Self.base64url(Data(SHA256.hash(data: Data(verifier.utf8))))),
            ]
            return parts.url!
        }
        /// The code Google sent back, only if it answers this attempt.
        func code(from callback: URL) throws -> String {
            let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
            func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
            guard value("state") == state else { throw Problem.answer("state") }
            if let error = value("error") { throw error == "access_denied" ? Problem.notAllowed : Problem.answer(String(error.prefix(40))) }
            guard let code = value("code"), !code.isEmpty else { throw Problem.answer("no code") }
            return code
        }
    }

    private struct Tokens: Decodable { let access_token: String, expires_in: Double, refresh_token: String?, scope: String? }

    func finish(_ attempt: Attempt, callback: URL) async throws {
        let code = try attempt.code(from: callback)
        let tokens = try await token(["grant_type": "authorization_code", "code": code, "code_verifier": attempt.verifier,
                                      "redirect_uri": attempt.redirect, "client_id": attempt.clientID])
        // Google lets a permission be left unticked.
        guard tokens.scope?.split(separator: " ").contains(Substring(Self.scope)) == true else { throw Problem.notAllowed }
        guard let refresh = tokens.refresh_token else { throw Problem.answer("no refresh token") }
        KeychainStore.set(refresh, for: account, onlyHere: true)
        guard KeychainStore.string(for: account) == refresh else { throw Problem.answer("keychain") }
        clientID = attempt.clientID
        access = (tokens.access_token, .now + tokens.expires_in - 60)
        isSignedIn = true
    }

    func accessToken() async throws -> String {
        if let access, access.until > .now { return access.token }
        guard let refresh = KeychainStore.string(for: account) else { throw Problem.signInAgain }
        let tokens = try await token(["grant_type": "refresh_token", "refresh_token": refresh, "client_id": clientID])
        access = (tokens.access_token, .now + tokens.expires_in - 60)
        return tokens.access_token
    }

    /// Forgets the sign-in here, and asks Google to end it. False when Google couldn't be told.
    func signOut() async -> Bool {
        let refresh = KeychainStore.string(for: account)
        forget()
        guard let refresh else { return true }
        let answer = try? await http(Self.form("https://oauth2.googleapis.com/revoke", ["token": refresh]))
        return answer?.1.statusCode == 200
    }
    private func forget() {
        KeychainStore.set("", for: account)
        access = nil
        isSignedIn = false
    }

    private func token(_ fields: [String: String]) async throws -> Tokens {
        let (data, response) = try await http(Self.form("https://oauth2.googleapis.com/token", fields))
        guard response.statusCode == 200 else {
            struct Failure: Decodable { let error: String }
            let why = (try? JSONDecoder().decode(Failure.self, from: data))?.error ?? "\(response.statusCode)"
            if why == "invalid_grant", fields["grant_type"] == "refresh_token" { forget(); throw Problem.signInAgain }
            throw Problem.answer(String(why.prefix(40)))
        }
        return try JSONDecoder().decode(Tokens.self, from: data)
    }
    /// Secrets go in the body, never in an address.
    private static func form(_ url: String, _ fields: [String: String]) -> URLRequest {
        var request = URLRequest(url: URL(string: url)!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let plain = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        request.httpBody = Data(fields.map { "\($0)=\($1.addingPercentEncoding(withAllowedCharacters: plain) ?? "")" }.joined(separator: "&").utf8)
        return request
    }
}

/// Settings › Google Drive: the client ID Kel made in Google's console, then Google's own sign-in page.
struct GoogleSettingsView: View {
    @Environment(\.webAuthenticationSession) private var webAuthentication
    @State private var account = GoogleAccount.shared
    @State private var clientID = GoogleAccount.shared.clientID
    @State private var problem: String?
    @State private var isBusy = false

    var body: some View {
        Form {
            if account.isSignedIn {
                Section {
                    Label("Signed In", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    Button("Sign Out", role: .destructive) {
                        Task { problem = await account.signOut() ? nil : "Signed out here. Google couldn't be told, so also remove Kel Engage at myaccount.google.com/connections." }
                    }
                } footer: {
                    Text("Write in Your Journal on the Soul tab now saves from this iPhone to your Journal Entries folder.")
                }
            } else {
                Section {
                    TextField("iOS client ID", text: $clientID, axis: .vertical)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().font(.callout.monospaced())
                    Button { signIn() } label: { if isBusy { ProgressView() } else { Text("Sign In with Google") } }
                        .disabled(isBusy || clientID.isEmpty)
                } footer: {
                    Text("Google will say Kel Engage can see and change all your Drive files, because the narrower permission can't add to days you started in Kel Engage on the web. Kel Engage only opens your journal's docs and your Audible Lessons doc, which it never changes. The sign-in stays on this iPhone.")
                }
            }
            if let problem { Text(problem).font(.callout).foregroundStyle(.red) }
        }
        .navigationTitle("Google Drive")
    }

    private func signIn() {
        guard let attempt = GoogleAccount.Attempt(clientID: clientID) else { problem = GoogleAccount.Problem.clientID.localizedDescription; return }
        isBusy = true
        problem = nil
        Task {
            defer { isBusy = false }
            do {
                let callback = try await webAuthentication.authenticate(using: attempt.url, callbackURLScheme: attempt.scheme)
                try await account.finish(attempt, callback: callback)
            } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
            } catch { problem = error.localizedDescription }
        }
    }
}
