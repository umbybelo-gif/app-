import CryptoKit
import Foundation
import Observation
import UIKit

/// Porta il materiale al montaggio: video su Google Drive, avviso su Telegram, copia dell'archivio.
@MainActor
@Observable
final class DeliveryManager {

    enum Scope { case all, selects }

    struct Job: Identifiable {
        let id = UUID()
        var target: RecordingTarget
        var scope: Scope
        var notify: Bool
    }

    let google = GoogleAuth()

    private(set) var queue: [Job] = []
    private(set) var current: Job?
    private(set) var step = ""
    private(set) var progress: Double = 0
    /// Esito dell'ultimo lavoro, da mostrare finché non viene chiuso.
    var outcome: Outcome?

    struct Outcome: Equatable {
        var isError: Bool
        var text: String
    }

    private(set) var telegramChatID = UserDefaults.standard.string(forKey: "telegram.chatID") ?? ""
    private(set) var hasTelegramToken = Keychain.get(account: DeliveryManager.telegramAccount) != nil
    private(set) var linkIsPublic = UserDefaults.standard.bool(forKey: "drive.linkIsPublic")
    private(set) var lastBackup = UserDefaults.standard.object(forKey: "drive.lastBackup") as? Date

    nonisolated static let telegramAccount = "telegram-bot-token"

    @ObservationIgnored private let store: LibraryStore
    @ObservationIgnored private var worker: Task<Void, Never>?
    @ObservationIgnored private lazy var drive = DriveClient { [weak self] force in
        guard let self else { throw DriveError.notConnected }
        return try await self.google.token(forceRefresh: force)
    }

    init(store: LibraryStore) {
        self.store = store
    }

    var isWorking: Bool { current != nil }
    var telegramReady: Bool { hasTelegramToken && !telegramChatID.isEmpty }

    func isPending(_ target: RecordingTarget) -> Bool {
        current?.target == target || queue.contains { $0.target == target }
    }

    // MARK: Impostazioni

    func setLinkIsPublic(_ value: Bool) {
        linkIsPublic = value
        UserDefaults.standard.set(value, forKey: "drive.linkIsPublic")
    }

