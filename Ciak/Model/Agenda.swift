import Foundation

struct Appointment: Identifiable, Codable, Hashable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case meeting, call, editing, delivery, personal
        var id: String { rawValue }

        var category: AgendaCategory {
            switch self {
            case .meeting: return .meeting
            case .call: return .call
            case .editing: return .editing
            case .delivery: return .delivery
            case .personal: return .personal
            }
        }
        var label: String { category.label }
    }

    var id: UUID = UUID()
    var title: String
    var kind: Kind = .meeting
    var clientID: UUID? = nil
    var start: Date
    var minutes: Int = 60
    var isAllDay: Bool = false
    var place: String = ""
    var notes: String = ""
    /// Minuti di anticipo dell'avviso. Nil se non serve.
    var alertBefore: Int? = 30
    /// Quanti giorni copre un impegno di tutto il giorno.
    var days: Int { isAllDay ? max(minutes / 1440, 1) : 1 }
    /// Falso finché l'altra persona non ha detto di sì.
    var isConfirmed: Bool = true

    enum CodingKeys: String, CodingKey {
        case id, title, kind, clientID, start, minutes, isAllDay, place, notes, alertBefore, isConfirmed
    }
}

extension Appointment {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        title = try c.decode(String.self, forKey: .title)
        kind = (try? c.decodeIfPresent(Kind.self, forKey: .kind)) ?? .meeting
        clientID = try c.decodeIfPresent(UUID.self, forKey: .clientID)
        start = try c.decode(Date.self, forKey: .start)
        minutes = try c.decodeIfPresent(Int.self, forKey: .minutes) ?? 60
        isAllDay = try c.decodeIfPresent(Bool.self, forKey: .isAllDay) ?? false
        place = try c.decodeIfPresent(String.self, forKey: .place) ?? ""
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        alertBefore = try c.decodeIfPresent(Int.self, forKey: .alertBefore)
        isConfirmed = try c.decodeIfPresent(Bool.self, forKey: .isConfirmed) ?? true
    }
}

/// I tipi di impegno. Ognuno ha il suo colore sul calendario.
enum AgendaCategory: String, CaseIterable, Identifiable {
    case shoot, editing, release, call, meeting, delivery, personal, external
    var id: String { rawValue }

    var label: String {
        switch self {
        case .shoot: return "Riprese"
        case .editing: return "Montaggio"
        case .release: return "Pubblicazione"
        case .call: return "Call"
        case .meeting: return "Incontro di persona"
        case .delivery: return "Consegna"
        case .personal: return "Personale"
        case .external: return "iPhone"
        }
    }

    var usualMinutes: Int {
        switch self {
        case .shoot, .editing: return 240
        case .call, .release, .delivery: return 30
        case .meeting, .personal, .external: return 60
        }
    }

    var kind: Appointment.Kind? {
        switch self {
        case .shoot, .release, .external: return nil
        case .editing: return .editing
        case .call: return .call
        case .meeting: return .meeting
        case .delivery: return .delivery
        case .personal: return .personal
        }
    }
}

struct TodoItem: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var title: String
    var notes: String = ""
    var clientID: UUID? = nil
    var dueDate: Date? = nil
    var isImportant: Bool = false
    var createdAt: Date = Date()
    var doneAt: Date? = nil

    var isDone: Bool { doneAt != nil }

    func isLate(today: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard !isDone, let dueDate else { return false }
        return calendar.startOfDay(for: dueDate) < calendar.startOfDay(for: today)
    }
}

/// Un impegno letto dal Calendario dell'iPhone. Non viene mai salvato nell'archivio di Ciak.
struct ExternalEvent: Identifiable, Hashable {
    var id: String
    var title: String
    var start: Date
    var end: Date
    var isAllDay: Bool
    var calendarName: String
    var isTentative = false
    /// Falso per compleanni, festività e ciò che sul Calendario è segnato "Libero".
    var blocksTime = true
}

/// Una voce del calendario, qualunque sia la sua origine.
struct AgendaItem: Identifiable, Hashable {
    enum Source: Hashable {
        case appointment(UUID)
        case shoot(UUID)
        case release(RecordingTarget)
        case external(String)
    }

    var source: Source
    var category: AgendaCategory
    var date: Date
    /// Nil per ciò che non ha una durata, come un'uscita.
    var end: Date? = nil
    var isAllDay: Bool
    var title: String
    var detail: String
    var clientID: UUID?
    var isDone = false
    var isTentative = false

    var id: Source { source }
}

/// Mette insieme appuntamenti, giornate di riprese e uscite. Nessun riferimento ai pagamenti.
struct Agenda {
    var items: [AgendaItem]
    private let calendar: Calendar

