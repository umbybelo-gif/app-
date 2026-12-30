import CoreGraphics
import Foundation

// MARK: - Clip

/// Una singola registrazione. Il file vive in Documents/Media/<fileName>.
struct Clip: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var fileName: String
    var createdAt: Date = Date()
    var duration: Double = 0
    var width: Int = 0
    var height: Int = 0
    var fps: Double = 0
    var codec: String = ""
    var colorMode: String = ""
    var stabilization: String = ""
    var lens: String = ""
    var fileSize: Int64 = 0
    var take: Int = 1
    /// Ciak buono: la ripresa che userai nel montaggio.
    var isSelect: Bool = false
    var note: String = ""
    /// Vero per i video aggiunti da Foto o da File invece che girati nell'app.
    var isImported: Bool = false
    /// Copia su Google Drive, con l'impronta del file per verificarla.
    var driveFileID: String? = nil
    var driveMD5: String? = nil
    /// Vero quando il video è stato tolto dal telefono e resta solo su Drive.
    var isOffloaded: Bool = false

    enum CodingKeys: String, CodingKey {
        case id, fileName, createdAt, duration, width, height, fps
        case codec, colorMode, stabilization, lens, fileSize, take, isSelect, note, isImported
        case driveFileID, driveMD5, isOffloaded
    }

    var resolutionLabel: String {
        guard width > 0, height > 0 else { return "—" }
        let long = max(width, height), short = min(width, height)
        switch (long, short) {
        case (3840, 2160): return "4K"
        case (1920, 1080): return "1080p"
        case (1280, 720): return "720p"
        default: return "\(long)×\(short)"
        }
    }

    var originLabel: String { isImported ? "Importato" : "Girato con Ciak" }

    /// Proporzione reale del girato, limitata perché un formato estremo
    /// non sfondi i riquadri. Serve a mostrare i verticali come verticali.
    var aspectRatio: CGFloat {
        guard width > 0, height > 0 else { return 16.0 / 9.0 }
        return min(max(CGFloat(width) / CGFloat(height), 0.5), 2.0)
    }

    var isPortrait: Bool { height > width }

    /// Larghezza di una copertina di altezza fissa, coerente con il girato.
    func coverWidth(height: CGFloat) -> CGFloat { (height * aspectRatio).rounded() }

    var durationLabel: String { Formatters.duration(duration) }
    var sizeLabel: String { Formatters.bytes(fileSize) }

    /// Riassunto tecnico da mostrare sotto la clip.
    var technicalSummary: String {
        var parts: [String] = [resolutionLabel]
        if fps > 0 { parts.append("\(Int(fps.rounded())) fps") }
        if !codec.isEmpty { parts.append(codec) }
        if !colorMode.isEmpty && colorMode != "SDR" { parts.append(colorMode) }
        return parts.joined(separator: " · ")
    }
}

extension Clip {
    /// Decodifica tollerante: un archivio scritto da una versione precedente
    /// dell'app resta leggibile anche quando si aggiungono nuovi campi.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        fileName = try c.decode(String.self, forKey: .fileName)
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        duration = try c.decodeIfPresent(Double.self, forKey: .duration) ?? 0
        width = try c.decodeIfPresent(Int.self, forKey: .width) ?? 0
        height = try c.decodeIfPresent(Int.self, forKey: .height) ?? 0
        fps = try c.decodeIfPresent(Double.self, forKey: .fps) ?? 0
        codec = try c.decodeIfPresent(String.self, forKey: .codec) ?? ""
        colorMode = try c.decodeIfPresent(String.self, forKey: .colorMode) ?? ""
        stabilization = try c.decodeIfPresent(String.self, forKey: .stabilization) ?? ""
        lens = try c.decodeIfPresent(String.self, forKey: .lens) ?? ""
        fileSize = try c.decodeIfPresent(Int64.self, forKey: .fileSize) ?? 0
        take = try c.decodeIfPresent(Int.self, forKey: .take) ?? 1
        isSelect = try c.decodeIfPresent(Bool.self, forKey: .isSelect) ?? false
        note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
        isImported = try c.decodeIfPresent(Bool.self, forKey: .isImported) ?? false
        driveFileID = try c.decodeIfPresent(String.self, forKey: .driveFileID)
        driveMD5 = try c.decodeIfPresent(String.self, forKey: .driveMD5)
        isOffloaded = try c.decodeIfPresent(Bool.self, forKey: .isOffloaded) ?? false
    }
}

