import AppKit
import AuthenticationServices
import CryptoKit
import Foundation

/// Signing in to Spotify with the user's own developer app: Authorization Code with PKCE, which needs no client
/// secret. The refresh token lives in the Keychain; the access token (an hour long) only in memory.
///
/// The sign-in page opens in `ASWebAuthenticationSession`, which hands the redirect straight back to this process.
/// So the redirect URI is a scheme of its own that no `charmnotch://` route shares, and that nothing else handles.
actor SpotifyAuth {
    static let redirectURI = "charmnotch-spotify://callback"
    static let callbackScheme = "charmnotch-spotify"
    /// Playback state and queue, history, the user's playlists (private and collaborative), Liked Songs, and adding
    /// to the queue. Nothing that edits playlists or the library.
    static let scopes = [
        "user-read-playback-state", "user-modify-playback-state", "user-read-recently-played",
        "playlist-read-private", "playlist-read-collaborative", "user-library-read",
    ]
    static let tokenURL = URL(string: "https://accounts.spotify.com/api/token")!

    private let refreshToken: SecretStoring
    private let clientID: @Sendable () async -> String?
    private let presenter: SpotifySignInPresenting
    private let http: HTTPFetching
    private let now: @Sendable () -> Date
    private var access: (token: String, expires: Date)?

    init(
        refreshToken: SecretStoring,
        clientID: @escaping @Sendable () async -> String?,
        presenter: SpotifySignInPresenting,
        http: HTTPFetching = URLSessionFetcher(),
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.refreshToken = refreshToken
        self.clientID = clientID
        self.presenter = presenter
        self.http = http
        self.now = now
    }

    var hasSavedSignIn: Bool { refreshToken.read() != nil }

    func signIn(clientID id: String) async throws {
        let verifier = Self.makeVerifier()
        let state = Self.makeVerifier(length: 32)
        let url = Self.authorizeURL(clientID: id, challenge: Self.challenge(for: verifier), state: state)
        let callback = try await presenter.authorize(url, callbackScheme: Self.callbackScheme)
        let code = try Self.code(from: callback, expectedState: state)
        try await exchange(Self.tokenRequest(["grant_type": "authorization_code", "code": code, "redirect_uri": Self.redirectURI, "client_id": id, "code_verifier": verifier]))
    }

    func signOut() {
        access = nil
        try? refreshToken.write(nil)
    }

    /// A token good for at least another minute, refreshed when it isn't.
    func accessToken() async throws -> String {
        if let access, access.expires.timeIntervalSince(now()) > 60 { return access.token }
        guard let refresh = refreshToken.read(), let id = await clientID(), !id.isEmpty else { throw SpotifyAPIError.signedOut }
        try await exchange(Self.tokenRequest(["grant_type": "refresh_token", "refresh_token": refresh, "client_id": id]))
        guard let access else { throw SpotifyAPIError.signedOut }
        return access.token
    }

    func discardAccessToken() {
        access = nil
    }

    private func exchange(_ request: URLRequest) async throws {
        let (data, response) = try await http.data(for: request)
        guard response.statusCode == 200 else {
            // 400 invalid_grant: the refresh token was revoked, or the app's Client ID changed. Start again.
            if response.statusCode == 400 || response.statusCode == 401 { signOut(); throw SpotifyAPIError.signedOut }
            throw SpotifyAPIError.failed("Spotify couldn't sign in (\(response.statusCode)).")
        }
        let tokens = try Self.decodeTokens(data)
        access = (tokens.access, now().addingTimeInterval(tokens.expiresIn))
        // Spotify may hand out a new refresh token with a refresh; the old one then stops working.
        if let refresh = tokens.refresh {
            do { try refreshToken.write(refresh) } catch { throw SpotifyAPIError.failed(error.localizedDescription) }
        }
    }

    // MARK: Pure parts, unit-tested

    /// 43–128 characters from RFC 7636's unreserved set.
    static func makeVerifier(length: Int = 64) -> String {
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        var generator = SystemRandomNumberGenerator()
        return String((0..<length).map { _ in alphabet.randomElement(using: &generator)! })
    }

    /// base64url(SHA-256(verifier)), without padding.
    static func challenge(for verifier: String) -> String {
        Data(SHA256.hash(data: Data(verifier.utf8))).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func authorizeURL(clientID: String, challenge: String, state: String) -> URL {
        var components = URLComponents(string: "https://accounts.spotify.com/authorize")!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "scope", value: scopes.joined(separator: " ")),
        ]
        return components.url!
    }

    /// The authorisation code from the redirect, but only from the sign-in this process started.
    static func code(from callback: URL, expectedState: String) throws -> String {
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let value = { (name: String) in items.first { $0.name == name }?.value }
        guard callback.scheme == callbackScheme, value("state") == expectedState else {
            throw SpotifyAPIError.failed("Spotify's reply didn't match this sign-in. Try again.")
        }
        if let error = value("error") {
            throw error == "access_denied" ? SpotifyAPIError.cancelled : SpotifyAPIError.failed("Spotify refused the sign-in (\(error)).")
        }
        guard let code = value("code"), !code.isEmpty else { throw SpotifyAPIError.failed("Spotify's reply had no sign-in code.") }
        return code
    }

    static func tokenRequest(_ fields: [String: String]) -> URLRequest {
        var request = URLRequest(url: tokenURL)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        request.httpBody = Data(fields.sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }
            .joined(separator: "&").utf8)
        return request
    }

    static func decodeTokens(_ data: Data) throws -> (access: String, expiresIn: TimeInterval, refresh: String?) {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let token = json["access_token"] as? String, !token.isEmpty
        else { throw SpotifyAPIError.failed("Spotify's sign-in reply wasn't understood.") }
        return (token, (json["expires_in"] as? Double) ?? 3600, json["refresh_token"] as? String)
    }
}

/// Shows Spotify's sign-in page and returns the redirect it ends on. The live one is `WebAuthenticationSignIn`;
/// tests answer with a prepared URL.
protocol SpotifySignInPresenting: Sendable {
    func authorize(_ url: URL, callbackScheme: String) async throws -> URL
}

/// The system's web sign-in sheet, over the Settings window. It shares cookies with Safari, so someone already
/// signed in to Spotify there only has to approve.
final class WebAuthenticationSignIn: NSObject, SpotifySignInPresenting, ASWebAuthenticationPresentationContextProviding, @unchecked Sendable {
    private let anchor: @MainActor () -> NSWindow?
    @MainActor private var session: ASWebAuthenticationSession?

    init(anchor: @escaping @MainActor () -> NSWindow?) {
        self.anchor = anchor
    }

    func authorize(_ url: URL, callbackScheme: String) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            Task { @MainActor in
                let session = ASWebAuthenticationSession(url: url, callback: .customScheme(callbackScheme)) { [weak self] callback, error in
                    Task { @MainActor in self?.session = nil }
                    if let callback { return continuation.resume(returning: callback) }
                    if (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin {
                        return continuation.resume(throwing: SpotifyAPIError.cancelled)
                    }
                    continuation.resume(throwing: SpotifyAPIError.failed(error?.localizedDescription ?? "Signing in to Spotify didn't finish."))
                }
                session.presentationContextProvider = self
                self.session = session
                if !session.start() { continuation.resume(throwing: SpotifyAPIError.failed("The Spotify sign-in page couldn't open.")) }
            }
        }
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated { anchor() ?? NSApp.keyWindow ?? NSWindow() }
    }
}