    init(_ library: LibraryFile, external: [ExternalEvent] = [], clientID: UUID? = nil,
         calendar: Calendar = .current) {
        self.calendar = calendar
        let names = Dictionary(library.clients.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        func line(_ parts: String?...) -> String { parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ") }

        var all: [AgendaItem] = []
        for item in library.appointments ?? [] {
            for index in 0..<min(item.days, 366) {
                let date = calendar.date(byAdding: .day, value: index, to: item.start) ?? item.start
                all.append(AgendaItem(source: .appointment(item.id), category: item.kind.category, date: date,
                                      end: item.isAllDay ? nil : item.start.addingTimeInterval(TimeInterval(item.minutes * 60)),
                                      isAllDay: item.isAllDay, title: item.title,
                                      detail: line(item.kind.label, item.clientID.flatMap { names[$0] }, item.place),
                                      clientID: item.clientID, isTentative: !item.isConfirmed))
            }
        }
        for event in external {
            // Un impegno di più giorni compare in ognuno; il limite evita elenchi senza fine.
            var day = event.isAllDay ? calendar.startOfDay(for: event.start) : event.start
            for index in 0..<366 where index == 0 || day < event.end {
                all.append(AgendaItem(source: .external("\(event.id)-\(index)"), category: .external, date: day,
                                      end: event.isAllDay || !calendar.isDate(event.start, inSameDayAs: event.end) ? nil : event.end,
                                      isAllDay: event.isAllDay || index > 0, title: event.title,
                                      detail: event.calendarName, isTentative: event.isTentative))
                guard let next = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: day)) else { break }
                day = next
                if day >= event.end { break }
            }
        }
        for project in library.projects {
            let name = project.clientID.flatMap { names[$0] }
            let owner = name == nil ? nil : project.clientID
            if !project.isPlanning && !project.isArchived && !project.isOffAgenda {
                all.append(AgendaItem(source: .shoot(project.id), category: .shoot, date: project.shootDate,
                                      end: project.hasTime ? project.shootDate.addingTimeInterval(TimeInterval(project.minutes * 60)) : nil,
                                      isAllDay: !project.hasTime,
                                      title: project.name, detail: line("Riprese", name), clientID: owner))
            }
            for sketch in project.sketches {
                guard let date = sketch.publishAt else { continue }
                let done = sketch.status == .published
                all.append(AgendaItem(source: .release(RecordingTarget(projectID: project.id, sketchID: sketch.id)),
                                      category: .release, date: date, isAllDay: false, title: sketch.title,
                                      detail: line(done ? "Pubblicata" : "Pubblicazione", sketch.platform, name),
                                      clientID: owner, isDone: done))
            }
        }
        if let clientID { all = all.filter { $0.clientID == clientID } }
        items = all.sorted(by: Self.order)
    }

    /// Nello stesso giorno, prima ciò che dura tutta la giornata.
    private static func order(_ a: AgendaItem, _ b: AgendaItem) -> Bool {
        if Calendar.current.isDate(a.date, inSameDayAs: b.date), a.isAllDay != b.isAllDay { return a.isAllDay }
        return (a.date, a.title) < (b.date, b.title)
    }

    func on(_ day: Date) -> [AgendaItem] { items.filter { calendar.isDate($0.date, inSameDayAs: day) } }

    /// I giorni con qualcosa in programma, dopo `day` e per `days` giorni.
    func upcoming(after day: Date, days: Int) -> [(day: Date, items: [AgendaItem])] {
        let start = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: day)) ?? day
        let end = calendar.date(byAdding: .day, value: days, to: start) ?? start
        return Dictionary(grouping: items.filter { $0.date >= start && $0.date < end }) { calendar.startOfDay(for: $0.date) }
            .sorted { $0.key < $1.key }
            .map { (day: $0.key, items: $0.value) }
    }

    /// Le caselle del mese, da lunedì, con vuoti all'inizio.
    static func monthCells(_ month: Date, calendar: Calendar = .current) -> [Date?] {
        guard let interval = calendar.dateInterval(of: .month, for: month),
              let count = calendar.range(of: .day, in: .month, for: month)?.count else { return [] }
        let offset = (calendar.component(.weekday, from: interval.start) + 5) % 7
        return Array(repeating: nil, count: offset)
            + (0..<count).map { calendar.date(byAdding: .day, value: $0, to: interval.start) }
    }

    static func weekCells(_ day: Date, calendar: Calendar = .current) -> [Date?] {
        let start = calendar.startOfDay(for: day)
        let offset = (calendar.component(.weekday, from: start) + 5) % 7
        return (0..<7).map { calendar.date(byAdding: .day, value: $0 - offset, to: start) }
    }
}

/// Le cose da fare nell'ordine in cui conviene farle.
enum TodoOrder {
    static func open(_ todos: [TodoItem], today: Date = Date(), calendar: Calendar = .current) -> [TodoItem] {
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: today)) ?? today
        func rank(_ t: TodoItem) -> Int {
            if t.isLate(today: today, calendar: calendar) { return 0 }
            if let due = t.dueDate, due < tomorrow { return 1 }
            return t.isImportant ? 2 : (t.dueDate != nil ? 3 : 4)
        }
        return todos.filter { !$0.isDone }.sorted {
            (rank($0), $0.dueDate ?? .distantFuture, $0.createdAt) < (rank($1), $1.dueDate ?? .distantFuture, $1.createdAt)
        }
    }
}

