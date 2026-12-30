import Foundation
import Observation

/// Tiene il portale allineato all'app. Va online solo ciò che è segnato "Visibile al cliente",
/// e solo titolo, testo, data, piattaforma, stato e anteprima: mai pagamenti, note, contatti o copione.
@MainActor
@Observable
final class PortalManager {
    private(set) var url = UserDefaults.standard.string(forKey: "portal.url") ?? ""
    private(set) var key = UserDefaults.standard.string(forKey: "portal.key") ?? ""
    private(set) var isConnected = false
    private(set) var step: String?
    var error: String?

    nonisolated static let sessionAccount = "portal-session"

    @ObservationIgnored private let store: LibraryStore
    @ObservationIgnored private var client: PortalClient?
    @ObservationIgnored private var running = false
    @ObservationIgnored private var again = false

    init(store: LibraryStore) {
        self.store = store
        let saved = Keychain.get(account: Self.sessionAccount)
            .flatMap { try? JSONDecoder().decode(PortalSession.self, from: $0) }
        if let saved, let base = try? PortalClient.check(url: url, key: key) {
            client = makeClient(base, saved)
            isConnected = true
        }
    }

    private func makeClient(_ base: URL, _ session: PortalSession?) -> PortalClient {
        PortalClient(base: base, key: key, current: session) { [weak self] session in
            if let session, let data = try? JSONEncoder().encode(session) {
                Keychain.set(data, account: Self.sessionAccount)
            } else {
                Keychain.delete(account: Self.sessionAccount)
                self?.isConnected = false
            }
        }
    }

    // MARK: Collegamento

    func requestCode(url: String, key: String, email: String) async throws {
        let cleanKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = try PortalClient.check(url: url.trimmingCharacters(in: .whitespacesAndNewlines), key: cleanKey)
        self.url = base.absoluteString
        self.key = cleanKey
        UserDefaults.standard.set(self.url, forKey: "portal.url")
        UserDefaults.standard.set(cleanKey, forKey: "portal.key")
        let new = makeClient(base, nil)
        try await new.requestCode(email: Self.normalized(email))
        client = new
    }

    func confirm(email: String, code: String) async throws {
        guard let client else { throw PortalError.notConnected }
        try await client.verify(email: Self.normalized(email), code: code.filter { !$0.isWhitespace })
        guard try await client.isOwner() else {
            await client.signOut()
            throw PortalError.invalid("Questo indirizzo non è quello del titolare scritto in database.sql.")
        }
        isConnected = true
        sync()
    }

    func disconnect() async {
        await client?.signOut()
        isConnected = false
    }

