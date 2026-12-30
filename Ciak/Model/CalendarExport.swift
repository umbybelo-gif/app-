import Foundation

/// Un impegno di Ciak come va scritto nel Calendario dell'iPhone.
struct ExportedEvent: Codable, Hashable {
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

    static let tentativeMark = " (da confermare)"
    static let shootMark = "Riprese: "
    static let releaseMark = "Pubblicazione: "

    /// Appuntamenti e riprese, e se richiesto le pubblicazioni. Mai note né pagamenti.
    static func events(_ library: LibraryFile, includingReleases: Bool,
                       calendar: Calendar = .current) -> [ExportedEvent] {
        let places = Dictionary((library.appointments ?? []).map { ($0.id, $0.place) }, uniquingKeysWith: { first, _ in first })
        let names = Dictionary(library.clients.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        // Un impegno di più giorni in agenda ha una voce al giorno, nel Calendario una sola.
        var found: [ExportedEvent] = []
        var positions: [String: Int] = [:]
        for item in Agenda(library, calendar: calendar).items {
            var title = item.title
            if let name = item.clientID.flatMap({ names[$0] }), !title.localizedCaseInsensitiveContains(name) {
                title += ", \(name)"
            }
            if item.isTentative { title += tentativeMark }

            let key: String, place: String
            switch item.source {
            case .appointment(let id):
                key = "app-\(id.uuidString)"
                place = places[id] ?? ""
            case .shoot(let id):
                key = "set-\(id.uuidString)"
                place = ""
                title = shootMark + title
            case .release(let target):
                guard includingReleases else { continue }
                key = "out-\(target.sketchID.uuidString)"
                place = ""
                title = releaseMark + title
            case .external:
                continue
            }
            // Il Calendario tiene i secondi interi: con le frazioni ogni confronto risulterebbe diverso.
            func whole(_ date: Date) -> Date { Date(timeIntervalSinceReferenceDate: date.timeIntervalSinceReferenceDate.rounded(.down)) }
            let start = item.isAllDay ? calendar.startOfDay(for: item.date) : whole(item.date)
            if let position = positions[key] {
                found[position].end = start
                continue
            }
            positions[key] = found.count
            found.append(ExportedEvent(key: key, title: title, start: start,
                                 end: item.isAllDay ? start : whole(item.end ?? item.date.addingTimeInterval(900)),
                                 isAllDay: item.isAllDay, place: place, blocksTime: item.category != .release))
        }
        return found
    }
}

/// Accordo tra Ciak e il Calendario. In caso di dubbio ha ragione il Calendario.
///
/// Di ogni impegno si ricorda com'era l'ultima volta da entrambe le parti: è l'unico modo
/// per distinguere "l'hai spostato lì" da "l'hai spostato qui".
enum CalendarSync {
    struct Record: Codable, Hashable {
        var calendar: ExportedEvent
        var ciak: ExportedEvent
        /// Identificativo dell'evento nel Calendario.
        var itemID: String
    }

    struct Outcome: Equatable {
        // Da scrivere nel Calendario.
        var create: [ExportedEvent] = []
        var update: [ExportedEvent] = []
        var remove: [String] = []
        // Da riportare in Ciak.
        var apply: [ExportedEvent] = []
        var restore: [ExportedEvent] = []
        var deleted: [String] = []
        /// Troppe sparizioni insieme: potrebbe essere un calendario non ancora scaricato. Si chiede prima.
        var isDeletionSuspicious = false
    }

    static func merge(ciak: [ExportedEvent], calendar: [ExportedEvent], records: [String: Record],
                      window: Range<Date>) -> Outcome {
        let here = Dictionary(ciak.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        let there = Dictionary(calendar.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        var outcome = Outcome()

        for key in Set(here.keys).union(there.keys).union(records.keys).sorted() {
            switch (here[key], there[key], records[key]) {
            case let (mine?, theirs?, record?):
                if theirs != record.calendar { outcome.apply.append(theirs) }
                else if mine != record.ciak { outcome.update.append(mine) }
            case let (mine?, theirs?, nil):
                if mine != theirs { outcome.apply.append(theirs) }
            case let (mine?, nil, record?):
                // Se era già fuori dal periodo osservato, non trovarlo non vuol dire che è stato eliminato.
                if window.contains(record.calendar.start) { outcome.deleted.append(key) }
                else if window.contains(mine.start) { outcome.create.append(mine) }
            case let (mine?, nil, nil):
                if window.contains(mine.start) { outcome.create.append(mine) }
            case (nil, _?, _?):
                outcome.remove.append(key)
            case let (nil, theirs?, nil):
                // Un appuntamento che Ciak non ricorda più, per esempio dopo una reinstallazione.
                if key.hasPrefix("app-") { outcome.restore.append(theirs) }
            case (nil, nil, _):
                break
            }
        }
        let known = records.values.filter { window.contains($0.calendar.start) }.count
        outcome.isDeletionSuspicious = outcome.deleted.count >= 3 && outcome.deleted.count * 2 > known
        return outcome
    }

    /// Il titolo senza ciò che aggiunge Ciak: tipo, cliente e "da confermare".
    static func plainTitle(_ title: String, client: String?) -> String {
        var text = title
        for mark in [CalendarExport.shootMark, CalendarExport.releaseMark] where text.hasPrefix(mark) {
            text.removeFirst(mark.count)
        }
        if text.hasSuffix(CalendarExport.tentativeMark) { text.removeLast(CalendarExport.tentativeMark.count) }
        if let client, text.hasSuffix(", \(client)") { text.removeLast(client.count + 2) }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