// MARK: - Stato di lavorazione

enum SketchStatus: String, Codable, CaseIterable, Identifiable {
    case toShoot, shot, sent, editing, delivered, published
    var id: String { rawValue }

    var label: String {
        switch self {
        case .toShoot: return "Da girare"
        case .shot: return "Girata"
        case .sent: return "Inviata"
        case .editing: return "In montaggio"
        case .delivered: return "Consegnata"
        case .published: return "Pubblicata"
        }
    }

    var icon: String {
        switch self {
        case .toShoot: return "circle.dashed"
        case .shot: return "video.fill"
        case .sent: return "paperplane.fill"
        case .editing: return "scissors"
        case .delivered: return "checkmark"
        case .published: return "globe"
        }
    }
}

// MARK: - Portale clienti

struct PortalRecord: Codable, Hashable {
    /// Riassunto dell'ultimo invio: se cambia, il portale va aggiornato.
    var digest: String
    var version: Int
    var previewPath: String?
    var finalFile: String?
}

struct PortalFeedback: Codable, Hashable, Identifiable {
    var id: UUID
    var version: Int
    var isApproval: Bool
    var comment: String
    var author: String
    var date: Date
}

/// Qualcosa da togliere dal portale. Resta in lista finché il server non conferma.
struct PortalDeletion: Codable, Hashable {
    enum Kind: String, Codable { case post, client }
    var kind: Kind
    var id: UUID
    var previewPath: String?
}

// MARK: - Sketch

/// Nell'interfaccia è la "clip": il video finito che nascerà da più riprese.
struct Sketch: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var title: String
    var notes: String = ""
    var script: String = ""
    var createdAt: Date = Date()
    var status: SketchStatus = .toShoot
    var clips: [Clip] = []
    var driveFolderID: String? = nil
    var driveNotesID: String? = nil
    var driveLink: String? = nil
    var sentAt: Date? = nil

    // Programmazione e portale clienti.
    var publishAt: Date? = nil
    var platform: String = ""
    var caption: String = ""
    /// Il video montato, in Documents/Finals.
    var finalFile: String? = nil
    var isOnPortal: Bool = false
    /// Ciò che il portale ha davvero in questo momento. Nil se il contenuto non è online.
    var portal: PortalRecord? = nil
    var feedback: [PortalFeedback] = []

    enum CodingKeys: String, CodingKey {
        case id, title, notes, script, createdAt, status, clips
        case driveFolderID, driveNotesID, driveLink, sentAt
        case publishAt, platform, caption, finalFile, isOnPortal, portal, feedback
    }

    /// La risposta del cliente alla versione che è online adesso.
    var currentAnswer: PortalFeedback? {
        guard let portal else { return nil }
        return feedback.filter { $0.version == portal.version }.max { $0.date < $1.date }
    }

    var totalDuration: Double { clips.reduce(0) { $0 + $1.duration } }
    var selectsCount: Int { clips.filter(\.isSelect).count }
    var nextTake: Int { (clips.map(\.take).max() ?? 0) + 1 }
}

extension Sketch {
    private enum LegacyKeys: String, CodingKey { case isDone }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        title = try c.decode(String.self, forKey: .title)
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        script = try c.decodeIfPresent(String.self, forKey: .script) ?? ""
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        let takes = try c.decodeIfPresent([Clip].self, forKey: .clips) ?? []
        clips = takes
        driveFolderID = try c.decodeIfPresent(String.self, forKey: .driveFolderID)
        driveNotesID = try c.decodeIfPresent(String.self, forKey: .driveNotesID)
        driveLink = try c.decodeIfPresent(String.self, forKey: .driveLink)
        sentAt = try c.decodeIfPresent(Date.self, forKey: .sentAt)
        publishAt = try c.decodeIfPresent(Date.self, forKey: .publishAt)
        platform = try c.decodeIfPresent(String.self, forKey: .platform) ?? ""
        caption = try c.decodeIfPresent(String.self, forKey: .caption) ?? ""
        finalFile = try c.decodeIfPresent(String.self, forKey: .finalFile)
        isOnPortal = try c.decodeIfPresent(Bool.self, forKey: .isOnPortal) ?? false
        portal = try c.decodeIfPresent(PortalRecord.self, forKey: .portal)
        feedback = try c.decodeIfPresent([PortalFeedback].self, forKey: .feedback) ?? []

