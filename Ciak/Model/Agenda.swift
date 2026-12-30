import Foundation

struct Appointment: Identifiable, Codable, Hashable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case meeting, call, delivery, personal
        var id: String { rawValue }

        var label: String {
            switch self {
            case .meeting: return "Appuntamento"
            case .call: return "Chiamata"
            case .delivery: return "Consegna"
            case .personal: return "Personale"
            }
        }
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

/// Una voce del calendario, qualunque sia la sua origine.
struct AgendaItem: Identifiable, Hashable {
    enum Source: Hashable {
        case appointment(UUID)
        case shoot(UUID)
        case release(RecordingTarget)
    }

    var source: Source
    var date: Date
    var isAllDay: Bool
    var title: String
    var detail: String
    var clientID: UUID?
    var isDone = false

    var id: Source { source }
}

/// Mette insieme appuntamenti, giornate di riprese e uscite. Nessun riferimento ai pagamenti.
struct Agenda {
    var items: [AgendaItem]
    private let calendar: Calendar

    init(_ library: LibraryFile, clientID: UUID? = nil, calendar: Calendar = .current) {
        self.calendar = calendar
        let names = Dictionary(library.clients.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        func line(_ parts: String?...) -> String { parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ") }

        var all = (library.appointments ?? []).map { item in
            AgendaItem(source: .appointment(item.id), date: item.start, isAllDay: item.isAllDay, title: item.title,
                       detail: line(item.kind.label, item.clientID.flatMap { names[$0] }, item.place),
                       clientID: item.clientID)
        }
        for project in library.projects {
            let name = project.clientID.flatMap { names[$0] }
            let owner = name == nil ? nil : project.clientID
            if !project.isPlanning && !project.isArchived {
                all.append(AgendaItem(source: .shoot(project.id), date: project.shootDate, isAllDay: !project.hasTime,
                                      title: project.name, detail: line("Riprese", name), clientID: owner))
            }
            for sketch in project.sketches {
                guard let date = sketch.publishAt else { continue }
                let done = sketch.status == .published
                all.append(AgendaItem(source: .release(RecordingTarget(projectID: project.id, sketchID: sketch.id)),
                                      date: date, isAllDay: false, title: sketch.title,
                                      detail: line(done ? "Uscita" : "Esce", sketch.platform, name),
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
    enum Reason: Hashable { case changesRequested(String), releasePassed }
    var target: RecordingTarget
    var title: String
    var clientName: String?
    var reason: Reason
    var id: RecordingTarget { target }

    static func all(in library: LibraryFile, now: Date = Date()) -> [FollowUp] {
        library.projects.flatMap { project -> [FollowUp] in
            let name = library.clients.first { $0.id == project.clientID }?.name
            return project.sketches.compactMap { sketch in
                guard sketch.status != .published else { return nil }
                let target = RecordingTarget(projectID: project.id, sketchID: sketch.id)
                if let answer = sketch.currentAnswer, !answer.isApproval {
                    return FollowUp(target: target, title: sketch.title, clientName: name, reason: .changesRequested(answer.comment))
                }
                if let date = sketch.publishAt, date < now {
                    return FollowUp(target: target, title: sketch.title, clientName: name, reason: .releasePassed)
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
            let parts = [when, item.clientID.flatMap { names[$0] }, item.place.isEmpty ? nil : item.place]
            all.append(Reminder(id: "app-\(item.id)", date: date, title: item.title,
                                body: parts.compactMap { $0 }.joined(separator: ", ")))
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
