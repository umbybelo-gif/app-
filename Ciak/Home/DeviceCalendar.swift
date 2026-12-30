import EventKit
import Foundation
import Observation

/// Gli impegni del Calendario dell'iPhone, in sola lettura e solo in memoria.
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
        // Senza questa voce nel progetto, chiedere il permesso farebbe chiudere l'app.
        guard Bundle.main.object(forInfoDictionaryKey: "NSCalendarsFullAccessUsageDescription") != nil else {
            throw AccessError(message: "Manca il permesso nel progetto Xcode: aggiorna anche Ciak.xcodeproj, poi riprova.")
        }
        guard try await store.requestFullAccessToEvents() else {
            throw AccessError(message: "Permesso negato. Attivalo da Impostazioni › App › Ciak › Calendari, con accesso completo.")
        }
        setEnabled(true)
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
        let calendars = store.calendars(for: .event)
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
}
