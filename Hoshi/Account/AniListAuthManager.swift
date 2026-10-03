//
//  AniListAuthManager.swift
//  Hoshi
//
//  AniList login via its OAuth "implicit grant" (response_type=token) —
//  the flow meant for a client-only app with no backend server to keep a
//  client secret on, unlike the Authorization Code grant. ASWebAuthenticationSession
//  is Apple's own blessed way to run this: it shows AniList's real login
//  page in a system-managed browser context (so a password manager/already
//  logged-in Safari session can autofill, and Hoshi itself never sees the
//  password), and intercepts the redirect back to `callbackURLScheme`
//  itself — no actual URL-scheme/Info.plist registration needed for that
//  interception to work, unlike a real deep link.
//
//  clientID is registered at https://anilist.co/settings/developer, with
//  its redirect URL set to exactly match `callbackScheme` below (just the
//  scheme — AniList only checks that part) — not a secret either way, the
//  whole point of the implicit grant is not needing one, so it's fine to
//  commit as a plain string.
//

import AuthenticationServices
import Foundation
import UIKit

@MainActor
final class AniListAuthManager: NSObject, ObservableObject {
    static let shared = AniListAuthManager()

    /// Registered at https://anilist.co/settings/developer (Implicit
    /// Grant, redirect URL "hoshi://auth"). Not a secret — the implicit
    /// grant exists specifically so a client-only app never needs one.
    private let clientID = "52678"
    private let callbackScheme = "hoshi"
    private static let keychainAccount = "access-token"

    @Published private(set) var accessToken: String?

    private var session: ASWebAuthenticationSession?

    private override init() {
        super.init()
        accessToken = KeychainTokenStore.load(account: Self.keychainAccount)
    }

    var isSignedIn: Bool { accessToken != nil }

    func signIn() async throws {
        var components = URLComponents(string: "https://anilist.co/api/v2/oauth/authorize")!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "response_type", value: "token")
        ]

        let callbackURL: URL = try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(
                url: components.url!,
                callbackURLScheme: callbackScheme
            ) { url, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let url {
                    continuation.resume(returning: url)
                } else {
                    continuation.resume(throwing: AniListAuthError.missingCallback)
                }
            }
            session.presentationContextProvider = self
            // Shares AniList's own Safari session (so an already-logged-in
            // user doesn't have to type a password again) rather than
            // forcing a clean slate every time.
            session.prefersEphemeralWebBrowserSession = false
            self.session = session
            session.start()
        }

        guard let token = Self.accessToken(from: callbackURL) else {
            throw AniListAuthError.missingCallback
        }
        accessToken = token
        KeychainTokenStore.save(token, account: Self.keychainAccount)
    }

    func signOut() {
        accessToken = nil
        KeychainTokenStore.delete(account: Self.keychainAccount)
    }

    /// AniList's implicit grant hands the token back in the URL *fragment*
    /// (`#access_token=...&token_type=Bearer&expires_in=...`), not the
    /// query string — a deliberate OAuth convention so it never ends up in
    /// a server access log along the way.
    private static func accessToken(from callbackURL: URL) -> String? {
        guard let fragment = callbackURL.fragment else { return nil }
        for pair in fragment.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1)
            guard parts.count == 2, parts[0] == "access_token" else { continue }
            return String(parts[1])
        }
        return nil
    }
}

enum AniListAuthError: LocalizedError {
    case missingCallback

    var errorDescription: String? {
        "Accesso ad AniList non riuscito o annullato."
    }
}

extension AniListAuthManager: ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow) ?? ASPresentationAnchor()
    }
}
