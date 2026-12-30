import EventKit
import Foundation
import Observation

/// Il ponte con il Calendario dell'iPhone. Gli impegni dei tuoi calendari si leggono soltanto.
/// Quelli di Ciak si scrivono in un calendario a parte, e se lì li cambi Ciak si adegua.
@MainActor
@Observable
final class DeviceCalendar {
    struct Source: Identifiable, Hashable {
        var id: String
        var title: String
        var account: String
    }

    private(set) var events: [ExternalEvent] = []
    private(set) var sources: [Source] = []
    private(set) var isEnabled = UserDefaults.standard.bool(forKey: "calendar.enabled")
    private(set) var hidesTitles = UserDefaults.standard.bool(forKey: "calendar.hidesTitles")
    /// Si ricordano gli esclusi: un calendario nuovo parte incluso.
    private(set) var excluded = Set(UserDefaults.standard.stringArray(forKey: "calendar.excluded") ?? [])

    private(set) var isExporting = UserDefaults.standard.bool(forKey: "calendar.exports")
    private(set) var exportsReleases = UserDefaults.standard.bool(forKey: "calendar.exportsReleases")
    private(set) var exportError: String?

    /// Il calendario creato da Ciak: l'unico in cui si scrive.
    @ObservationIgnored private var records = DeviceCalendar.loadRecords()
    @ObservationIgnored private weak var library: LibraryStore?
    @ObservationIgnored private var syncing: Task<Void, Never>?
    /// Quanti impegni risultano spariti tutti insieme dal Calendario, in attesa di una decisione.
    private(set) var suspiciousDeletions = 0
    /// Chiamata quando il Calendario ha cambiato qualcosa in Ciak.
    @ObservationIgnored var onLibraryChanged: (() -> Void)?
    @ObservationIgnored private var ownID = UserDefaults.standard.string(forKey: "calendar.ownID")
    @ObservationIgnored private let store = EKEventStore()
    @ObservationIgnored private var observer: NSObjectProtocol?
    @ObservationIgnored private var loading: Task<Void, Never>?