        if let saved = try c.decodeIfPresent(SketchStatus.self, forKey: .status) {
            status = saved
        } else {
            // Archivi precedenti: esisteva solo "completato sì/no".
            let legacy = try decoder.container(keyedBy: LegacyKeys.self)
            let wasDone = try legacy.decodeIfPresent(Bool.self, forKey: .isDone) ?? false
            status = wasDone ? .delivered : (takes.isEmpty ? .toShoot : .shot)
        }
    }
}

// MARK: - Project

/// Nell'interfaccia è la "giornata" di riprese di un cliente.
struct Project: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var name: String
    var notes: String = ""
    var createdAt: Date = Date()
    var colorIndex: Int = 0
    var isArchived: Bool = false
    var sketches: [Sketch] = []
    var clientID: UUID? = nil
    var shootDate: Date = Date()
    /// Vero se conta anche l'ora di `shootDate`.
    var hasTime: Bool = false
    /// Durata prevista, quando c'è un orario.
    var minutes: Int = 240
    /// Tolta dal calendario: resta tra le giornate del cliente, con i suoi video, ma non in agenda.
    var isOffAgenda: Bool = false
    /// Raccoglitore di contenuti programmati e non ancora girati: non è una vera giornata.
    var isPlanning: Bool = false
    var driveFolderID: String? = nil

    enum CodingKeys: String, CodingKey {
        case id, name, notes, createdAt, colorIndex, isArchived, sketches
        case clientID, shootDate, hasTime, minutes, isOffAgenda, isPlanning, driveFolderID
    }

    var clipCount: Int { sketches.reduce(0) { $0 + $1.clips.count } }
    var totalDuration: Double { sketches.reduce(0) { $0 + $1.totalDuration } }
    var toShootCount: Int { sketches.filter { $0.status == .toShoot }.count }
}

extension Project {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decode(String.self, forKey: .name)
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        let created = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        createdAt = created
        colorIndex = try c.decodeIfPresent(Int.self, forKey: .colorIndex) ?? 0
        isArchived = try c.decodeIfPresent(Bool.self, forKey: .isArchived) ?? false
        sketches = try c.decodeIfPresent([Sketch].self, forKey: .sketches) ?? []
        clientID = try c.decodeIfPresent(UUID.self, forKey: .clientID)
        shootDate = try c.decodeIfPresent(Date.self, forKey: .shootDate) ?? created
        hasTime = try c.decodeIfPresent(Bool.self, forKey: .hasTime) ?? false
        minutes = try c.decodeIfPresent(Int.self, forKey: .minutes) ?? 240
        isOffAgenda = try c.decodeIfPresent(Bool.self, forKey: .isOffAgenda) ?? false
        isPlanning = try c.decodeIfPresent(Bool.self, forKey: .isPlanning) ?? false
        driveFolderID = try c.decodeIfPresent(String.self, forKey: .driveFolderID)
    }
}

// MARK: - Cliente e pacchetti

enum PaymentMethod: String, Codable, CaseIterable, Identifiable {
    case transfer, cash, card, paypal, other
    var id: String { rawValue }

    var label: String {
        switch self {
        case .transfer: return "Bonifico"
        case .cash: return "Contanti"
        case .card: return "Carta"
        case .paypal: return "PayPal"
        case .other: return "Altro"
        }
    }
}

struct Payment: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var amountCents: Int
    var date: Date = Date()
    var method: PaymentMethod = .transfer
    var note: String = ""
}

enum PackageStatus {
    case paid, partial, unpaid, overdue

    var label: String {
        switch self {
        case .paid: return "Saldato"
        case .partial: return "Acconto"
        case .unpaid: return "Da pagare"
        case .overdue: return "Scaduto"
        }
    }
}

