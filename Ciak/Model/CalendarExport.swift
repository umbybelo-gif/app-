import Foundation

/// Un impegno di Ciak come va scritto nel Calendario dell'iPhone.
struct ExportedEvent: Hashable {
    /// Lo identifica nel Calendario, dentro il campo URL dell'evento.
    var key: String
    var title: String
    var start: Date
    var end: Date
    var isAllDay: Bool
    var place: String
    /// Falso per le pubblicazioni, che non occupano tempo.
    var blocksTime: Bool

    static let scheme = "ciak://"
}

enum CalendarExport {
    /// Si tengono allineati l'ultimo mese e i prossimi due anni.
    static func window(around now: Date, calendar: Calendar = .current) -> Range<Date> {
        let from = calendar.date(byAdding: .month, value: -1, to: calendar.startOfDay(for: now)) ?? now
        return from..<(calendar.date(byAdding: .year, value: 2, to: now) ?? now)
    }

    /// Appuntamenti e riprese, e se richiesto le pubblicazioni. Mai note né pagamenti.
    static func events(_ library: LibraryFile, includingReleases: Bool, now: Date = Date(),
                       calendar: Calendar = .current) -> [ExportedEvent] {
        let places = Dictionary((library.appointments ?? []).map { ($0.id, $0.place) }, uniquingKeysWith: { first, _ in first })
        let names = Dictionary(library.clients.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let window = window(around: now, calendar: calendar)

        return Agenda(library, calendar: calendar).items.compactMap { item in
            guard window.contains(item.date) else { return nil }
            var title = item.title
            if let name = item.clientID.flatMap({ names[$0] }), !title.localizedCaseInsensitiveContains(name) {
                title += ", \(name)"
            }
            if item.isTentative { title += " (da confermare)" }

            let key: String, place: String
            switch item.source {
            case .appointment(let id):
                key = "app-\(id.uuidString)"
                place = places[id] ?? ""
            case .shoot(let id):
                key = "set-\(id.uuidString)"
                place = ""
                title = "Riprese: \(title)"
            case .release(let target):
                guard includingReleases else { return nil }
                key = "out-\(target.sketchID.uuidString)"
                place = ""
                title = "Pubblicazione: \(title)"
            case .external:
                return nil
            }
            // Il Calendario tiene i secondi interi: con le frazioni ogni confronto risulterebbe diverso.
            func whole(_ date: Date) -> Date { Date(timeIntervalSinceReferenceDate: date.timeIntervalSinceReferenceDate.rounded(.down)) }
            let start = item.isAllDay ? calendar.startOfDay(for: item.date) : whole(item.date)
            return ExportedEvent(key: key, title: title, start: start,
                                 end: item.isAllDay ? start : whole(item.end ?? item.date.addingTimeInterval(900)),
                                 isAllDay: item.isAllDay, place: place, blocksTime: item.category != .release)
        }
    }

    struct Plan: Equatable {
        var create: [ExportedEvent] = []
        /// Posizione nell'elenco esistente e contenuto nuovo.
        var update: [Int: ExportedEvent] = [:]
        var delete: [Int] = []
        var isEmpty: Bool { create.isEmpty && update.isEmpty && delete.isEmpty }
    }

    /// Confronta ciò che dovrebbe esserci con ciò che c'è. Le voci senza chiave
    /// le ha aggiunte la persona a mano: non si toccano.
    static func plan(wanted: [ExportedEvent], existing: [ExportedEvent?]) -> Plan {
        var missing = Dictionary(wanted.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        var plan = Plan()
        for (index, current) in existing.enumerated() {
            guard let current else { continue }
            if let new = missing.removeValue(forKey: current.key) {
                if new != current { plan.update[index] = new }
            } else {
                // Eliminata in Ciak, oppure un doppione.
                plan.delete.append(index)
            }
        }
        plan.create = wanted.filter { missing.removeValue(forKey: $0.key) != nil }
        return plan
    }
}