/// Ciò che l'app nota da sola: risposte dei clienti e uscite passate da confermare.
struct FollowUp: Identifiable, Hashable {
    enum Reason: Hashable { case changesRequested(String), releasePassed, unconfirmed(Date) }
    var source: AgendaItem.Source
    var title: String
    var clientName: String?
    var reason: Reason
    var id: AgendaItem.Source { source }

    static func all(in library: LibraryFile, now: Date = Date()) -> [FollowUp] {
        // Un impegno in sospeso va chiarito prima che arrivi: si segnala tre giorni prima.
        let soon = now.addingTimeInterval(3 * 86_400)
        let pending = (library.appointments ?? [])
            .filter { !$0.isConfirmed && $0.start > now && $0.start < soon }
            .sorted { $0.start < $1.start }
            .map { item in
                FollowUp(source: .appointment(item.id), title: item.title,
                         clientName: library.clients.first { $0.id == item.clientID }?.name, reason: .unconfirmed(item.start))
            }
        return pending + library.projects.flatMap { project -> [FollowUp] in
            let name = library.clients.first { $0.id == project.clientID }?.name
            return project.sketches.compactMap { sketch in
                guard sketch.status != .published else { return nil }
                let source = AgendaItem.Source.release(RecordingTarget(projectID: project.id, sketchID: sketch.id))
                if let answer = sketch.currentAnswer, !answer.isApproval {
                    return FollowUp(source: source, title: sketch.title, clientName: name, reason: .changesRequested(answer.comment))
                }
                if let date = sketch.publishAt, date < now {
                    return FollowUp(source: source, title: sketch.title, clientName: name, reason: .releasePassed)
                }
                return nil
            }
        }
    }
}

/// Un avviso da programmare sul telefono.
struct Reminder: Hashable {
    var id: String
    var date: Date
    var title: String
    var body: String

    /// iOS ne tiene al massimo 64: si programmano i più vicini.
    static func upcoming(_ library: LibraryFile, now: Date = Date(), limit: Int = 60,
                         calendar: Calendar = .current) -> [Reminder] {
        let names = Dictionary(library.clients.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        var all: [Reminder] = []
        for item in library.appointments ?? [] {
            guard let before = item.alertBefore else { continue }
            // Un impegno di tutto il giorno si ricorda alle nove.
            let date = item.isAllDay
                ? calendar.date(bySettingHour: 9, minute: 0, second: 0, of: item.start) ?? item.start
                : item.start.addingTimeInterval(TimeInterval(-before * 60))
            let when = item.isAllDay ? "Oggi" : Formatters.hour.string(from: item.start)
            let parts = [when, item.isConfirmed ? nil : "da confermare", item.clientID.flatMap { names[$0] }, item.place.isEmpty ? nil : item.place]
            all.append(Reminder(id: "app-\(item.id)", date: date, title: item.title,
                                body: parts.compactMap { $0 }.joined(separator: ", ")))
        }
        if (library.messages ?? MessageSettings()).remindsDayBefore {
            func add(_ key: String, _ start: Date, _ title: String, _ clientID: UUID?) {
                guard let name = clientID.flatMap({ names[$0] }),
                      let day = calendar.date(byAdding: .day, value: -1, to: start),
                      let date = calendar.date(bySettingHour: 10, minute: 0, second: 0, of: day) else { return }
                all.append(Reminder(id: "msg-\(key)", date: date, title: "Domani: \(title)",
                                    body: "Tocca per mandare un promemoria a \(name)"))
            }
            for item in library.appointments ?? [] where [.meeting, .call, .delivery].contains(item.kind) {
                add("app-\(item.id)", item.start, item.title, item.clientID)
            }
            for day in library.projects where !day.isPlanning && !day.isArchived && !day.isOffAgenda {
                add("set-\(day.id)", day.shootDate, "riprese \(day.name)", day.clientID)
            }
        }
        for todo in library.todos ?? [] where !todo.isDone {
            guard let due = todo.dueDate,
                  let date = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: due) else { continue }
            all.append(Reminder(id: "todo-\(todo.id)", date: date, title: todo.title, body: "Da fare oggi"))
        }
        for project in library.projects {
            for sketch in project.sketches where sketch.status != .published {
                guard let date = sketch.publishAt else { continue }
                let parts = ["È ora di pubblicare", project.clientID.flatMap { names[$0] }, sketch.platform.isEmpty ? nil : sketch.platform]
                all.append(Reminder(id: "out-\(sketch.id)", date: date, title: sketch.title,
                                    body: parts.compactMap { $0 }.joined(separator: ", ")))
            }
        }
        return Array(all.filter { $0.date > now }.sorted { ($0.date, $0.id) < ($1.date, $1.id) }.prefix(limit))
    }
}