/// Un pacchetto venduto al cliente, con acconti e saldo. Solo un promemoria: niente fatture.
struct ServicePackage: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var title: String
    var details: String = ""
    /// Quanti contenuti comprende. Zero se non è un pacchetto a numero.
    var contentCount: Int = 0
    /// In centesimi: con i decimali i totali accumulerebbero errori.
    var amountCents: Int = 0
    var date: Date = Date()
    var dueDate: Date? = nil
    var payments: [Payment] = []

    enum CodingKeys: String, CodingKey {
        case id, title, details, contentCount, amountCents, date, dueDate, payments
    }

    var paidCents: Int { payments.reduce(0) { $0 + $1.amountCents } }
    var dueCents: Int { max(amountCents - paidCents, 0) }
    var isPaid: Bool { dueCents == 0 }

    /// Una scadenza vale fino alla fine del suo giorno.
    func status(on day: Date = Date()) -> PackageStatus {
        if isPaid { return .paid }
        if let dueDate, Calendar.current.startOfDay(for: dueDate) < Calendar.current.startOfDay(for: day) {
            return .overdue
        }
        return payments.isEmpty ? .unpaid : .partial
    }

    /// Lo stesso pacchetto, da pagare, spostato avanti di un mese.
    func nextMonth() -> ServicePackage {
        func shift(_ date: Date) -> Date { Calendar.current.date(byAdding: .month, value: 1, to: date) ?? date }
        return ServicePackage(title: title, details: details, contentCount: contentCount,
                              amountCents: amountCents, date: shift(date), dueDate: dueDate.map(shift))
    }
}

extension ServicePackage {
    private enum LegacyKeys: String, CodingKey { case paidAt }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        title = try c.decode(String.self, forKey: .title)
        details = try c.decodeIfPresent(String.self, forKey: .details) ?? ""
        contentCount = try c.decodeIfPresent(Int.self, forKey: .contentCount) ?? 0
        let amount = try c.decodeIfPresent(Int.self, forKey: .amountCents) ?? 0
        amountCents = amount
        date = try c.decodeIfPresent(Date.self, forKey: .date) ?? Date()
        dueDate = try c.decodeIfPresent(Date.self, forKey: .dueDate)
        payments = try c.decodeIfPresent([Payment].self, forKey: .payments) ?? []

        // Prima c'era solo "pagato il": diventa un unico pagamento dell'intero importo.
        let legacy = try decoder.container(keyedBy: LegacyKeys.self)
        if payments.isEmpty, amount > 0, let paidAt = try legacy.decodeIfPresent(Date.self, forKey: .paidAt) {
            payments = [Payment(amountCents: amount, date: paidAt, method: .other)]
        }
    }
}

struct Client: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var name: String
    var person: String = ""
    var sector: String = ""
    var phone: String = ""
    var email: String = ""
    var address: String = ""
    var instagram: String = ""
    var tiktok: String = ""
    var website: String = ""
    var notes: String = ""
    /// Nome del file in Documents/Clients.
    var photoFile: String? = nil
    var createdAt: Date = Date()
    var colorIndex: Int = 0
    var isArchived: Bool = false
    var packages: [ServicePackage] = []
    var driveFolderID: String? = nil

    enum CodingKeys: String, CodingKey {
        case id, name, person, sector, phone, email, address, instagram, tiktok, website, notes
        case photoFile, createdAt, colorIndex, isArchived, packages, driveFolderID
    }

    var dueCents: Int { packages.reduce(0) { $0 + $1.dueCents } }
    var hasOverdue: Bool { packages.contains { $0.status() == .overdue } }
}

extension Client {
    private enum LegacyKeys: String, CodingKey { case contact }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys) throws -> String { try c.decodeIfPresent(String.self, forKey: key) ?? "" }
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decode(String.self, forKey: .name)
        person = try text(.person)
        sector = try text(.sector)
        phone = try text(.phone)
        email = try text(.email)
        address = try text(.address)
        instagram = try text(.instagram)
        tiktok = try text(.tiktok)
        website = try text(.website)
        notes = try text(.notes)
        photoFile = try c.decodeIfPresent(String.self, forKey: .photoFile)
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        colorIndex = try c.decodeIfPresent(Int.self, forKey: .colorIndex) ?? 0
        isArchived = try c.decodeIfPresent(Bool.self, forKey: .isArchived) ?? false
        packages = try c.decodeIfPresent([ServicePackage].self, forKey: .packages) ?? []
        driveFolderID = try c.decodeIfPresent(String.self, forKey: .driveFolderID)

        let legacy = try decoder.container(keyedBy: LegacyKeys.self)
        if let contact = try legacy.decodeIfPresent(String.self, forKey: .contact) { adopt(contact) }
    }

    /// Smista il vecchio campo unico "contatto". Ciò che non si riconosce finisce nelle note, mai perso.
    private mutating func adopt(_ contact: String) {
        let parts = contact.components(separatedBy: CharacterSet(charactersIn: ",;\n"))
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        for part in parts {
            let digits = part.filter(\.isNumber).count
            if email.isEmpty, part.contains("@"), !part.hasPrefix("@"), part.contains("."), !part.contains(" ") {
                email = part
            } else if instagram.isEmpty, part.hasPrefix("@") || part.contains("instagram.com"),
                      let handle = ContactLink.handle(part) {
                instagram = handle
            } else if phone.isEmpty, digits >= 6, part.allSatisfy({ $0.isNumber || " +-/().".contains($0) }) {
                phone = part
            } else {
                notes += (notes.isEmpty ? "" : "\n") + "Contatto: \(part)"
            }
        }
    }
}

