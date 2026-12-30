import Foundation

/// I messaggi pronti per i clienti. Il testo si personalizza; si inviano sempre a mano.
enum MessageKind: String, Codable, CaseIterable, Identifiable {
    case reminder, confirmation, payment, dates
    var id: String { rawValue }

    var label: String {
        switch self {
        case .reminder: return "Promemoria impegno"
        case .confirmation: return "Richiesta di conferma"
        case .payment: return "Promemoria pagamento"
        case .dates: return "Proposta di date"
        }
    }

    /// I pezzi che Ciak sostituisce. Vanno scritti tra parentesi graffe.
    var fields: [String] {
        switch self {
        case .reminder, .confirmation: return ["nome", "impegno", "data", "ora", "luogo"]
        case .payment: return ["nome", "importo", "pacchetto", "scadenza"]
        case .dates: return ["nome", "date"]
        }
    }

    var standard: String {
        switch self {
        case .reminder:
            return """
            Ciao {nome}, ti ricordo {impegno} di {data} {ora} {luogo}.
            Se hai bisogno di spostare o disdire, scrivimi appena puoi così ci organizziamo per tempo. Grazie!
            """
        case .confirmation:
            return "Ciao {nome}, mi confermi {impegno} di {data} {ora} {luogo}? Se preferisci un altro momento, dimmelo pure."
        case .payment:
            return "Ciao {nome}, ti ricordo il pagamento di {importo} per {pacchetto}, {scadenza}. Se hai già provveduto, non considerare questo messaggio. Grazie!"
        case .dates:
            return "Ciao {nome}! Ti propongo questi orari:\n{date}\nQuale preferisci?"
        }
    }

    /// Valori finti, per far vedere come viene il messaggio mentre si modifica il testo.
    var example: [String: String] {
        ["nome": "Giulia", "impegno": "il nostro incontro", "data": "martedì 12 maggio", "ora": "alle 15:00",
         "luogo": "(Via Roma 10)", "importo": "300 €", "pacchetto": "Reel di maggio", "scadenza": "in scadenza il 31 maggio",
         "date": "- martedì 12 maggio alle 15:00\n- mercoledì 13 maggio alle 10:00"]
    }
}

struct MessageSettings: Codable, Hashable {
    /// Solo i testi cambiati: gli altri seguono quelli standard.
    var texts: [String: String] = [:]
    /// Avvisa il giorno prima di un impegno con un cliente, in tempo per scrivergli.
    var remindsDayBefore = true

    func text(_ kind: MessageKind) -> String { texts[kind.rawValue] ?? kind.standard }

    mutating func set(_ text: String, for kind: MessageKind) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        texts[kind.rawValue] = clean.isEmpty || clean == kind.standard ? nil : clean
    }
}

/// Un messaggio da preparare: a chi, e con quali dati.
struct MessageDraft: Identifiable, Hashable {
    var id = UUID()
    var clientID: UUID?
    /// Il primo è quello proposto; tra gli altri si può scegliere.
    var kinds: [MessageKind]
    var values: [String: String]
}

enum MessageText {
    /// Sostituisce i campi. Se un dato manca, sparisce insieme allo spazio o alla virgola che lo precede.
    static func fill(_ template: String, _ values: [String: String]) -> String {
        var result = ""
        var rest = Substring(template)
        while let open = rest.firstIndex(of: "{") {
            result += rest[..<open]
            guard let close = rest[open...].firstIndex(of: "}") else { rest = rest[open...]; return result + rest }
            let name = String(rest[rest.index(after: open)..<close]).trimmingCharacters(in: .whitespaces).lowercased()
            if let value = values[name] {
                if value.isEmpty {
                    while let last = result.last, last == " " || last == "," { result.removeLast() }
                } else {
                    result += value
                }
            } else {
                // Non è un campo conosciuto: resta com'è, così l'errore si vede prima di inviare.
                result += rest[open...close]
            }
            rest = rest[rest.index(after: close)...]
        }
        return result + rest
    }

    static func firstName(_ client: Client?) -> String {
        guard let client else { return "" }
        return client.person.split(separator: " ").first.map(String.init) ?? client.name
    }

    static func appointment(_ item: Appointment, client: Client?) -> MessageDraft {
        let what: String
        switch item.kind {
        case .meeting: what = "il nostro incontro"
        case .call: what = "la nostra call"
        case .editing: what = "la sessione di montaggio"
        case .delivery: what = "la consegna"
        case .personal: what = "il nostro impegno"
        }
        return event(what, date: item.start, isAllDay: item.isAllDay, place: item.place,
                     isConfirmed: item.isConfirmed, client: client)
    }

    static func shoot(_ day: Project, client: Client?) -> MessageDraft {
        event("la giornata di riprese", date: day.shootDate, isAllDay: !day.hasTime, place: "", isConfirmed: true, client: client)
    }

    private static func event(_ what: String, date: Date, isAllDay: Bool, place: String, isConfirmed: Bool,
                              client: Client?) -> MessageDraft {
        let place = place.trimmingCharacters(in: .whitespacesAndNewlines)
        return MessageDraft(clientID: client?.id, kinds: isConfirmed ? [.reminder, .confirmation] : [.confirmation, .reminder],
                            values: ["nome": firstName(client), "impegno": what,
                                     "data": Formatters.weekday.string(from: date),
                                     "ora": isAllDay ? "" : "alle \(Formatters.hour.string(from: date))",
                                     "luogo": place.isEmpty ? "" : "(\(place))"])
    }

    static func payment(_ package: ServicePackage, client: Client) -> MessageDraft {
        let due = package.dueDate.map {
            (package.status() == .overdue ? "scaduto il " : "in scadenza il ") + Formatters.day.string(from: $0)
        }
        return MessageDraft(clientID: client.id, kinds: [.payment],
                            values: ["nome": firstName(client), "importo": Formatters.euro(package.dueCents),
                                     "pacchetto": package.title, "scadenza": due ?? ""])
    }

    static func dates(_ days: [Availability.Day], client: Client?) -> MessageDraft {
        MessageDraft(clientID: client?.id, kinds: [.dates],
                     values: ["nome": firstName(client), "date": Availability.proposal(days)])
    }
}

/// Dove porta un avviso toccato o il link di un evento nel Calendario: `ciak://app-…`.
enum MessageLink {
    static func draft(for key: String, in library: LibraryFile) -> MessageDraft? {
        // L'avviso del giorno prima ha un prefisso suo.
        let key = key.hasPrefix("msg-") ? String(key.dropFirst(4)) : key
        guard key.count > 4, let id = UUID(uuidString: String(key.dropFirst(4))) else { return nil }
        func client(_ id: UUID?) -> Client? { library.clients.first { $0.id == id } }

        if key.hasPrefix("app-"), let item = library.appointments?.first(where: { $0.id == id }), let who = client(item.clientID) {
            return MessageText.appointment(item, client: who)
        }
        if key.hasPrefix("set-"), let day = library.projects.first(where: { $0.id == id }), let who = client(day.clientID) {
            return MessageText.shoot(day, client: who)
        }
        return nil
    }
}
