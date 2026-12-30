import AuthenticationServices
import CryptoKit
import Foundation
import Observation
import UIKit

/// Accesso a Google dal browser di sistema (OAuth con PKCE): l'app non vede mai la password.
@MainActor
@Observable
final class GoogleAuth: NSObject {
    private(set) var isConnected = Keychain.get(account: GoogleAuth.refreshAccount) != nil
    private(set) var clientID = UserDefaults.standard.string(forKey: "drive.clientID") ?? ""

    @ObservationIgnored private var accessToken: String?
    @ObservationIgnored private var expiresAt = Date.distantPast
    @ObservationIgnored private var webSession: ASWebAuthenticationSession?

    nonisolated static let refreshAccount = "google-refresh-token"
    private static let suffix = ".apps.googleusercontent.com"
    private static let tokenURL = URL(string: "https://oauth2.googleapis.com/token")!

    struct AuthError: LocalizedError {
        var message: String
        var errorDescription: String? { message }
    }

    private struct TokenReply: Decodable {
        var access_token: String?
        var expires_in: Double?
        var refresh_token: String?
        var scope: String?
        var error: String?
        var error_description: String?
    }

    func setClientID(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != clientID else { return }
        disconnect()
        clientID = trimmed
        UserDefaults.standard.set(trimmed, forKey: "drive.clientID")
    }

    var hasValidClientID: Bool { clientID.hasSuffix(Self.suffix) && clientID.count > Self.suffix.count }

    // MARK: Collegamento

    /// Restituisce false se la persona ha chiuso la finestra.
    func connect() async throws -> Bool {
        guard hasValidClientID else {
            throw AuthError(message: "Il codice deve finire con \(Self.suffix)")
        }
        let scheme = "com.googleusercontent.apps." + clientID.dropLast(Self.suffix.count)
        let redirect = scheme + ":/oauth2redirect"
        let verifier = Self.randomString()
        let state = Self.randomString()
        let challenge = Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))

        var components = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirect),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: "https://www.googleapis.com/auth/drive.file"),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: state)
        ]

        guard let callback = try await openBrowser(components.url!, scheme: scheme) else { return false }
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }

        guard value("state") == state else { throw AuthError(message: "Risposta di Google non valida. Riprova.") }
        guard let code = value("code") else {
            if value("error") == "access_denied" { return false }
            throw AuthError(message: "Google ha rifiutato l'accesso: \(value("error") ?? "motivo sconosciuto")")
        }

        let reply = try await requestToken(["client_id": clientID, "code": code, "code_verifier": verifier,
                                            "grant_type": "authorization_code", "redirect_uri": redirect])
        guard let refresh = reply.refresh_token else {
            throw AuthError(message: reply.error_description ?? reply.error ?? "Google non ha concesso l'accesso.")
        }
        guard reply.scope?.contains("drive.file") == true else {
            throw AuthError(message: "Manca il permesso su Drive: ricollega e lascia la spunta attiva.")
        }
        Keychain.set(Data(refresh.utf8), account: Self.refreshAccount)
        store(reply)
        isConnected = true
        return true
    }

    func disconnect() {
        Keychain.delete(account: Self.refreshAccount)
        accessToken = nil
        expiresAt = .distantPast
        isConnected = false
    }

    // MARK: Token

    func token(forceRefresh: Bool) async throws -> String {
        if !forceRefresh, let accessToken, expiresAt > Date() { return accessToken }
        guard let data = Keychain.get(account: Self.refreshAccount) else { throw DriveError.notConnected }

        let reply = try await requestToken(["client_id": clientID, "grant_type": "refresh_token",
                                            "refresh_token": String(decoding: data, as: UTF8.self)])
        if reply.error == "invalid_grant" {
            disconnect()
            throw AuthError(message: "L'accesso a Google Drive è scaduto. Ricollegalo da Impostazioni › Invio al montaggio.")
        }
        guard let token = reply.access_token else {
            throw AuthError(message: "Google: \(reply.error_description ?? reply.error ?? "accesso non riuscito")")
        }
        store(reply)
        return token
    }

    private func store(_ reply: TokenReply) {
        accessToken = reply.access_token
        expiresAt = Date().addingTimeInterval((reply.expires_in ?? 3600) - 120)
    }

    private func requestToken(_ parameters: [String: String]) async throws -> TokenReply {
        var form = URLComponents()
        form.queryItems = parameters.map { URLQueryItem(name: $0.key, value: $0.value) }
        var request = URLRequest(url: Self.tokenURL)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = (form.percentEncodedQuery ?? "")
            .replacingOccurrences(of: "+", with: "%2B").data(using: .utf8)
        let (data, _) = try await URLSession.shared.data(for: request)
        return try JSONDecoder().decode(TokenReply.self, from: data)
    }

    private func openBrowser(_ url: URL, scheme: String) async throws -> URL? {
        try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: scheme) { callback, error in
                if let callback {
                    continuation.resume(returning: callback)
                } else if (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin {
                    continuation.resume(returning: nil)
                } else {
                    continuation.resume(throwing: error ?? DriveError.badResponse)
                }
            }
            session.presentationContextProvider = self
            webSession = session
            _ = session.start()
        }
    }

    private static func randomString() -> String { base64URL(PasswordHasher.makeSalt(length: 32)) }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

extension GoogleAuth: ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? ASPresentationAnchor()
    }
}