// MARK: - Collegamenti ai contatti

enum ContactLink {
    /// "@nailash", "instagram.com/nailash/" o "https://www.tiktok.com/@nailash?x=1" → "nailash".
    static func handle(_ text: String) -> String? {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let end = t.firstIndex(where: { $0 == "?" || $0 == "#" }) { t = String(t[..<end]) }
        if t.contains("/") { t = t.split(separator: "/").last.map(String.init) ?? "" }
        if t.hasPrefix("@") { t.removeFirst() }
        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._")
        guard !t.isEmpty, t.count <= 30, t.allSatisfy(allowed.contains) else { return nil }
        return t
    }

    static func instagramApp(_ text: String) -> URL? {
        handle(text).flatMap { URL(string: "instagram://user?username=\($0)") }
    }
    static func instagramWeb(_ text: String) -> URL? {
        handle(text).flatMap { URL(string: "https://www.instagram.com/\($0)/") }
    }
    static func tiktok(_ text: String) -> URL? {
        handle(text).flatMap { URL(string: "https://www.tiktok.com/@\($0)") }
    }

    static func phone(_ text: String) -> URL? {
        let digits = dialable(text)
        return digits.count >= 3 ? URL(string: "tel:\(digits)") : nil
    }

    private static func dialable(_ text: String) -> String {
        let digits = text.filter { ("0"..."9").contains($0) }
        return text.trimmingCharacters(in: .whitespaces).hasPrefix("+") ? "+" + digits : digits
    }

    /// WhatsApp vuole il prefisso internazionale: senza, si assume l'Italia.
    static func whatsApp(_ text: String, message: String = "") -> URL? {
        var digits = dialable(text)
        if digits.hasPrefix("+") { digits.removeFirst() }
        else if digits.hasPrefix("00") { digits.removeFirst(2) }
        else { digits = "39" + digits }
        guard digits.count >= 8 else { return nil }
        var components = URLComponents(string: "https://wa.me/\(digits)")
        if !message.isEmpty { components?.queryItems = [URLQueryItem(name: "text", value: message)] }
        return components.flatMap(escaped)
    }

    static func email(_ text: String) -> URL? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.contains("@"), !t.contains(" ") else { return nil }
        return URL(string: "mailto:\(t)")
    }

    static func website(_ text: String) -> URL? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.contains("."), !t.contains(" ") else { return nil }
        let lower = t.lowercased()
        if lower.hasPrefix("https://") || lower.hasPrefix("http://") { return URL(string: t) }
        return t.contains(":") ? nil : URL(string: "https://\(t)")
    }

    static func map(_ text: String) -> URL? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        var components = URLComponents(string: "https://maps.apple.com/")
        components?.queryItems = [URLQueryItem(name: "q", value: t)]
        return components?.url
    }

    /// Senza numero, WhatsApp chiede a chi inviare.
    static func whatsAppAnyone(_ message: String) -> URL? {
        var components = URLComponents(string: "https://wa.me/")
        components?.queryItems = [URLQueryItem(name: "text", value: message)]
        return components.flatMap(escaped)
    }

    /// Un "+" non codificato arriverebbe come spazio.
    private static func escaped(_ components: URLComponents) -> URL? {
        var components = components
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return components.url
    }
}

// MARK: - File dell'archivio

struct LibraryFile: Codable {
    var version: Int = 2
    var clients: [Client] = []
    var projects: [Project] = []
    /// Opzionale: manca negli archivi scritti prima del portale.
    var portalDeletions: [PortalDeletion]? = nil
    var appointments: [Appointment]? = nil
    var todos: [TodoItem]? = nil
    var workHours: WorkHours? = nil
    var messages: MessageSettings? = nil

