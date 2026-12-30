import EventKit
import Foundation
import Observation

/// Il ponte con il Calendario dell'iPhone. Gli impegni dei tuoi calendari si leggono soltanto;
/// quelli di Ciak si scrivono in un calendario a parte, chiamato "Ciak".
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
            Task { @MainActor in self?.refresh() }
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
        guard isActive else {
            events = []
            sources = []
            return
        }
        // Il calendario di Ciak va escluso: i suoi impegni sono già in agenda.
        let calendars = store.calendars(for: .event).filter { $0.calendarIdentifier != ownID }
        sources = calendars
            .map { Source(id: $0.calendarIdentifier, title: $0.title, account: $0.source?.title ?? "") }
            .sorted { ($0.account, $0.title) < ($1.account, $1.title) }
        let chosen = calendars.filter { !excluded.contains($0.calendarIdentifier) }
        // Con un elenco vuoto EventKit cercherebbe in tutti i calendari.
        guard !chosen.isEmpty else { events = []; return }

        let store = store, hidesTitles = hidesTitles
        loading = Task {
            let found = await Task.detached(priority: .userInitiated) {
                Self.read(store, chosen, hidesTitles: hidesTitles)
            }.value
            if !Task.isCancelled { events = found }
        }
    }

    private nonisolated static func read(_ store: EKEventStore, _ calendars: [EKCalendar],
                                         hidesTitles: Bool) -> [ExternalEvent] {
        let now = Date()
        let from = Calendar.current.date(byAdding: .month, value: -2, to: now) ?? now
        let to = Calendar.current.date(byAdding: .month, value: 12, to: now) ?? now
        let predicate = store.predicateForEvents(withStart: from, end: to, calendars: calendars)
        return store.events(matching: predicate).compactMap { event in
            let declined = event.attendees?.contains { $0.isCurrentUser && $0.participantStatus == .declined } ?? false
            guard event.status != .canceled, !declined, let start = event.startDate, let end = event.endDate else { return nil }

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
        UserDefaults.standard.set(true, forKey: "calendar.exports")
        refresh()
    }

    /// Smette di scrivere ed elimina il calendario "Ciak", se è ancora quello creato dall'app.
    func stopExporting() throws {
        if isAllowed, let ownID, let calendar = store.calendar(withIdentifier: ownID) {
            try store.removeCalendar(calendar, commit: true)
        }
        ownID = nil
        UserDefaults.standard.removeObject(forKey: "calendar.ownID")
        endExport(nil)
    }

    private func endExport(_ error: String?) {
        isExporting = false
        exportError = error
        UserDefaults.standard.set(false, forKey: "calendar.exports")
    }

    func setExportsReleases(_ value: Bool) {
        exportsReleases = value
        UserDefaults.standard.set(value, forKey: "calendar.exportsReleases")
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

    /// Porta il calendario "Ciak" a contenere esattamente questi impegni.
    func export(_ wanted: [ExportedEvent]) {
        guard isExporting else { return }
        guard isAllowed else { return endExport("Manca il permesso per scrivere nel Calendario.") }
        guard let ownID, let calendar = store.calendar(withIdentifier: ownID) else {
            // Se l'hai eliminato dal Calendario è una scelta: non lo si ricrea di nascosto.
            return endExport("Il calendario “Ciak” non c'è più. Riattiva la scrittura per ricrearlo.")
        }
        let window = CalendarExport.window(around: Date())
        let predicate = store.predicateForEvents(withStart: window.lowerBound, end: window.upperBound, calendars: [calendar])
        let events = store.events(matching: predicate)
        let plan = CalendarExport.plan(wanted: wanted, existing: events.map(Self.exported))
        guard !plan.isEmpty else { exportError = nil; return }

        do {
            for index in plan.delete { try store.remove(events[index], span: .thisEvent, commit: false) }
            for (index, new) in plan.update { try write(new, to: events[index]) }
            for new in plan.create {
                let event = EKEvent(eventStore: store)
                event.calendar = calendar
                try write(new, to: event)
            }
            try store.commit()
            exportError = nil
        } catch {
            store.reset()
            exportError = "Calendario non aggiornato: \(error.localizedDescription)"
        }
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

    private nonisolated static func key(of event: EKEvent) -> String? {
        guard let text = event.url?.absoluteString, text.hasPrefix(ExportedEvent.scheme) else { return nil }
        return String(text.dropFirst(ExportedEvent.scheme.count))
    }

    private nonisolated static func exported(_ event: EKEvent) -> ExportedEvent? {
        guard let key = key(of: event), let start = event.startDate, let end = event.endDate else { return nil }
        let day = Calendar.current.startOfDay(for: start)
        return ExportedEvent(key: key, title: event.title ?? "", start: event.isAllDay ? day : start,
                             // Per tutto il giorno il sistema mette la fine a mezzanotte: non è una modifica.
                             end: event.isAllDay && Calendar.current.isDate(start, inSameDayAs: end) ? day : end,
                             isAllDay: event.isAllDay, place: event.location ?? "",
                             // Alcuni account non gestiscono "libero/occupato": lì non si può confrontare.
                             blocksTime: event.availability == .notSupported ? !key.hasPrefix("out-") : event.availability != .free)
    }
}
