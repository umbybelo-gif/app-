import Foundation

struct PortalSession: Codable {
    var access: String
    var refresh: String
    var expires: Date
}

enum PortalError: LocalizedError {
    case notConnected
    case signedOut
    case invalid(String)
    case server(Int, String)

    var errorDescription: String? {
        switch self {
        case .notConnected: return "Il portale non è collegato. Vai in Impostazioni › Portale clienti."
        case .signedOut: return "L'accesso al portale è scaduto. Rientra da Impostazioni › Portale clienti."
        case .invalid(let text): return text
        case .server(429, _): return "Troppe richieste al portale. Aspetta un minuto e riprova."
        case .server(let code, let text): return "Il portale ha risposto con un errore (\(code)): \(text)"
        }
    }
}

/// Le chiamate a Supabase che servono al portale. L'app entra come una persona, con il codice
/// via email: non contiene chiavi amministrative, e ciò che può fare lo decide il database.
@MainActor
final class PortalClient {
    private let base: URL
    private let key: String
    private let session: URLSession
    private var current: PortalSession?
    private let save: (PortalSession?) -> Void
    private var refreshing: Task<Void, Error>?

    init(base: URL, key: String, current: PortalSession?, session: URLSession = .shared,
         save: @escaping (PortalSession?) -> Void) {
        self.base = base
        self.key = key
        self.current = current
        self.session = session
        self.save = save
    }

    var isSignedIn: Bool { current != nil }

    /// Rifiuta le chiavi che scavalcano i permessi: sul telefono non devono mai esserci.
    nonisolated static func check(url: String, key: String) throws -> URL {
        guard let parsed = URL(string: url), parsed.scheme == "https", let host = parsed.host,
              let clean = URL(string: "https://\(host)") else {
            throw PortalError.invalid("L'indirizzo deve iniziare con https://, per esempio https://abc.supabase.co")
        }
        var isSecret = key.hasPrefix("sb_secret_")
        let parts = key.split(separator: ".")
        if parts.count == 3 {
            var payload = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            while payload.count % 4 != 0 { payload += "=" }
            let text = Data(base64Encoded: payload).map { String(decoding: $0, as: UTF8.self) } ?? ""
            isSecret = isSecret || text.contains("service_role")
        }
        if isSecret {
            throw PortalError.invalid("Questa è la chiave segreta: non va messa nell'app. Usa quella “publishable”.")
        }
        guard key.count > 20 else { throw PortalError.invalid("La chiave publishable non sembra completa.") }
        return clean
    }

    // MARK: Accesso

    func requestCode(email: String) async throws {
        _ = try await auth("/auth/v1/otp", ["email": email, "create_user": true])
    }

    func verify(email: String, code: String) async throws {
        do {
            store(try await auth("/auth/v1/verify", ["type": "email", "email": email, "token": code]))
        } catch PortalError.server(let status, _) where (400...499).contains(status) && status != 429 {
            throw PortalError.invalid("Codice errato o scaduto.")
        }
    }

    func signOut() async {
        if let current {
            var request = makeRequest("POST", "/auth/v1/logout", ["scope": "local"])
            request.setValue("Bearer \(current.access)", forHTTPHeaderField: "Authorization")
            _ = try? await session.data(for: request)
        }
        current = nil
        save(nil)
    }

    private struct Tokens: Decodable { var access_token: String; var refresh_token: String; var expires_in: Double }

    private func auth(_ path: String, _ body: [String: Any], query: [String: String] = [:]) async throws -> Data {
        try await run(makeRequest("POST", path, query, json: body))
    }

    private func store(_ data: Data) {
        guard let tokens = try? JSONDecoder().decode(Tokens.self, from: data) else { return }
        let new = PortalSession(access: tokens.access_token, refresh: tokens.refresh_token,
                                expires: Date().addingTimeInterval(tokens.expires_in - 60))
        current = new
        save(new)
    }