    static func decode(_ data: Data) throws -> LibraryFile {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            return try decoder.decode(LibraryFile.self, from: data)
        } catch {
            // Prima versione dell'app: il file era il solo elenco dei progetti.
            if let projects = try? decoder.decode([Project].self, from: data) {
                return LibraryFile(projects: projects)
            }
            throw error
        }
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }
}

// MARK: - Riferimento alla destinazione di registrazione

struct RecordingTarget: Hashable {
    var projectID: UUID
    var sketchID: UUID
}

// MARK: - Formatters

enum Formatters {
    static func duration(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds.rounded())
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    static func timecode(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "00:00.0" }
        let total = Int(seconds)
        let m = total / 60, s = total % 60
        let tenths = Int((seconds - Double(total)) * 10)
        return String(format: "%02d:%02d.%d", m, s, tenths)
    }

    static func bytes(_ count: Int64) -> String {
        let f = ByteCountFormatter()
        f.allowedUnits = [.useGB, .useMB, .useKB]
        f.countStyle = .file
        return f.string(fromByteCount: count)
    }

    static let day: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "it_IT")
        f.dateFormat = "d MMM yyyy"
        return f
    }()

    static let weekday: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "it_IT")
        f.dateFormat = "EEEE d MMMM"
        return f
    }()

    static let weekdayName: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "it_IT")
        f.dateFormat = "EEEE"
        return f
    }()

    static let dayMonth: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "it_IT")
        f.dateFormat = "d MMMM"
        return f
    }()

    static let monthYear: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "it_IT")
        f.dateFormat = "MMMM yyyy"
        return f
    }()

    static let dayNumber: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "dd"
        return f
    }()

    static let monthShort: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "it_IT")
        f.dateFormat = "MMM"
        return f
    }()

    /// Le durate da proporre, compresa quella attuale anche se è insolita.
    static func durations(including current: Int) -> [Int] {
        Set([15, 30, 45, 60, 90, 120, 180, 240, 480, current]).sorted()
    }

    /// "45 minuti", "1 ora e 30".
    static func length(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes) minuti" }
        let hours = count(minutes / 60, "ora", "ore")
        return minutes % 60 == 0 ? hours : "\(hours) e \(minutes % 60)"
    }

    /// "1 clip", "3 giornate".
    static func count(_ n: Int, _ one: String, _ many: String) -> String { "\(n) \(n == 1 ? one : many)" }

    static let hour: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "it_IT")
        f.dateFormat = "HH:mm"
        return f
    }()

    static let folderDay: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func euro(_ cents: Int) -> String {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "it_IT")
        f.numberStyle = .currency
        f.currencyCode = "EUR"
        if cents % 100 == 0 { f.maximumFractionDigits = 0 }
        return f.string(from: NSNumber(value: Double(cents) / 100)) ?? "€ \(cents / 100)"
    }

    /// L'importo come lo scriveresti in un campo: "800" o "99,50".
    static func editable(_ cents: Int) -> String {
        cents % 100 == 0 ? "\(cents / 100)" : String(format: "%d,%02d", cents / 100, cents % 100)
    }

    /// Legge "1.250,50", "1250.50", "1.250" o "300 €". Nil se non è un importo.
    static func cents(from text: String) -> Int? {
        var t = text.filter { !$0.isWhitespace && $0 != "€" }
        if t.isEmpty { return nil }
        guard t.allSatisfy({ ("0"..."9").contains($0) || $0 == "." || $0 == "," }) else { return nil }
        if t.contains(",") {
            t = t.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")
        } else if let dot = t.lastIndex(of: "."), t.distance(from: dot, to: t.endIndex) == 4 {
            // Punto seguito da tre cifre: in Italia separa le migliaia.
            t = t.replacingOccurrences(of: ".", with: "")
        }
        guard let value = Double(t), value < 100_000_000 else { return nil }
        return Int((value * 100).rounded())
    }

    static let date: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "it_IT")
        f.dateFormat = "d MMM yyyy · HH:mm"
        return f
    }()

    static let fileStamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        return f
    }()
}

// MARK: - Nomi file sicuri

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }

    /// Rende la stringa utilizzabile come nome di file/cartella.
    var fileSafe: String {
        let invalid = CharacterSet(charactersIn: "/\\?%*|\"<>:\n\r\t")
        let cleaned = components(separatedBy: invalid).joined(separator: "-")
        let trimmed = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        let result = trimmed.isEmpty ? "Senza-nome" : trimmed
        return String(result.prefix(60))
    }
}