    static func normalized(_ email: String) -> String {
        email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    // MARK: Accessi

    private struct Access: Decodable { var email: String }

    func emails(of client: Client) async throws -> [String] {
        guard isConnected, let api = self.client else { throw PortalError.notConnected }
        let rows: [Access] = try await api.get("portal_access", ["select": "email", "order": "email",
                                                                 "client_id": "eq.\(client.id.uuidString)"])
        return rows.map(\.email)
    }

    func allow(_ email: String, for client: Client) async throws {
        guard isConnected, let api = self.client else { throw PortalError.notConnected }
        let address = Self.normalized(email)
        guard address.range(of: #"^[^@\s]+@[^@\s]+\.[^@\s]+$"#, options: .regularExpression) != nil else {
            throw PortalError.invalid("L'indirizzo email non è valido.")
        }
        try await publish(client)
        _ = try await api.upsert("portal_access", ["client_id": client.id.uuidString, "email": address])
    }

    func revoke(_ email: String, for client: Client) async throws {
        guard isConnected, let api = self.client else { throw PortalError.notConnected }
        try await api.delete("portal_access", ["client_id": "eq.\(client.id.uuidString)", "email": "eq.\(email)"])
        // Non ci si fida della risposta: si ricontrolla che non ci sia più.
        guard try await !emails(of: client).contains(email) else {
            throw PortalError.invalid("L'accesso non è stato tolto. Riprova.")
        }
    }

    private func publish(_ client: Client) async throws {
        _ = try await self.client?.upsert("portal_clients", ["id": client.id.uuidString,
                                                             "name": String(client.name.prefix(200))])
    }

    // MARK: Allineamento

    /// Si può chiamare quando si vuole: invia solo ciò che è cambiato.
    func sync() {
        guard isConnected, !store.isLoadBlocked else { return }
        guard !running else { again = true; return }
        running = true
        error = nil
        Task {
            repeat {
                again = false
                do { try await syncOnce() } catch { self.error = error.localizedDescription }
            } while again && error == nil
            running = false
            step = nil
        }
    }

    private struct Row: Decodable { var id: UUID; var version: Int }
    private struct FeedbackRow: Decodable {
        var id: UUID; var post_id: UUID; var post_version: Int
        var kind: String; var comment: String; var author_email: String; var created_at: String
    }

    private func syncOnce() async throws {
        guard let api = client else { throw PortalError.notConnected }

        // Prima ciò che deve sparire.
        for deletion in store.portalDeletions {
            if let path = deletion.previewPath { try await api.deleteVideo(path) }
            try await api.delete(deletion.kind == .post ? "portal_posts" : "portal_clients",
                                 ["id": "eq.\(deletion.id.uuidString)"])
            store.portalDeleted(deletion)
        }

        var named = Set<UUID>()
        for project in store.projects {
            for sketch in project.sketches {
                let target = RecordingTarget(projectID: project.id, sketchID: sketch.id)
                guard sketch.isOnPortal, let owner = store.client(project.clientID) else {
                    guard let record = sketch.portal else { continue }
                    // La riga per prima: appena sparisce, anche il video non è più visibile.
                    try await api.delete("portal_posts", ["id": "eq.\(sketch.id.uuidString)"])
                    if let path = record.previewPath { try await api.deleteVideo(path) }
                    store.editSketch(target) { $0.portal = nil; $0.feedback = [] }
                    continue
                }
                guard sketch.portal?.digest != Self.digest(sketch, owner) else { continue }
                if named.insert(owner.id).inserted { try await publish(owner) }
                try await publish(sketch, of: owner, target: target, api: api)
            }
        }

        let rows: [FeedbackRow] = try await api.get("portal_feedback", ["select": "*", "order": "created_at"])
        var answers: [UUID: [PortalFeedback]] = [:]
        for row in rows {
            answers[row.post_id, default: []].append(
                PortalFeedback(id: row.id, version: row.post_version, isApproval: row.kind == "approved",
                               comment: row.comment, author: row.author_email,
                               date: PortalClient.date(row.created_at) ?? .distantPast))
        }
        store.setFeedback(answers)
    }

    private static func digest(_ sketch: Sketch, _ owner: Client) -> String {
        [owner.id.uuidString, owner.name, sketch.title, sketch.caption, sketch.platform, sketch.status.rawValue,
         sketch.finalFile ?? "", sketch.publishAt.map { String(Int($0.timeIntervalSince1970)) } ?? ""]
            .joined(separator: "\u{1F}")
    }

    private func publish(_ sketch: Sketch, of owner: Client, target: RecordingTarget, api: PortalClient) async throws {
        var path = sketch.portal?.previewPath
        let old = path
        if sketch.finalFile != sketch.portal?.finalFile {
            path = nil
            if let name = sketch.finalFile {
                step = "Preparo l'anteprima di \(sketch.title)"
                let preview = try await PortalVideo.preview(of: LibraryStore.finalURL(name))
                defer { try? FileManager.default.removeItem(at: preview) }
                step = "Carico l'anteprima di \(sketch.title)"
                let destination = "\(sketch.id.uuidString.lowercased())/\(UUID().uuidString.lowercased()).mp4"
                try await api.upload(preview, to: destination)
                path = destination
            }
        }

        let data = try await api.upsert("portal_posts", [
            "id": sketch.id.uuidString, "client_id": owner.id.uuidString,
            "title": String(sketch.title.prefix(300)), "caption": String(sketch.caption.prefix(10000)),
            "platform": String(sketch.platform.prefix(60)), "status": sketch.status.rawValue,
            "publish_at": sketch.publishAt.map { ISO8601DateFormatter().string(from: $0) } as Any? ?? NSNull(),
            "preview_path": path as Any? ?? NSNull()
        ])
        guard let row = try JSONDecoder().decode([Row].self, from: data).first else {
            throw PortalError.invalid("Il portale non ha confermato “\(sketch.title)”. Riprova.")
        }
        let record = PortalRecord(digest: Self.digest(sketch, owner), version: row.version,
                                  previewPath: path, finalFile: sketch.finalFile)
        store.editSketch(target) { $0.portal = record }
        if let old, old != path { try? await api.deleteVideo(old) }
    }
}
