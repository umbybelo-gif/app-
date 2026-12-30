import AVFoundation
import Foundation
import Observation

/// Archivio locale: metadati in JSON, file video su disco.
/// La copia sul telefono è quella che comanda; Drive riceve solo ciò che si sceglie di inviare.
@Observable
final class LibraryStore {

    private(set) var clients: [Client] = []
    private(set) var projects: [Project] = []
    private(set) var appointments: [Appointment] = []
    private(set) var todos: [TodoItem] = []
    private(set) var workHours = WorkHours()
    private(set) var messages = MessageSettings()
    private(set) var portalDeletions: [PortalDeletion] = []
    var loadError: String?

    /// L'indice esiste ma non si legge. Finché è vero non si scrive e non si cancella nulla:
    /// salvare un elenco vuoto significherebbe perdere il riferimento a tutti i video.
    private(set) var isLoadBlocked = false

    // MARK: Percorsi

    static var documents: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }
    static var mediaDirectory: URL { documents.appendingPathComponent("Media", isDirectory: true) }
    static var finalsDirectory: URL { documents.appendingPathComponent("Finals", isDirectory: true) }
    static var clientsDirectory: URL { documents.appendingPathComponent("Clients", isDirectory: true) }
    static var thumbsDirectory: URL { documents.appendingPathComponent("Thumbs", isDirectory: true) }
    static var libraryFile: URL { documents.appendingPathComponent("library.json") }
    static var backupFile: URL { documents.appendingPathComponent("library.backup.json") }

    func url(for clip: Clip) -> URL {
        Self.mediaDirectory.appendingPathComponent(clip.fileName)
    }

    /// Nuovo URL di destinazione per una registrazione.
    func newRecordingURL(extension ext: String = "mov") -> URL {
        let name = "\(Formatters.fileStamp.string(from: Date()))_\(UUID().uuidString.prefix(6)).\(ext)"
        return Self.mediaDirectory.appendingPathComponent(name)
    }

    // MARK: Ciclo di vita

    init() {
        createDirectories()
        load()
    }

    private func createDirectories() {
        for dir in [Self.mediaDirectory, Self.finalsDirectory, Self.clientsDirectory, Self.thumbsDirectory] {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }

    private func load() {
        let fm = FileManager.default
        guard fm.fileExists(atPath: Self.libraryFile.path) else {
            // Nessun indice ma una copia di sicurezza: meglio chiedere che ripartire da zero.
            isLoadBlocked = fm.fileExists(atPath: Self.backupFile.path)
            if isLoadBlocked { loadError = "L'indice dell'archivio non c'è più, ma esiste una copia di sicurezza." }
            return
        }
        do {
            apply(try LibraryFile.decode(Data(contentsOf: Self.libraryFile)))
            isLoadBlocked = false
            loadError = nil
        } catch {
            isLoadBlocked = true
            loadError = "Impossibile leggere l'archivio: \(error.localizedDescription)"
        }
    }

    private func apply(_ file: LibraryFile) {
        clients = file.clients
        projects = file.projects
        portalDeletions = file.portalDeletions ?? []
        appointments = file.appointments ?? []
        todos = file.todos ?? []
        workHours = file.workHours ?? WorkHours()
        messages = file.messages ?? MessageSettings()
    }

    var snapshot: LibraryFile {
        LibraryFile(clients: clients, projects: projects, portalDeletions: portalDeletions,
                    appointments: appointments, todos: todos, workHours: workHours, messages: messages)
    }

    private func save() {
        guard !isLoadBlocked else { return }
        do {
            let data = try snapshot.encoded()
            // La versione precedente diventa la copia di sicurezza.
            if let previous = try? Data(contentsOf: Self.libraryFile) {
                try? previous.write(to: Self.backupFile, options: [.atomic, .completeFileProtectionUnlessOpen])
            }
            try data.write(to: Self.libraryFile, options: [.atomic, .completeFileProtectionUnlessOpen])
        } catch {
            loadError = "Impossibile salvare l'archivio: \(error.localizedDescription)"
        }
    }

    // MARK: Recupero

    func retryLoad() { load() }

    var hasLocalBackup: Bool { FileManager.default.fileExists(atPath: Self.backupFile.path) }

    /// Riparte dalla copia di sicurezza sul telefono.
    func restoreLocalBackup() throws {
        let file = try LibraryFile.decode(Data(contentsOf: Self.backupFile))
        try replaceLibrary(with: file)
    }

    /// Sostituisce l'archivio, conservando accanto quello attuale. I video non vengono toccati.
    func replaceLibrary(with file: LibraryFile) throws {
        try setAsideCurrentIndex()
        isLoadBlocked = false
        loadError = nil
        apply(file)
        // Con un archivio diverso il confronto precedente con il Calendario non vale più.
        UserDefaults.standard.set(true, forKey: "calendar.resetSync")
        refreshOffloaded()
        save()
    }

    /// Ultima spiaggia: indice vuoto, e tutti i video trovati finiscono in una giornata di recupero.
    @MainActor
    func rebuildFromVideos() async throws {
        try replaceLibrary(with: LibraryFile())
        _ = await reconcile()
    }

    private func setAsideCurrentIndex() throws {
        guard FileManager.default.fileExists(atPath: Self.libraryFile.path) else { return }
        let name = "library-\(Formatters.fileStamp.string(from: Date()))-\(UUID().uuidString.prefix(4)).json"
        try FileManager.default.copyItem(at: Self.libraryFile,
                                         to: Self.documents.appendingPathComponent(name))
    }

    /// Allinea il segno "solo su Drive" a ciò che c'è davvero sul telefono.
    private func refreshOffloaded() {
        for p in projects.indices {
            for s in projects[p].sketches.indices {
                for c in projects[p].sketches[s].clips.indices {
                    let clip = projects[p].sketches[s].clips[c]
                    projects[p].sketches[s].clips[c].isOffloaded = clip.driveFileID != nil && !hasLocalFile(clip)
                }
            }
        }
    }

    func hasLocalFile(_ clip: Clip) -> Bool {
        FileManager.default.fileExists(atPath: url(for: clip).path)
    }

    // MARK: Accesso

    func project(_ id: UUID) -> Project? { projects.first { $0.id == id } }

    func sketch(_ target: RecordingTarget) -> Sketch? {
        project(target.projectID)?.sketches.first { $0.id == target.sketchID }
    }

    private func indexes(for target: RecordingTarget) -> (Int, Int)? {
        guard let p = projects.firstIndex(where: { $0.id == target.projectID }),
              let s = projects[p].sketches.firstIndex(where: { $0.id == target.sketchID })
        else { return nil }
        return (p, s)
    }

    // MARK: Clienti

    func client(_ id: UUID?) -> Client? {
        guard let id else { return nil }
        return clients.first { $0.id == id }
    }

    /// Giornate di un cliente, dalla più recente. Con nil, quelle senza cliente.
    func projects(of clientID: UUID?) -> [Project] {
        projects
            .filter { project in
                guard let clientID else { return client(project.clientID) == nil }
                return project.clientID == clientID
            }
            .sorted { $0.shootDate > $1.shootDate }
    }

    @discardableResult
    func addClient(_ draft: Client) -> Client {
        var client = draft
        client.colorIndex = clients.count % ProjectPalette.colors.count
        clients.insert(client, at: 0)
        save()
        return client
    }

    func updateClient(_ id: UUID, _ change: (inout Client) -> Void) {
        guard let i = clients.firstIndex(where: { $0.id == id }) else { return }
        change(&clients[i])
        save()
    }

    /// Elimina la scheda e i suoi pacchetti. Le giornate e i video restano, senza cliente.
    func deleteClient(_ id: UUID) {
        for i in projects.indices where projects[i].clientID == id { projects[i].clientID = nil }
        if let photo = client(id)?.photoFile { removePhoto(photo) }
        for i in appointments.indices where appointments[i].clientID == id { appointments[i].clientID = nil }
        for i in todos.indices where todos[i].clientID == id { todos[i].clientID = nil }
        clients.removeAll { $0.id == id }
        portalDeletions.append(PortalDeletion(kind: .client, id: id))
        save()
    }

    static func photoURL(_ name: String) -> URL { clientsDirectory.appendingPathComponent(name) }

    func removePhoto(_ name: String) { try? FileManager.default.removeItem(at: Self.photoURL(name)) }

    func editPackage(_ packageID: UUID, of clientID: UUID, _ change: (inout ServicePackage) -> Void) {
        updateClient(clientID) { client in
            guard let i = client.packages.firstIndex(where: { $0.id == packageID }) else { return }
            change(&client.packages[i])
            client.packages[i].payments.sort { $0.date > $1.date }
        }
    }

    func savePackage(_ package: ServicePackage, for clientID: UUID) {
        updateClient(clientID) { client in
            if let i = client.packages.firstIndex(where: { $0.id == package.id }) {
                client.packages[i] = package
            } else {
                client.packages.append(package)
            }
            client.packages.sort { $0.date > $1.date }
        }
    }

    func deletePackage(_ packageID: UUID, of clientID: UUID) {
        updateClient(clientID) { $0.packages.removeAll { $0.id == packageID } }
    }

    var totalDueCents: Int { clients.reduce(0) { $0 + $1.dueCents } }

    // MARK: Appuntamenti e cose da fare

    func saveAppointment(_ appointment: Appointment) {
        if let i = appointments.firstIndex(where: { $0.id == appointment.id }) {
            appointments[i] = appointment
        } else {
            appointments.append(appointment)
        }
        save()
    }

    // MARK: Modifiche arrivate dal Calendario dell'iPhone

    /// Riporta in Ciak un impegno com'è nel Calendario.
    func adopt(_ event: ExportedEvent, calendar: Calendar = .current) {
        guard let id = UUID(uuidString: String(event.key.dropFirst(4))) else { return }
        let minutes = max(Int(event.end.timeIntervalSince(event.start) / 60), 1)

        if event.key.hasPrefix("app-") {
            var item = appointments.first { $0.id == id } ?? Appointment(id: id, title: "", start: event.start)
            let title = CalendarSync.plainTitle(event.title, client: client(item.clientID)?.name)
            if !title.isEmpty || item.title.isEmpty { item.title = title.isEmpty ? "Impegno" : title }
            item.start = event.start
            item.isAllDay = event.isAllDay
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: event.start),
                                               to: calendar.startOfDay(for: event.end)).day ?? 0
            item.minutes = event.isAllDay ? (max(days, 0) + 1) * 1440 : minutes
            item.place = event.place
            item.isConfirmed = !event.title.hasSuffix(CalendarExport.tentativeMark)
            saveAppointment(item)
        } else if event.key.hasPrefix("set-") {
            editProject(id) { project in
                let title = CalendarSync.plainTitle(event.title, client: client(project.clientID)?.name)
                if !title.isEmpty { project.name = title }
                project.shootDate = event.start
                project.hasTime = !event.isAllDay
                if !event.isAllDay { project.minutes = minutes }
            }
        } else if let project = projects.first(where: { $0.sketches.contains { $0.id == id } }) {
            editSketch(RecordingTarget(projectID: project.id, sketchID: id)) { sketch in
                let title = CalendarSync.plainTitle(event.title, client: client(project.clientID)?.name)
                if !title.isEmpty { sketch.title = title }
                let old = calendar.dateComponents([.hour, .minute], from: sketch.publishAt ?? event.start)
                // Una pubblicazione ha sempre un'ora: se nel Calendario è di tutto il giorno, resta quella di prima.
                sketch.publishAt = event.isAllDay
                    ? calendar.date(bySettingHour: old.hour ?? 18, minute: old.minute ?? 0, second: 0, of: event.start)
                    : event.start
            }
        }
    }

    /// L'impegno è stato eliminato nel Calendario. I video non si cancellano mai da qui.
    func dropFromAgenda(_ key: String) {
        guard let id = UUID(uuidString: String(key.dropFirst(4))) else { return }
        if key.hasPrefix("app-") {
            deleteAppointment(id)
        } else if key.hasPrefix("set-") {
            editProject(id) { $0.isOffAgenda = true }
        } else if let project = projects.first(where: { $0.sketches.contains { $0.id == id } }) {
            editSketch(RecordingTarget(projectID: project.id, sketchID: id)) { $0.publishAt = nil }
        }
    }

    func setConfirmed(_ id: UUID, _ confirmed: Bool) {
        guard let i = appointments.firstIndex(where: { $0.id == id }) else { return }
        appointments[i].isConfirmed = confirmed
        save()
    }

    func setMessages(_ settings: MessageSettings) {
        messages = settings
        save()
    }

    func setWorkHours(_ hours: WorkHours) {
        workHours = hours
        save()
    }

    func deleteAppointment(_ id: UUID) {
        appointments.removeAll { $0.id == id }
        save()
    }

    func saveTodo(_ todo: TodoItem) {
        if let i = todos.firstIndex(where: { $0.id == todo.id }) { todos[i] = todo } else { todos.append(todo) }
        save()
    }

    func toggleTodo(_ id: UUID) {
        guard let i = todos.firstIndex(where: { $0.id == id }) else { return }
        todos[i].doneAt = todos[i].doneAt == nil ? Date() : nil
        save()
    }

    func deleteTodo(_ id: UUID) {
        todos.removeAll { $0.id == id }
        save()
    }

    func deleteCompletedTodos() {
        todos.removeAll { $0.isDone }
        save()
    }

    /// Mette in calendario un contenuto prima ancora di girarlo.
    func planRelease(title: String, clientID: UUID?, date: Date, platform: String) {
        let folder = projects.first { $0.isPlanning && $0.clientID == clientID }
            ?? addProject(name: "Contenuti programmati", clientID: clientID)
        editProject(folder.id) {
            $0.isPlanning = true
            $0.sketches.insert(Sketch(title: title, publishAt: date, platform: platform), at: 0)
        }
    }

    /// Sposta una clip, con riprese e programmazione, in un'altra giornata.
    func moveSketch(_ target: RecordingTarget, to projectID: UUID) {
        guard target.projectID != projectID, let (p, s) = indexes(for: target),
              let destination = projects.firstIndex(where: { $0.id == projectID }) else { return }
        let sketch = projects[p].sketches.remove(at: s)
        projects[destination].sketches.insert(sketch, at: 0)
        save()
    }

    // MARK: Progetti

    @discardableResult
    func addProject(name: String, clientID: UUID? = nil, shootDate: Date = Date()) -> Project {
        let project = Project(name: name.isEmpty ? "Giornata" : name,
                              colorIndex: client(clientID)?.colorIndex
                                  ?? projects.count % ProjectPalette.colors.count,
                              clientID: clientID,
                              shootDate: shootDate)
        projects.insert(project, at: 0)
        save()
        return project
    }

    func updateProject(_ id: UUID, name: String? = nil, notes: String? = nil,
                       colorIndex: Int? = nil, isArchived: Bool? = nil) {
        guard let i = projects.firstIndex(where: { $0.id == id }) else { return }
        if let name { projects[i].name = name }
        if let notes { projects[i].notes = notes }
        if let colorIndex { projects[i].colorIndex = colorIndex }
        if let isArchived { projects[i].isArchived = isArchived }
        save()
    }

    func editProject(_ id: UUID, _ change: (inout Project) -> Void) {
        guard let i = projects.firstIndex(where: { $0.id == id }) else { return }
        change(&projects[i])
        save()
    }

    /// Elimina il progetto e tutti i file video contenuti.
    func deleteProject(_ id: UUID) {
        guard let i = projects.firstIndex(where: { $0.id == id }) else { return }
        for sketch in projects[i].sketches {
            for clip in sketch.clips { removeFiles(for: clip) }
            discardOutput(of: sketch)
        }
        projects.remove(at: i)
        save()
    }

    // MARK: Sketch

    @discardableResult
    func addSketch(to projectID: UUID, title: String) -> Sketch? {
        guard let i = projects.firstIndex(where: { $0.id == projectID }) else { return nil }
        let sketch = Sketch(title: title.isEmpty ? "Nuova clip" : title)
        projects[i].sketches.insert(sketch, at: 0)
        save()
        return sketch
    }

    /// Lista delle clip da girare: un titolo per riga, nell'ordine scritto.
    func addSketches(to projectID: UUID, titles: String) {
        let sketches = titles.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .map { Sketch(title: $0) }
        guard !sketches.isEmpty else { return }
        editProject(projectID) { $0.sketches.append(contentsOf: sketches) }
    }

    func editSketch(_ target: RecordingTarget, _ change: (inout Sketch) -> Void) {
        guard let (p, s) = indexes(for: target) else { return }
        change(&projects[p].sketches[s])
        save()
    }

    func editClip(_ clipID: UUID, in target: RecordingTarget, _ change: (inout Clip) -> Void) {
        guard let (p, s) = indexes(for: target),
              let c = projects[p].sketches[s].clips.firstIndex(where: { $0.id == clipID })
        else { return }
        change(&projects[p].sketches[s].clips[c])
        save()
    }

    func updateSketch(_ target: RecordingTarget, title: String? = nil, notes: String? = nil,
                      script: String? = nil, status: SketchStatus? = nil) {
        guard let (p, s) = indexes(for: target) else { return }
        if let title { projects[p].sketches[s].title = title }
        if let notes { projects[p].sketches[s].notes = notes }
        if let script { projects[p].sketches[s].script = script }
        if let status { projects[p].sketches[s].status = status }
        save()
    }

    func deleteSketch(_ target: RecordingTarget) {
        guard let (p, s) = indexes(for: target) else { return }
        for clip in projects[p].sketches[s].clips { removeFiles(for: clip) }
        discardOutput(of: projects[p].sketches[s])
        projects[p].sketches.remove(at: s)
        save()
    }

    func moveSketches(in projectID: UUID, from offsets: IndexSet, to destination: Int) {
        guard let p = projects.firstIndex(where: { $0.id == projectID }) else { return }
        projects[p].sketches.move(fromOffsets: offsets, toOffset: destination)
        save()
    }

    // MARK: Clip

    /// Registra su disco una clip appena girata leggendone i metadati reali dal file.
    @MainActor
    func addClip(fileURL: URL, to target: RecordingTarget,
                 metadata: CaptureMetadata, isImported: Bool = false) async {

        let asset = AVURLAsset(url: fileURL)
        var duration: Double = 0
        var size = CGSize.zero
        var fps: Double = metadata.fps

        if let d = try? await asset.load(.duration) { duration = CMTimeGetSeconds(d) }
        if let track = try? await asset.loadTracks(withMediaType: .video).first {
            if let natural = try? await track.load(.naturalSize),
               let transform = try? await track.load(.preferredTransform) {
                size = natural.applying(transform)
            }
            if let rate = try? await track.load(.nominalFrameRate), rate > 0 { fps = Double(rate) }
        }

        let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path)
        let bytes = (attrs?[.size] as? NSNumber)?.int64Value ?? 0

        // Da cercare qui e non prima: durante la lettura del file l'elenco può essere cambiato.
        guard let (p, s) = indexes(for: target) else { return }

        let clip = Clip(fileName: fileURL.lastPathComponent,
                        duration: duration,
                        width: Int(abs(size.width)),
                        height: Int(abs(size.height)),
                        fps: fps,
                        codec: metadata.codec,
                        colorMode: metadata.colorMode,
                        stabilization: metadata.stabilization,
                        lens: metadata.lens,
                        fileSize: bytes,
                        take: projects[p].sketches[s].nextTake,
                        isImported: isImported)

        projects[p].sketches[s].clips.append(clip)
        if projects[p].sketches[s].status == .toShoot { projects[p].sketches[s].status = .shot }
        save()
    }

    /// Aggiunge allo sketch un video già esistente (da Foto o da File),
    /// copiandolo nell'archivio dell'app così resta disponibile anche se l'originale sparisce.
    @MainActor
    func importVideo(from sourceURL: URL, to target: RecordingTarget,
                     securityScoped: Bool = false) async throws {
        var accessing = false
        if securityScoped { accessing = sourceURL.startAccessingSecurityScopedResource() }
        defer { if accessing { sourceURL.stopAccessingSecurityScopedResource() } }

        let ext = sourceURL.pathExtension.isEmpty ? "mov" : sourceURL.pathExtension
        let destination = newRecordingURL(extension: ext)
        try FileManager.default.copyItem(at: sourceURL, to: destination)

        let metadata = await CaptureMetadata.read(from: destination)
        await addClip(fileURL: destination, to: target, metadata: metadata, isImported: true)
    }

    func updateClip(_ clipID: UUID, in target: RecordingTarget,
                    note: String? = nil, isSelect: Bool? = nil) {
        guard let (p, s) = indexes(for: target),
              let c = projects[p].sketches[s].clips.firstIndex(where: { $0.id == clipID })
        else { return }
        if let note { projects[p].sketches[s].clips[c].note = note }
        if let isSelect { projects[p].sketches[s].clips[c].isSelect = isSelect }
        save()
    }

    func deleteClip(_ clipID: UUID, in target: RecordingTarget) {
        guard let (p, s) = indexes(for: target),
              let c = projects[p].sketches[s].clips.firstIndex(where: { $0.id == clipID })
        else { return }
        removeFiles(for: projects[p].sketches[s].clips[c])
        projects[p].sketches[s].clips.remove(at: c)
        save()
    }

    /// Sposta una clip in un altro sketch senza toccare il file su disco.
    func moveClip(_ clipID: UUID, from source: RecordingTarget, to destination: RecordingTarget) {
        guard source != destination,
              let (p, s) = indexes(for: source),
              let c = projects[p].sketches[s].clips.firstIndex(where: { $0.id == clipID }),
              let (dp, ds) = indexes(for: destination)
        else { return }
        var clip = projects[p].sketches[s].clips.remove(at: c)
        clip.take = projects[dp].sketches[ds].nextTake
        projects[dp].sketches[ds].clips.append(clip)
        save()
    }

    func moveClips(in target: RecordingTarget, from offsets: IndexSet, to destination: Int) {
        guard let (p, s) = indexes(for: target) else { return }
        projects[p].sketches[s].clips.move(fromOffsets: offsets, toOffset: destination)
        save()
    }

    private func removeFiles(for clip: Clip) {
        try? FileManager.default.removeItem(at: url(for: clip))
        try? FileManager.default.removeItem(at: Thumbnailer.cacheURL(for: clip.id))
    }

    // MARK: Contenuto finale e portale

    static func finalURL(_ name: String) -> URL { finalsDirectory.appendingPathComponent(name) }

    /// Copia il video montato nell'archivio. Il precedente viene sostituito.
    func setFinal(from source: URL, for target: RecordingTarget) throws {
        guard let old = sketch(target) else { return }
        let ext = source.pathExtension.isEmpty ? "mov" : source.pathExtension
        let name = "\(UUID().uuidString).\(ext)"
        try FileManager.default.copyItem(at: source, to: Self.finalURL(name))
        editSketch(target) { $0.finalFile = name }
        if let previous = old.finalFile { try? FileManager.default.removeItem(at: Self.finalURL(previous)) }
    }

    func removeFinal(of target: RecordingTarget) {
        guard let name = sketch(target)?.finalFile else { return }
        editSketch(target) { $0.finalFile = nil }
        try? FileManager.default.removeItem(at: Self.finalURL(name))
    }

    /// Una clip eliminata qui deve sparire anche dal portale.
    private func discardOutput(of sketch: Sketch) {
        if let name = sketch.finalFile { try? FileManager.default.removeItem(at: Self.finalURL(name)) }
        if sketch.isOnPortal || sketch.portal != nil {
            portalDeletions.append(PortalDeletion(kind: .post, id: sketch.id, previewPath: sketch.portal?.previewPath))
        }
    }

    func portalDeleted(_ deletion: PortalDeletion) {
        portalDeletions.removeAll { $0 == deletion }
        save()
    }

    /// Aggiorna le risposte dei clienti; salva solo se è cambiato qualcosa.
    func setFeedback(_ all: [UUID: [PortalFeedback]]) {
        var changed = false
        for p in projects.indices {
            for s in projects[p].sketches.indices where projects[p].sketches[s].portal != nil {
                let new = all[projects[p].sketches[s].id] ?? []
                if projects[p].sketches[s].feedback != new {
                    projects[p].sketches[s].feedback = new
                    changed = true
                }
            }
        }
        if changed { save() }
    }

    // MARK: Statistiche

    var totalClips: Int { projects.reduce(0) { $0 + $1.clipCount } }

    var usedBytes: Int64 {
        projects.reduce(0) { acc, p in
            acc + p.sketches.reduce(0) { $0 + $1.clips.reduce(0) { $0 + ($1.isOffloaded ? 0 : $1.fileSize) } }
        }
    }

    /// Toglie dal telefono un video già verificato su Drive. La scheda e la miniatura restano.
    func offload(_ clipID: UUID, in target: RecordingTarget) throws {
        guard let clip = sketch(target)?.clips.first(where: { $0.id == clipID }) else { return }
        if hasLocalFile(clip) { try FileManager.default.removeItem(at: url(for: clip)) }
        editClip(clipID, in: target) { $0.isOffloaded = true }
    }

    /// Spazio libero utile sul dispositivo.
    static var availableBytes: Int64 {
        let values = try? documents.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage ?? 0
    }

    /// Rimette d'accordo elenco e file, senza mai cancellare video:
    /// quelli senza scheda vengono raccolti in una giornata "Riprese recuperate".
    @MainActor
    func reconcile() async -> (removedEntries: Int, recovered: Int) {
        guard !isLoadBlocked,
              let files = try? FileManager.default.contentsOfDirectory(at: Self.mediaDirectory,
                                                                       includingPropertiesForKeys: nil)
        else { return (0, 0) }

        refreshOffloaded()
        let present = Set(files.map(\.lastPathComponent))
        var known = Set<String>()
        var removed = 0

        for p in projects.indices {
            for s in projects[p].sketches.indices {
                let before = projects[p].sketches[s].clips.count
                projects[p].sketches[s].clips.removeAll { !present.contains($0.fileName) && $0.driveFileID == nil }
                removed += before - projects[p].sketches[s].clips.count
                for clip in projects[p].sketches[s].clips { known.insert(clip.fileName) }
            }
        }
        save()

        let orphans = files
            .filter { !known.contains($0.lastPathComponent) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        guard !orphans.isEmpty else { return (removed, 0) }

        let day = addProject(name: "Riprese recuperate")
        guard let sketch = addSketch(to: day.id, title: "Da riordinare") else { return (removed, 0) }
        let target = RecordingTarget(projectID: day.id, sketchID: sketch.id)
        for file in orphans {
            await addClip(fileURL: file, to: target, metadata: CaptureMetadata.read(from: file))
        }
        return (removed, orphans.count)
    }
}

/// Metadati tecnici noti al momento dello scatto (li completa poi il file reale).
struct CaptureMetadata {
    var codec: String = ""
    var colorMode: String = ""
    var stabilization: String = ""
    var lens: String = ""
    var fps: Double = 0
}

enum ProjectPalette {
    static let colors: [String] = ["E98A6B", "8FC1B5", "A9B8E8", "D9A5C9", "C5CF7A", "D8B58A"]
    static func hex(_ index: Int) -> String { colors[((index % colors.count) + colors.count) % colors.count] }
}
