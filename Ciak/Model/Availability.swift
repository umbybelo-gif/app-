import Foundation

/// Quando lavori. Serve solo a proporre gli orari liberi.
struct WorkHours: Codable, Hashable {
    /// Come in `Calendar`: 1 domenica, 2 lunedì… 7 sabato.
    var weekdays: Set<Int> = [2, 3, 4, 5, 6]
    /// Minuti dalla mezzanotte.
    var start: Int = 9 * 60
    var end: Int = 19 * 60
    var hasBreak: Bool = true
    var breakStart: Int = 13 * 60
    var breakEnd: Int = 14 * 60
    /// Margine prima e dopo ogni impegno, per spostarsi o per i ritardi.
    var buffer: Int = 15

    /// Le fasce di lavoro del giorno. Orari incoerenti danno una fascia vuota, mai un errore.
    var windows: [Range<Int>] {
        guard start < end else { return [] }
        guard hasBreak, breakStart < breakEnd, breakEnd > start, breakStart < end else { return [start..<end] }
        return [(start, breakStart), (breakEnd, end)].filter { $0.0 < $0.1 }.map { $0.0..<$0.1 }
    }
}

/// Trova gli orari liberi guardando appuntamenti e giornate di riprese. Le uscite non occupano tempo.
struct Availability {
    enum PartOfDay: String, CaseIterable, Identifiable {
        case any = "Sempre", morning = "Mattina", afternoon = "Pomeriggio"
        var id: String { rawValue }

        func accepts(_ minute: Int) -> Bool {
            switch self {
            case .any: return true
            case .morning: return minute < 13 * 60
            case .afternoon: return minute >= 13 * 60
            }
        }
    }

    struct Day: Identifiable, Hashable {
        var date: Date
        var starts: [Date]
        var id: Date { date }
    }

    private let hours: WorkHours
    private let calendar: Calendar
    private let busy: [Range<Date>]

    /// - Parameter countingTentative: se falso, gli impegni ancora da confermare risultano liberi.
    init(_ library: LibraryFile, external: [ExternalEvent] = [], countingTentative: Bool = true, ignoring appointmentID: UUID? = nil,
         calendar: Calendar = .current) {
        hours = library.workHours ?? WorkHours()
        self.calendar = calendar

        func whole(_ date: Date) -> Range<Date> {
            let start = calendar.startOfDay(for: date)
            return start..<(calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400))
        }
        func lasting(_ date: Date, _ minutes: Int) -> Range<Date> {
            date..<date.addingTimeInterval(TimeInterval(max(minutes, 1) * 60))
        }
        var intervals: [Range<Date>] = []
        for item in library.appointments ?? [] where item.id != appointmentID && (countingTentative || item.isConfirmed) {
            intervals.append(item.isAllDay ? whole(item.start) : lasting(item.start, item.minutes))
        }
        for day in library.projects where !day.isPlanning && !day.isArchived {
            intervals.append(day.hasTime ? lasting(day.shootDate, day.minutes) : whole(day.shootDate))
        }
        for event in external where event.blocksTime && (countingTentative || !event.isTentative) && event.start < event.end {
            intervals.append(event.start..<event.end)
        }
        busy = intervals
    }

    func isFree(_ start: Date, minutes: Int) -> Bool {
        let margin = TimeInterval(hours.buffer * 60)
        let from = start.addingTimeInterval(-margin), to = start.addingTimeInterval(TimeInterval(minutes * 60) + margin)
        return !busy.contains { $0.lowerBound < to && $0.upperBound > from }
    }

    /// I primi giorni con posto per un impegno di `minutes`, con gli orari di inizio possibili.
    func days(for minutes: Int, from now: Date = Date(), part: PartOfDay = .any,
              count: Int = 7, searching horizon: Int = 90) -> [Day] {
        // Nessuno riesce a organizzarsi per tra cinque minuti.
        let earliest = now.addingTimeInterval(3600)
        let today = calendar.startOfDay(for: now)
        let spacing = minutes <= 30 ? 30 : 60
        var found: [Day] = []

        for offset in 0..<horizon where found.count < count {
            guard let day = calendar.date(byAdding: .day, value: offset, to: today),
                  hours.weekdays.contains(calendar.component(.weekday, from: day)) else { continue }
            var starts: [Date] = []
            for window in hours.windows {
                var next = (window.lowerBound + 29) / 30 * 30
                while next + minutes <= window.upperBound {
                    // Con ora e minuti, non sommando secondi: nei giorni del cambio dell'ora sarebbe sbagliato.
                    if part.accepts(next),
                       let start = calendar.date(bySettingHour: next / 60, minute: next % 60, second: 0, of: day),
                       start >= earliest, isFree(start, minutes: minutes) {
                        starts.append(start)
                        next += spacing
                    } else {
                        next += 30
                    }
                }
            }
            if !starts.isEmpty { found.append(Day(date: day, starts: starts)) }
        }
        return found
    }

    func first(for minutes: Int, from now: Date = Date()) -> Date? {
        days(for: minutes, from: now, count: 1).first?.starts.first
    }

    /// Un messaggio da mandare al cliente con tre proposte, possibilmente in giorni diversi.
    static func proposal(_ days: [Day]) -> String {
        var picks = days.prefix(3).compactMap(\.starts.first)
        for start in days.flatMap(\.starts) where picks.count < 3 && !picks.contains(start) { picks.append(start) }
        let lines = picks.sorted().map {
            "- \(Formatters.weekday.string(from: $0)) alle \(Formatters.hour.string(from: $0))"
        }
        return "Ciao! Ti propongo questi orari:\n" + lines.joined(separator: "\n") + "\nQuale preferisci?"
    }
}
