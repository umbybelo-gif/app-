import Foundation
import SwiftUI

struct ClientPicker: View {
    @Binding var selection: UUID?
    @Environment(LibraryStore.self) private var store

    var body: some View {
        Picker("Cliente", selection: $selection) {
            Text("Nessuno").tag(UUID?.none)
            ForEach(store.clients.filter { !$0.isArchived || $0.id == selection }) { client in
                Text(client.name).tag(UUID?.some(client.id))
            }
        }
    }
}

struct AppointmentEditSheet: View {
    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Appointment
    @State private var hasAlert: Bool
    @State private var alertBefore: Int
    private let isNew: Bool

    init(existing: Appointment?, day: Date, clientID: UUID? = nil) {
        isNew = existing == nil
        let start = existing?.start ?? Self.suggestedStart(on: day)
        _draft = State(initialValue: existing ?? Appointment(title: "", clientID: clientID, start: start))
        _hasAlert = State(initialValue: existing == nil || existing?.alertBefore != nil)
        _alertBefore = State(initialValue: existing?.alertBefore ?? 30)
    }

    /// La prossima ora piena se è oggi, altrimenti le dieci.
    static func suggestedStart(on day: Date, now: Date = Date(), calendar: Calendar = .current) -> Date {
        let hour = calendar.isDate(day, inSameDayAs: now) ? min(calendar.component(.hour, from: now) + 1, 23) : 10
        return calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day) ?? day
    }

    private var cleanTitle: String { draft.title.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        EditSheet(title: isNew ? "Nuovo appuntamento" : "Appuntamento", canSave: !cleanTitle.isEmpty, onSave: save) {
            Section {
                TextField("Di cosa si tratta", text: $draft.title)
                Picker("Tipo", selection: $draft.kind) {
                    ForEach(Appointment.Kind.allCases) { Text($0.label).tag($0) }
                }
                ClientPicker(selection: $draft.clientID)
            }
            Section {
                Toggle("Tutto il giorno", isOn: $draft.isAllDay)
                if draft.isAllDay {
                    DatePicker("Giorno", selection: $draft.start, displayedComponents: .date)
                } else {
                    DatePicker("Inizio", selection: $draft.start, displayedComponents: [.date, .hourAndMinute])
                    Picker("Durata", selection: $draft.minutes) {
                        ForEach([15, 30, 45, 60, 90, 120, 180, 240, 480], id: \.self) { Text(Self.length($0)).tag($0) }
                    }
                }
                Toggle("Avvisami", isOn: $hasAlert)
                if hasAlert && !draft.isAllDay {
                    Picker("Quanto prima", selection: $alertBefore) {
                        ForEach([0, 10, 30, 60, 120, 1440], id: \.self) { Text(Self.advance($0)).tag($0) }
                    }
                }
            }
            Section {
                TextField("Luogo", text: $draft.place)
                TextField("Note", text: $draft.notes, axis: .vertical).lineLimit(2...8)
                if let url = ContactLink.map(draft.place) { Link("Apri in Mappe", destination: url) }
            }
            if !isNew {
                Section {
                    Button("Elimina appuntamento", role: .destructive) {
                        store.deleteAppointment(draft.id)
                        dismiss()
                    }
                }
            }
        }
    }

    private static func length(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes) minuti" }
        let hours = Formatters.count(minutes / 60, "ora", "ore")
        return minutes % 60 == 0 ? hours : "\(hours) e \(minutes % 60)"
    }

    private static func advance(_ minutes: Int) -> String {
        switch minutes {
        case 0: return "All'inizio"
        case 1440: return "Un giorno prima"
        default: return "\(length(minutes)) prima"
        }
    }

    private func save() {
        draft.title = cleanTitle
        draft.alertBefore = hasAlert ? alertBefore : nil
        store.saveAppointment(draft)
    }
}

struct TodoEditSheet: View {
    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var draft: TodoItem
    @State private var hasDate: Bool
    @State private var date: Date
    private let isNew: Bool

    init(existing: TodoItem?, day: Date?) {
        isNew = existing == nil
        _draft = State(initialValue: existing ?? TodoItem(title: ""))
        _hasDate = State(initialValue: existing == nil ? day != nil : existing?.dueDate != nil)
        _date = State(initialValue: existing?.dueDate ?? day ?? Date())
    }

    private var cleanTitle: String { draft.title.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        EditSheet(title: isNew ? "Nuova cosa da fare" : "Da fare", canSave: !cleanTitle.isEmpty, onSave: save) {
            Section {
                TextField("Cosa c'è da fare", text: $draft.title, axis: .vertical).lineLimit(1...4)
                ClientPicker(selection: $draft.clientID)
                Toggle("Importante", isOn: $draft.isImportant)
            }
            Section {
                Toggle("Ha una data", isOn: $hasDate)
                if hasDate { DatePicker("Entro", selection: $date, displayedComponents: .date) }
            } footer: {
                Text(hasDate ? "Quel giorno ricevi un avviso alle 9." : "Resta in elenco finché non la completi.")
            }
            Section("Note") {
                TextField("Dettagli", text: $draft.notes, axis: .vertical).lineLimit(2...8)
            }
            if !isNew {
                Section {
                    Button("Elimina", role: .destructive) {
                        store.deleteTodo(draft.id)
                        dismiss()
                    }
                }
            }
        }
    }

    private func save() {
        draft.title = cleanTitle
        draft.dueDate = hasDate ? date : nil
        store.saveTodo(draft)
    }
}

/// Programma un contenuto anche se non è ancora stato girato.
struct ReleaseSheet: View {
    @Environment(LibraryStore.self) private var store
    @State private var title = ""
    @State private var clientID: UUID?
    @State private var platform = "Instagram"
    @State private var date: Date

    init(day: Date, clientID: UUID? = nil) {
        _clientID = State(initialValue: clientID)
        _date = State(initialValue: Calendar.current.date(bySettingHour: 18, minute: 0, second: 0, of: day) ?? day)
    }

    private var cleanTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        EditSheet(title: "Nuova uscita", canSave: !cleanTitle.isEmpty, onSave: save) {
            Section {
                TextField("Titolo del contenuto", text: $title)
                ClientPicker(selection: $clientID)
                Picker("Piattaforma", selection: $platform) {
                    Text("Da decidere").tag("")
                    ForEach(ContentEditSheet.platforms, id: \.self) { Text($0).tag($0) }
                }
                DatePicker("Esce il", selection: $date, displayedComponents: [.date, .hourAndMinute])
            } footer: {
                Text("Crea una clip da girare in “Contenuti programmati” del cliente. Se la clip esiste già, dalle una data aprendola e toccando “Pubblicazione”.")
            }
        }
    }

    private func save() { store.planRelease(title: cleanTitle, clientID: clientID, date: date, platform: platform) }
}