    private var isAllowed: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }
    var isActive: Bool { isEnabled && isAllowed }

    struct AccessError: LocalizedError {
        var message: String
        var errorDescription: String? { message }
    }

    init() {
        observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store,
                                                          queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.refresh()
                self?.scheduleSync()
            }
        }
    }

    // MARK: Scelte

    func enable() async throws {
        try await requestAccess()
        setEnabled(true)
    }

    private func requestAccess() async throws {
        // Senza questa voce nel progetto, chiedere il permesso farebbe chiudere l'app.
        guard Bundle.main.object(forInfoDictionaryKey: "NSCalendarsFullAccessUsageDescription") != nil else {
            throw AccessError(message: "Manca il permesso nel progetto Xcode: aggiorna anche Ciak.xcodeproj, poi riprova.")
        }
        guard try await store.requestFullAccessToEvents() else {
            throw AccessError(message: "Permesso negato. Attivalo da Impostazioni › App › Ciak › Calendari, con accesso completo.")
        }
    }

    func disable() { setEnabled(false) }

    private func setEnabled(_ value: Bool) {
        isEnabled = value
        UserDefaults.standard.set(value, forKey: "calendar.enabled")
        refresh()
    }

    func setHidesTitles(_ value: Bool) {
        hidesTitles = value
        UserDefaults.standard.set(value, forKey: "calendar.hidesTitles")
        refresh()
    }

    func setIncluded(_ id: String, _ included: Bool) {
        if included { excluded.remove(id) } else { excluded.insert(id) }
        UserDefaults.standard.set(Array(excluded), forKey: "calendar.excluded")
        refresh()
    }

    // MARK: Lettura

    func refresh() {
        loading?.cancel()
        guard isActive || (isExporting && isAllowed) else {
            events = []
            sources = []
            return
        }
        let everything = store.calendars(for: .event)
        let own = everything.first { $0.calendarIdentifier == ownID }
        let calendars = isActive ? everything.filter { $0.calendarIdentifier != ownID } : []
        sources = calendars
            .map { Source(id: $0.calendarIdentifier, title: $0.title, account: $0.source?.title ?? "") }
            .sorted { ($0.account, $0.title) < ($1.account, $1.title) }
        // Del calendario "Ciak" si leggono gli impegni aggiunti a mano: gli altri sono già in agenda.
        let chosen = calendars.filter { !excluded.contains($0.calendarIdentifier) } + [own].compactMap { $0 }
        // Con un elenco vuoto EventKit cercherebbe in tutti i calendari.
        guard !chosen.isEmpty else { events = []; return }

        let store = store, hidesTitles = hidesTitles, known = records.mapValues(\.calendar.start)
        loading = Task {
            let found = await Task.detached(priority: .userInitiated) {
                Self.read(store, chosen, hidesTitles: hidesTitles, known: known)
            }.value
            if !Task.isCancelled { events = found }
        }
    }

    private nonisolated static func read(_ store: EKEventStore, _ calendars: [EKCalendar],
                                         hidesTitles: Bool, known: [String: Date]) -> [ExternalEvent] {
        let now = Date()
        let from = Calendar.current.date(byAdding: .month, value: -2, to: now) ?? now
        let to = Calendar.current.date(byAdding: .month, value: 12, to: now) ?? now
        let predicate = store.predicateForEvents(withStart: from, end: to, calendars: calendars)
        return store.events(matching: predicate).compactMap { event in
            let declined = event.attendees?.contains { $0.isCurrentUser && $0.participantStatus == .declined } ?? false
            guard event.status != .canceled, !declined, let start = event.startDate, let end = event.endDate else { return nil }

            // È un impegno di Ciak, già in agenda. Le sue copie o ripetizioni invece vanno mostrate.
            if let key = key(of: event), known[key] == start { return nil }

            let isPassive = event.calendar.type == .birthday || event.calendar.type == .subscription
            let isFree = event.availability == .free || (event.isAllDay && event.availability == .notSupported)
            // Gli eventi ripetuti hanno lo stesso identificativo: li distingue la data.
            return ExternalEvent(id: "\(event.calendarItemIdentifier)-\(Int(start.timeIntervalSince1970))",
                                 title: hidesTitles ? "Impegno" : (event.title ?? "Impegno"),
                                 start: start, end: end, isAllDay: event.isAllDay,
                                 calendarName: hidesTitles ? "Calendario" : event.calendar.title,
                                 isTentative: event.status == .tentative || event.availability == .tentative,
                                 blocksTime: !isPassive && !isFree)
        }
    }

    // MARK: Scrittura

    func startExporting() async throws {
        try await requestAccess()
        try prepareOwnCalendar()
        isExporting = true
        exportError = nil
        UserDefaults.standard.set(true, forKey: "calendar.exports")
        refresh()
        scheduleSync()
    }

    /// Smette di scrivere ed elimina il calendario "Ciak". Gli impegni in Ciak restano.
    func stopExporting() throws {
        // Prima si dimentica il confronto: altrimenti la sparizione sembrerebbe un'eliminazione da riportare in Ciak.
        syncing?.cancel()
        setRecords([:])
        if isAllowed, let ownID, let calendar = store.calendar(withIdentifier: ownID) {
            try store.removeCalendar(calendar, commit: true)
        }
        ownID = nil
        UserDefaults.standard.removeObject(forKey: "calendar.ownID")
        endExport(nil)
        refresh()
    }

    private func endExport(_ error: String?) {
        isExporting = false
        exportError = error
        suspiciousDeletions = 0
        UserDefaults.standard.set(false, forKey: "calendar.exports")
    }

    func setExportsReleases(_ value: Bool) {
        exportsReleases = value
        UserDefaults.standard.set(value, forKey: "calendar.exportsReleases")
        scheduleSync()
    }

    private func prepareOwnCalendar() throws {
        if let ownID, store.calendar(withIdentifier: ownID) != nil { return }
        // Dopo una reinstallazione si riprende quello di prima, riconoscibile dai suoi eventi.
        let window = CalendarExport.window(around: Date())
        let old = store.calendars(for: .event).first { calendar in
            guard calendar.title == "Ciak", calendar.allowsContentModifications else { return false }
            let predicate = store.predicateForEvents(withStart: window.lowerBound, end: window.upperBound, calendars: [calendar])
            return store.events(matching: predicate).contains { Self.key(of: $0) != nil }
        }
        let calendar: EKCalendar
        if let old {
            calendar = old
        } else {
            calendar = EKCalendar(for: .event, eventStore: store)
            calendar.title = "Ciak"
            calendar.cgColor = CGColor(red: 0.93, green: 0.42, blue: 0.31, alpha: 1)
            // Dove finiscono di solito i tuoi impegni: con iCloud arrivano anche sugli altri dispositivi.
            guard let source = store.defaultCalendarForNewEvents?.source
                ?? store.sources.first(where: { $0.sourceType == .local }) else {
                throw AccessError(message: "Nessun account calendario disponibile su questo iPhone.")
            }
            calendar.source = source
            try store.saveCalendar(calendar, commit: true)
        }
        ownID = calendar.calendarIdentifier
        UserDefaults.standard.set(calendar.calendarIdentifier, forKey: "calendar.ownID")
    }

    func attach(_ library: LibraryStore) {
        self.library = library
        scheduleSync()
    }

    /// Più cambiamenti ravvicinati producono un solo confronto.
    func scheduleSync() {
        guard isExporting else { return }
        syncing?.cancel()
        syncing = Task {
            try? await Task.sleep(nanoseconds: 700_000_000)
            if !Task.isCancelled { sync() }
        }
    }

    enum DeletionChoice { case ask, accept, restore }

    func resolveDeletions(_ choice: DeletionChoice) {
        suspiciousDeletions = 0
        sync(deletions: choice)
    }

    private func sync(deletions: DeletionChoice = .ask) {
        guard isExporting, let library, !library.isLoadBlocked else { return }
        guard isAllowed else {
            setRecords([:])
            return endExport("Manca il permesso per il Calendario.")
        }
        guard let ownID, let own = store.calendar(withIdentifier: ownID) else {
            // Hai eliminato l'intero calendario: si smette di scrivere, ma gli impegni in Ciak restano.
            setRecords([:])
            return endExport("Il calendario “Ciak” non c'è più. Riattiva la scrittura per ricrearlo.")
        }
        if UserDefaults.standard.bool(forKey: "calendar.resetSync") {
            setRecords([:])
            UserDefaults.standard.removeObject(forKey: "calendar.resetSync")
        }

        let window = CalendarExport.window(around: Date())
        let wanted = { CalendarExport.events(library.snapshot, includingReleases: self.exportsReleases) }
        let found = ownEvents(window)
        let outcome = CalendarSync.merge(ciak: wanted(), calendar: found.compactMap { Self.exported($0.value) },
                                         records: records, window: window)
        do {
            for key in outcome.remove { if let event = found[key] { try store.remove(event, span: .thisEvent, commit: false) } }
            for new in outcome.update { if let event = found[new.key] { try write(new, to: event) } }
            for new in outcome.create + (deletions == .restore ? wanted().filter { outcome.deleted.contains($0.key) } : []) {
                let event = EKEvent(eventStore: store)
                event.calendar = own
                try write(new, to: event)
            }
            try store.commit()
        } catch {
            store.reset()
            exportError = "Calendario non aggiornato: \(error.localizedDescription)"
            return
        }
        exportError = nil

        // Solo dopo che il Calendario è a posto si tocca Ciak.
        for event in outcome.apply + outcome.restore { library.adopt(event) }
        let waits = outcome.isDeletionSuspicious && deletions == .ask
        if deletions != .restore && !waits { outcome.deleted.forEach(library.dropFromAgenda) }
        suspiciousDeletions = waits ? outcome.deleted.count : 0

        // Si rilegge tutto: ciò che il Calendario ha davvero salvato può differire da ciò che si è scritto.
        let mine = Dictionary(wanted().map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        var next: [String: CalendarSync.Record] = [:]
        for (key, event) in ownEvents(window) {
            if let ciak = mine[key], let calendar = Self.exported(event) {
                next[key] = CalendarSync.Record(calendar: calendar, ciak: ciak, itemID: event.calendarItemIdentifier)
            }
        }
        if waits { for key in outcome.deleted { next[key] = records[key] } }
        if next != records {
            setRecords(next)
            refresh()
        }
        if !outcome.apply.isEmpty || !outcome.restore.isEmpty || !outcome.deleted.isEmpty { onLibraryChanged?() }
    }

    /// Gli eventi di Ciak, in qualunque calendario siano stati spostati e anche se fuori periodo.
    private func ownEvents(_ window: Range<Date>) -> [String: EKEvent] {
        let predicate = store.predicateForEvents(withStart: window.lowerBound, end: window.upperBound, calendars: nil)
        let keyed = store.events(matching: predicate).compactMap { event in Self.key(of: event).map { ($0, event) } }
        var found: [String: EKEvent] = [:]
        for (key, group) in Dictionary(grouping: keyed, by: \.0) {
            // Se è stato copiato o ripetuto, l'originale è quello che Ciak conosce già.
            let events = group.map(\.1).sorted { ($0.startDate ?? .distantFuture) < ($1.startDate ?? .distantFuture) }
            let same = events.filter { $0.calendarItemIdentifier == records[key]?.itemID }
            found[key] = same.first { $0.startDate == records[key]?.calendar.start } ?? same.first ?? events.first
        }
        for (key, record) in records where found[key] == nil {
            if let event = store.calendarItem(withIdentifier: record.itemID) as? EKEvent, Self.key(of: event) == key {
                found[key] = event
            }
        }
        return found
    }

    private func write(_ new: ExportedEvent, to event: EKEvent) throws {
        event.title = new.title
        event.isAllDay = new.isAllDay
        event.startDate = new.start
        event.endDate = new.end
        event.location = new.place.isEmpty ? nil : new.place
        event.availability = new.blocksTime ? .busy : .free
        event.url = URL(string: ExportedEvent.scheme + new.key)
        try store.save(event, span: .thisEvent, commit: false)
    }

    // MARK: Ultimo accordo

    private static var recordsURL: URL { LibraryStore.documents.appendingPathComponent("calendar-sync.json") }

    private static func loadRecords() -> [String: CalendarSync.Record] {
        (try? Data(contentsOf: recordsURL))
            .flatMap { try? JSONDecoder().decode([String: CalendarSync.Record].self, from: $0) } ?? [:]
    }

    private func setRecords(_ new: [String: CalendarSync.Record]) {
        records = new
        if let data = try? JSONEncoder().encode(new) {
            try? data.write(to: Self.recordsURL, options: [.atomic, .completeFileProtectionUnlessOpen])
        }
    }

    private nonisolated static func key(of event: EKEvent) -> String? {
        guard let text = event.url?.absoluteString, text.hasPrefix(ExportedEvent.scheme) else { return nil }
        return String(text.dropFirst(ExportedEvent.scheme.count))
    }

    private nonisolated static func exported(_ event: EKEvent) -> ExportedEvent? {
        guard let key = key(of: event), let start = event.startDate, let end = event.endDate else { return nil }
        let day = Calendar.current.startOfDay(for: start)
        return ExportedEvent(key: key, title: event.title ?? "", start: event.isAllDay ? day : start,
                             // Per tutto il giorno conta il giorno, non l'ora che ci mette il sistema.
                             end: event.isAllDay ? Calendar.current.startOfDay(for: end) : end,
                             isAllDay: event.isAllDay, place: event.location ?? "",
                             // Alcuni account non gestiscono "libero/occupato": lì non si può confrontare.
                             blocksTime: event.availability == .notSupported ? !key.hasPrefix("out-") : event.availability != .free)
    }
}
