import Foundation

struct DriveFile: Decodable {
    var id: String
    var name: String?
    var md5Checksum: String?
    var trashed: Bool?
    var parents: [String]?
    var webViewLink: String?
    var modifiedTime: String?
}

enum DriveError: LocalizedError {
    case notConnected
    case api(Int, String)
    case badResponse
    case mismatch(String)

    var errorDescription: String? {
        switch self {
        case .notConnected:
            return "Google Drive non è collegato. Vai in Impostazioni › Invio al montaggio."
        case .api(_, let message) where message.localizedCaseInsensitiveContains("quota"):
            return "Google Drive: spazio esaurito o limite raggiunto. (\(message))"
        case .api(let code, let message):
            return "Google Drive ha risposto con un errore (\(code)): \(message)"
        case .badResponse:
            return "Google Drive ha dato una risposta inattesa. Riprova."
        case .mismatch(let name):
            return "La copia di “\(name)” su Drive non corrisponde all'originale. Riprova l'invio."
        }
    }

    var isNotFound: Bool {
        if case .api(404, _) = self { return true }
        return false
    }
}

/// Le poche operazioni di Google Drive che servono all'app, senza librerie esterne.
/// Il permesso richiesto (drive.file) lascia vedere solo i file creati da Ciak.
///
/// Ogni elemento porta con sé l'identificativo dell'oggetto dell'app (`ciakID`):
/// si ritrova così anche dopo una reinstallazione, e due clip omonime non si mescolano.
final class DriveClient {
    typealias TokenProvider = (_ forceRefresh: Bool) async throws -> String

    static let folderType = "application/vnd.google-apps.folder"
    private static let fields = "id,name,md5Checksum,trashed,parents,webViewLink,modifiedTime"

    private let base: URL
    private let session: URLSession
    private let token: TokenProvider
    /// Multiplo di 256 KB, come richiede Drive.
    private let chunkSize: Int
    private let retryDelay: Double

    init(base: URL = URL(string: "https://www.googleapis.com")!,
         session: URLSession = .shared,
         chunkSize: Int = 16 * 1024 * 1024,
         retryDelay: Double = 1,
         token: @escaping TokenProvider) {
        self.base = base
        self.session = session
        self.chunkSize = chunkSize
        self.retryDelay = retryDelay
        self.token = token
    }

    // MARK: Lettura

    /// Il file, oppure nil se non esiste più o è nel cestino.
    func file(_ id: String) async throws -> DriveFile? {
        do {
            let found: DriveFile = try await json(request("GET", "/drive/v3/files/\(id)", ["fields": Self.fields]))
            return found.trashed == true ? nil : found
        } catch let error as DriveError where error.isNotFound {
            return nil
        }
    }

    func find(ciakID: String) async throws -> DriveFile? {
        try await list("appProperties has { key='ciakID' and value='\(ciakID)' }", orderBy: "createdTime").first
    }

    func children(of folder: String) async throws -> [DriveFile] {
        try await list("'\(folder)' in parents", orderBy: "modifiedTime desc")
    }

    private func list(_ query: String, orderBy: String) async throws -> [DriveFile] {
        struct List: Decodable { var files: [DriveFile] }
        let list: List = try await json(request("GET", "/drive/v3/files", [
            "q": query + " and trashed=false", "fields": "files(\(Self.fields))", "orderBy": orderBy
        ]))
        return list.files
    }