    private func token(rejected: String? = nil) async throws -> String {
        guard let existing = current else { throw PortalError.signedOut }
        if existing.expires > Date(), existing.access != rejected { return existing.access }
        // Una alla volta: il token di rinnovo vale per un solo uso.
        if refreshing == nil {
            refreshing = Task {
                defer { refreshing = nil }
                do {
                    store(try await auth("/auth/v1/token", ["refresh_token": existing.refresh],
                                         query: ["grant_type": "refresh_token"]))
                } catch PortalError.server(let status, _) where (400...499).contains(status) && status != 429 {
                    current = nil
                    save(nil)
                    throw PortalError.signedOut
                }
            }
        }
        try await refreshing?.value
        guard let fresh = current else { throw PortalError.signedOut }
        return fresh.access
    }

    // MARK: Dati

    func get<T: Decodable>(_ table: String, _ query: [String: String]) async throws -> T {
        let data = try await send(makeRequest("GET", "/rest/v1/\(table)", query))
        return try JSONDecoder().decode(T.self, from: data)
    }

    func upsert(_ table: String, _ row: [String: Any]) async throws -> Data {
        var request = makeRequest("POST", "/rest/v1/\(table)", json: row)
        request.setValue("resolution=merge-duplicates,return=representation", forHTTPHeaderField: "Prefer")
        return try await send(request)
    }

    /// `filters` non può essere vuoto: senza filtri si cancellerebbe tutta la tabella.
    func delete(_ table: String, _ filters: [String: String]) async throws {
        precondition(!filters.isEmpty)
        _ = try await send(makeRequest("DELETE", "/rest/v1/\(table)", filters))
    }

    func isOwner() async throws -> Bool {
        let data = try await send(makeRequest("POST", "/rest/v1/rpc/portal_is_owner", json: [:]))
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) == "true"
    }

    func upload(_ file: URL, to path: String) async throws {
        var request = makeRequest("POST", "/storage/v1/object/previews/\(path)")
        request.setValue("video/mp4", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 300
        _ = try await signed(request) { try await self.session.upload(for: $0, fromFile: file) }
    }

    func deleteVideo(_ path: String) async throws {
        _ = try await send(makeRequest("DELETE", "/storage/v1/object/previews", json: ["prefixes": [path]]))
    }

    // MARK: Trasporto

    private func makeRequest(_ method: String, _ path: String, _ query: [String: String] = [:],
                             json: [String: Any]? = nil) -> URLRequest {
        var components = URLComponents(url: base, resolvingAgainstBaseURL: false)!
        components.path = path
        if !query.isEmpty {
            components.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
            // Il "+" di un indirizzo email verrebbe letto come uno spazio.
            components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        var request = URLRequest(url: components.url!)
        request.httpMethod = method
        request.setValue(key, forHTTPHeaderField: "apikey")
        if let json {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: json)
        }
        return request
    }

    private func send(_ request: URLRequest) async throws -> Data {
        try await signed(request) { try await self.session.data(for: $0) }
    }

    /// Se il server rifiuta l'accesso (per esempio con l'orologio del telefono sballato) rinnova e riprova una volta.
    private func signed(_ request: URLRequest,
                        _ perform: (URLRequest) async throws -> (Data, URLResponse)) async throws -> Data {
        var request = request
        let access = try await token()
        request.setValue("Bearer \(access)", forHTTPHeaderField: "Authorization")
        var (data, response) = try await perform(request)
        if (response as? HTTPURLResponse)?.statusCode == 401 {
            request.setValue("Bearer \(try await token(rejected: access))", forHTTPHeaderField: "Authorization")
            (data, response) = try await perform(request)
        }
        try Self.check(data, response)
        return data
    }

    private func run(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await session.data(for: request)
        try Self.check(data, response)
        return data
    }

    private nonisolated static func check(_ data: Data, _ response: URLResponse) throws {
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard !(200...299).contains(code) else { return }
        let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let text = (body?["message"] ?? body?["msg"] ?? body?["error_description"]) as? String
        throw PortalError.server(code, text ?? "nessun dettaglio")
    }

    /// Supabase scrive i microsecondi, che non tutti i lettori di date accettano.
    nonisolated static func date(_ text: String) -> Date? {
        let clean = text.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
        return ISO8601DateFormatter().date(from: clean)
    }
}