    func setTelegramToken(_ token: String) {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            Keychain.delete(account: Self.telegramAccount)
        } else {
            Keychain.set(Data(trimmed.utf8), account: Self.telegramAccount)
        }
        hasTelegramToken = !trimmed.isEmpty
    }

    func setTelegramChatID(_ id: String) {
        telegramChatID = id.trimmingCharacters(in: .whitespacesAndNewlines)
        UserDefaults.standard.set(telegramChatID, forKey: "telegram.chatID")
    }

    func telegram() throws -> TelegramClient {
        guard let data = Keychain.get(account: Self.telegramAccount) else {
            throw TelegramError(message: "manca il token del bot")
        }
        return TelegramClient(token: String(decoding: data, as: UTF8.self))
    }

    // MARK: Coda

    func send(_ targets: [RecordingTarget], scope: Scope, notify: Bool) {
        guard google.isConnected else {
            outcome = Outcome(isError: true, text: DriveError.notConnected.localizedDescription)
            return
        }
        let new = targets.filter { !isPending($0) }
        queue += new.map { Job(target: $0, scope: scope, notify: notify) }
        guard worker == nil, !queue.isEmpty else { return }
        outcome = nil
        worker = Task { await run() }
    }

    func cancel() {
        queue.removeAll()
        worker?.cancel()
    }

    private func run() async {
        UIApplication.shared.isIdleTimerDisabled = true
        var background = UIBackgroundTaskIdentifier.invalid
        background = UIApplication.shared.beginBackgroundTask {
            UIApplication.shared.endBackgroundTask(background)
            background = .invalid
        }
        var sent: [String] = []
        var problems: [String] = []

        while !queue.isEmpty, !Task.isCancelled {
            let job = queue.removeFirst()
            current = job
            progress = 0
            let title = store.sketch(job.target)?.title ?? "Clip"
            do {
                try await deliver(job)
                sent.append(title)
            } catch {
                if Task.isCancelled { break }
                problems.append("\(title): \(error.localizedDescription)")
            }
        }

        if !sent.isEmpty, !Task.isCancelled {
            step = "Copia dell'archivio"
            do { try await backUp() } catch { problems.append("Copia dell'archivio: \(error.localizedDescription)") }
        }

        if Task.isCancelled {
            outcome = Outcome(isError: true, text: "Invio interrotto. I video già caricati restano su Drive.")
        } else if !problems.isEmpty {
            let done = sent.isEmpty ? "" : "Inviate: \(sent.joined(separator: ", ")).\n"
            outcome = Outcome(isError: true, text: done + problems.joined(separator: "\n"))
        } else {
            outcome = Outcome(isError: false, text: "Inviato: \(sent.joined(separator: ", "))")
        }

        current = nil
        step = ""
        worker = nil
        UIApplication.shared.isIdleTimerDisabled = false
        if background != .invalid { UIApplication.shared.endBackgroundTask(background) }
        // Aggiunte alla coda mentre si chiudeva il giro.
        if !queue.isEmpty { worker = Task { await run() } }
    }

    // MARK: Consegna

    private func deliver(_ job: Job) async throws {
        guard let project = store.project(job.target.projectID),
              let sketch = store.sketch(job.target) else { return }
        let clips = sketch.clips.filter { job.scope == .all || $0.isSelect }
        guard !clips.isEmpty else { throw ExportError.noClips }

        step = "Preparo le cartelle"
        let folder = try await prepareFolders(project: project, sketch: sketch, target: job.target)

        for (index, clip) in clips.enumerated() {
            step = "\(sketch.title) · video \(index + 1) di \(clips.count)"
            try await deliver(clip, of: sketch, target: job.target, folder: folder.id) { [weak self] fraction in
                await self?.report((Double(index) + fraction) / Double(clips.count))
            }
        }

        step = "Istruzioni per chi monta"
        let client = store.client(project.clientID)
        let text = DeliveryText.instructions(client: client, project: project, sketch: sketch, clips: clips)
        let notes = try await drive.putSmall(Data(text.utf8), id: sketch.driveNotesID,
                                             ciakID: "\(sketch.id.uuidString)-note", name: "ISTRUZIONI.txt",
                                             mimeType: "text/plain", parent: folder.id)
        if linkIsPublic { try await drive.allowAnyoneWithLink(folder.id) }

        store.editSketch(job.target) {
            $0.driveNotesID = notes.id
            $0.driveLink = folder.webViewLink ?? "https://drive.google.com/drive/folders/\(folder.id)"
            $0.sentAt = Date()
            if $0.status == .toShoot || $0.status == .shot { $0.status = .sent }
        }

        if job.notify {
            step = "Avviso su Telegram"
            do {
                try await notify(job.target)
            } catch {
                throw TelegramError(message: "i video sono su Drive, ma l'avviso non è partito. "
                                    + error.localizedDescription)
            }
        }
    }

    private func report(_ value: Double) {
        progress = value
        // La schermata di ripresa lo riattiva quando si chiude: qui lo schermo deve restare acceso.
        UIApplication.shared.isIdleTimerDisabled = true
    }

    private func prepareFolders(project: Project, sketch: Sketch,
                                target: RecordingTarget) async throws -> DriveFile {
        let defaults = UserDefaults.standard
        let root = try await drive.folder(id: defaults.string(forKey: "drive.rootID"),
                                          ciakID: "root", name: "Ciak", parent: nil)
        defaults.set(root.id, forKey: "drive.rootID")

        let clientFolder: DriveFile
        if let client = store.client(project.clientID) {
            clientFolder = try await drive.folder(id: client.driveFolderID, ciakID: client.id.uuidString,
                                                  name: client.name.fileSafe, parent: root.id)
            store.updateClient(client.id) { $0.driveFolderID = clientFolder.id }
        } else {
            clientFolder = try await drive.folder(id: nil, ciakID: "unassigned",
                                                  name: "Senza cliente", parent: root.id)
        }

        let day = try await drive.folder(id: project.driveFolderID, ciakID: project.id.uuidString,
                                         name: DeliveryText.dayName(project), parent: clientFolder.id)
        store.editProject(project.id) { $0.driveFolderID = day.id }

        let folder = try await drive.folder(id: sketch.driveFolderID, ciakID: sketch.id.uuidString,
                                            name: sketch.title.fileSafe, parent: day.id)
        store.editSketch(target) { $0.driveFolderID = folder.id }
        return folder
    }

    private func deliver(_ clip: Clip, of sketch: Sketch, target: RecordingTarget, folder: String,
                         progress: @escaping (Double) async -> Void) async throws {
        let name = DeliveryText.takeName(clip, sketch: sketch)
        let source = store.url(for: clip)
        let isLocal = store.hasLocalFile(clip)
        let localMD5 = isLocal ? try await Self.md5(of: source) : clip.driveMD5

        // Già su Drive e identico: basta sistemare nome e cartella.
        var remote: DriveFile?
        if let id = clip.driveFileID { remote = try await drive.file(id) }
        if remote == nil { remote = try await drive.find(ciakID: clip.id.uuidString) }
        if let remote, let localMD5, remote.md5Checksum == localMD5 {
            let aligned = try await drive.align(remote, name: name, parent: folder)
            store.editClip(clip.id, in: target) { $0.driveFileID = aligned.id; $0.driveMD5 = localMD5 }
            await progress(1)
            return
        }

        guard isLocal, let localMD5 else { throw ExportError.notOnPhone(1) }
        let mime = source.pathExtension.lowercased() == "mp4" ? "video/mp4" : "video/quicktime"
        let uploaded = try await drive.upload(source, ciakID: clip.id.uuidString, name: name,
                                              mimeType: mime, parent: folder, progress: progress)
        guard uploaded.md5Checksum == localMD5 else { throw DriveError.mismatch(name) }
        store.editClip(clip.id, in: target) { $0.driveFileID = uploaded.id; $0.driveMD5 = localMD5 }
    }

    func notify(_ target: RecordingTarget) async throws {
        guard let project = store.project(target.projectID), let sketch = store.sketch(target) else { return }
        guard !telegramChatID.isEmpty else { throw TelegramError(message: "manca la chat di destinazione") }
        let text = DeliveryText.telegram(client: store.client(project.clientID), project: project, sketch: sketch)
        try await telegram().sendMessage(text, to: telegramChatID)
    }

    // MARK: Spazio sul telefono

    /// Toglie dal telefono i video della clip, uno per uno, solo dopo aver ricontrollato
    /// che su Drive ci sia una copia identica. Restituisce i byte liberati.
    func freeSpace(_ target: RecordingTarget) async throws -> Int64 {
        guard google.isConnected else { throw DriveError.notConnected }
        var freed: Int64 = 0
        for clip in store.sketch(target)?.clips ?? [] {
            guard let id = clip.driveFileID, store.hasLocalFile(clip) else { continue }
            let local = try await Self.md5(of: store.url(for: clip))
            guard let remote = try await drive.file(id), remote.md5Checksum == local else { continue }
            try store.offload(clip.id, in: target)
            freed += clip.fileSize
        }
        return freed
    }

    func download(_ clip: Clip, in target: RecordingTarget) async throws {
        guard let id = clip.driveFileID else { throw ExportError.notOnPhone(1) }
        guard LibraryStore.availableBytes > clip.fileSize + 500_000_000 else {
            throw GoogleAuth.AuthError(message: "Spazio insufficiente sul telefono per scaricare il video.")
        }
        // Prima in una cartella temporanea: in archivio entra solo un file completo e verificato.
        let temporary = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(UUID().uuidString)-\(clip.fileName)")
        defer { try? FileManager.default.removeItem(at: temporary) }
        try await drive.download(id, to: temporary)
        guard try await Self.md5(of: temporary) == clip.driveMD5 else { throw DriveError.mismatch(clip.fileName) }
        if !store.hasLocalFile(clip) {
            try FileManager.default.moveItem(at: temporary, to: store.url(for: clip))
        }
        store.editClip(clip.id, in: target) { $0.isOffloaded = false }
    }

    nonisolated static func md5(of url: URL) async throws -> String {
        try await Task.detached(priority: .utility) {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            var hash = Insecure.MD5()
            while let chunk = try handle.read(upToCount: 4 * 1024 * 1024), !chunk.isEmpty {
                hash.update(data: chunk)
            }
            return hash.finalize().map { String(format: "%02x", $0) }.joined()
        }.value
    }

    // MARK: Copia dell'archivio

    /// In una cartella separata da quella dei video: contiene i pagamenti e non va condivisa.
    /// Ogni installazione ha il suo file, così un telefono nuovo e vuoto non sovrascrive la copia buona.
    func backUp() async throws {
        guard google.isConnected else { throw DriveError.notConnected }
        guard !store.isLoadBlocked else { return }
        let defaults = UserDefaults.standard
        let installation = defaults.string(forKey: "drive.installation") ?? UUID().uuidString
        defaults.set(installation, forKey: "drive.installation")

        let folder = try await drive.folder(id: nil, ciakID: "backup",
                                            name: "Ciak - Backup privato", parent: nil)
        _ = try await drive.putSmall(store.snapshot.encoded(), id: nil, ciakID: "backup-\(installation)",
                                     name: "archivio-\(Formatters.folderDay.string(from: Date())).json",
                                     mimeType: "application/json", parent: folder.id)
        lastBackup = Date()
        defaults.set(lastBackup, forKey: "drive.lastBackup")
    }

    /// Le copie disponibili, dalla più recente.
    func backups() async throws -> [DriveFile] {
        guard google.isConnected else { throw DriveError.notConnected }
        guard let folder = try await drive.find(ciakID: "backup") else { return [] }
        return try await drive.children(of: folder.id)
    }

    func restore(_ backup: DriveFile) async throws {
        let library = try LibraryFile.decode(await drive.data(backup.id))
        try store.replaceLibrary(with: library)
    }
}