    func download(_ id: String, to destination: URL) async throws {
        let request = try await authorized(request("GET", "/drive/v3/files/\(id)", ["alt": "media"]))
        let (temporary, response) = try await session.download(for: request)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw DriveError.api(code, "download non riuscito") }
        try FileManager.default.moveItem(at: temporary, to: destination)
    }

    func data(_ id: String) async throws -> Data {
        try await send(request("GET", "/drive/v3/files/\(id)", ["alt": "media"]))
    }

    // MARK: Cartelle e nomi

    /// Restituisce la cartella, creandola se manca e aggiornandone nome e posizione se sono cambiati.
    func folder(id: String?, ciakID: String, name: String, parent: String?) async throws -> DriveFile {
        var existing: DriveFile?
        if let id { existing = try await file(id) }
        if existing == nil { existing = try await find(ciakID: ciakID) }
        if let existing {
            // La cartella principale la può rinominare e spostare chi usa Drive.
            guard let parent else { return existing }
            return try await align(existing, name: name, parent: parent)
        }
        var metadata: [String: Any] = ["name": name, "mimeType": Self.folderType,
                                       "appProperties": ["ciakID": ciakID]]
        if let parent { metadata["parents"] = [parent] }
        return try await json(request("POST", "/drive/v3/files", ["fields": Self.fields], json: metadata),
                              retries: 0)
    }

    func align(_ file: DriveFile, name: String, parent: String) async throws -> DriveFile {
        var query = ["fields": Self.fields]
        let parents = file.parents ?? []
        if !parents.contains(parent) {
            query["addParents"] = parent
            if !parents.isEmpty { query["removeParents"] = parents.joined(separator: ",") }
        }
        guard file.name != name || query["addParents"] != nil else { return file }
        return try await json(request("PATCH", "/drive/v3/files/\(file.id)", query, json: ["name": name]))
    }

    /// Chiunque abbia il link può vedere e scaricare, ma non modificare.
    func allowAnyoneWithLink(_ id: String) async throws {
        _ = try await send(request("POST", "/drive/v3/files/\(id)/permissions", [:],
                                   json: ["role": "reader", "type": "anyone"]))
    }

    // MARK: Caricamento

    /// Crea o aggiorna un piccolo file di testo o dati.
    func putSmall(_ content: Data, id: String?, ciakID: String, name: String,
                  mimeType: String, parent: String?) async throws -> DriveFile {
        var existing: DriveFile?
        if let id { existing = try await file(id) }
        if existing == nil { existing = try await find(ciakID: ciakID) }

        let target: DriveFile
        if let existing {
            target = existing
        } else {
            var metadata: [String: Any] = ["name": name, "mimeType": mimeType,
                                           "appProperties": ["ciakID": ciakID]]
            if let parent { metadata["parents"] = [parent] }
            target = try await json(request("POST", "/drive/v3/files", ["fields": Self.fields], json: metadata),
                                    retries: 0)
        }
        var update = request("PATCH", "/upload/drive/v3/files/\(target.id)",
                             ["uploadType": "media", "fields": Self.fields])
        update.setValue(mimeType, forHTTPHeaderField: "Content-Type")
        update.httpBody = content
        return try await json(update)
    }

    /// Carica un video a pezzi. Se la rete cade riprende da dove Drive dice di essere arrivato.
    func upload(_ source: URL, ciakID: String, name: String, mimeType: String, parent: String,
                progress: @escaping (Double) async -> Void) async throws -> DriveFile {
        let attributes = try FileManager.default.attributesOfItem(atPath: source.path)
        let total = (attributes[.size] as? NSNumber)?.int64Value ?? 0
        guard total > 0 else { throw CocoaError(.fileReadCorruptFile) }

        var start = request("POST", "/upload/drive/v3/files",
                            ["uploadType": "resumable", "fields": Self.fields],
                            json: ["name": name, "parents": [parent], "appProperties": ["ciakID": ciakID]])
        start.setValue(mimeType, forHTTPHeaderField: "X-Upload-Content-Type")
        start.setValue(String(total), forHTTPHeaderField: "X-Upload-Content-Length")
        let (_, opening) = try await perform(start, retries: 4)
        guard let location = opening.value(forHTTPHeaderField: "Location"),
              let uploadURL = URL(string: location) else { throw DriveError.badResponse }

        let handle = try FileHandle(forReadingFrom: source)
        defer { try? handle.close() }

        var offset: Int64 = 0
        var failures = 0
        var askPosition = false

        while true {
            try Task.checkCancellation()
            var put = URLRequest(url: uploadURL)
            put.httpMethod = "PUT"
            put.timeoutInterval = 120
            var body = Data()
            if askPosition {
                put.setValue("bytes */\(total)", forHTTPHeaderField: "Content-Range")
            } else {
                try handle.seek(toOffset: UInt64(offset))
                body = try handle.read(upToCount: chunkSize) ?? Data()
                guard !body.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
                put.setValue("bytes \(offset)-\(offset + Int64(body.count) - 1)/\(total)",
                             forHTTPHeaderField: "Content-Range")
            }

            do {
                let (data, response) = try await session.upload(for: put, from: body)
                guard let http = response as? HTTPURLResponse else { throw DriveError.badResponse }
                switch http.statusCode {
                case 200, 201:
                    await progress(1)
                    return try JSONDecoder().decode(DriveFile.self, from: data)
                case 308:
                    let next = Self.nextOffset(http.value(forHTTPHeaderField: "Range"))
                    if next > offset { failures = 0 }
                    offset = next
                    askPosition = false
                    await progress(Double(offset) / Double(total))
                case 429, 500...599:
                    throw URLError(.badServerResponse)
                default:
                    throw Self.apiError(http.statusCode, data)
                }
            } catch let error as URLError where error.code != .cancelled {
                failures += 1
                guard failures <= 6 else { throw error }
                try await pause(attempt: failures)
                askPosition = true
            }
        }
    }

    /// "bytes=0-524287" → 524288. Senza intestazione Drive non ha ancora ricevuto nulla.
    static func nextOffset(_ range: String?) -> Int64 {
        guard let last = range?.split(separator: "-").last, let value = Int64(last) else { return 0 }
        return value + 1
    }

    // MARK: Trasporto

    private func request(_ method: String, _ path: String, _ query: [String: String],
                         json: [String: Any]? = nil) -> URLRequest {
        var components = URLComponents(url: base, resolvingAgainstBaseURL: false)!
        components.path = path
        if !query.isEmpty {
            components.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        var request = URLRequest(url: components.url!)
        request.httpMethod = method
        if let json {
            request.httpBody = try? JSONSerialization.data(withJSONObject: json)
            request.setValue("application/json; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    private func authorized(_ request: URLRequest, refresh: Bool = false) async throws -> URLRequest {
        var request = request
        request.setValue("Bearer \(try await token(refresh))", forHTTPHeaderField: "Authorization")
        return request
    }

    private func json<T: Decodable>(_ request: URLRequest, retries: Int = 4) async throws -> T {
        try JSONDecoder().decode(T.self, from: await send(request, retries: retries))
    }

    private func send(_ request: URLRequest, retries: Int = 4) async throws -> Data {
        try await perform(request, retries: retries).0
    }

    private func perform(_ request: URLRequest, retries: Int) async throws -> (Data, HTTPURLResponse) {
        var attempt = 0
        var refreshed = false
        while true {
            try Task.checkCancellation()
            do {
                let (data, response) = try await session.data(for: authorized(request, refresh: refreshed))
                guard let http = response as? HTTPURLResponse else { throw DriveError.badResponse }
                switch http.statusCode {
                case 200...299:
                    return (data, http)
                case 401 where !refreshed:
                    refreshed = true
                    continue
                case 429, 500...599:
                    guard attempt < retries else { throw Self.apiError(http.statusCode, data) }
                default:
                    throw Self.apiError(http.statusCode, data)
                }
            } catch let error as URLError where error.code != .cancelled {
                guard attempt < retries else { throw error }
            }
            attempt += 1
            try await pause(attempt: attempt)
        }
    }

    private func pause(attempt: Int) async throws {
        let seconds = min(pow(2, Double(attempt - 1)), 30) * retryDelay
        try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    private static func apiError(_ code: Int, _ data: Data) -> DriveError {
        struct Body: Decodable {
            struct Detail: Decodable { var message: String? }
            var error: Detail?
        }
        let message = (try? JSONDecoder().decode(Body.self, from: data))?.error?.message
        return .api(code, message ?? "nessun dettaglio")
    }
}
