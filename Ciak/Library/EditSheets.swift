import Foundation
import SwiftUI

/// Cornice comune dei fogli di modifica.
private struct EditSheet<Content: View>: View {
    let title: String
    let canSave: Bool
    let onSave: () -> Void
    @ViewBuilder let content: () -> Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form { content() }
                .darkForm()
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .darkNavigationBar()
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Salva") { onSave(); dismiss() }.disabled(!canSave)
                    }
                }
        }
        .tint(Ink.accent)
    }
}

struct ClientEditSheet: View {
    let existing: Client?
    @Environment(LibraryStore.self) private var store
    @State private var name: String
    @State private var contact: String
    @State private var notes: String

    init(existing: Client?) {
        self.existing = existing
        _name = State(initialValue: existing?.name ?? "")
        _contact = State(initialValue: existing?.contact ?? "")
        _notes = State(initialValue: existing?.notes ?? "")
    }

    private var cleanName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        EditSheet(title: existing == nil ? "Nuovo cliente" : "Modifica cliente",
                  canSave: !cleanName.isEmpty, onSave: save) {
            Section {
                TextField("Nome", text: $name)
                TextField("Telefono, Instagram, email…", text: $contact)
            }
            Section("Note") {
                TextField("Solo per te: non vengono mai inviate", text: $notes, axis: .vertical).lineLimit(3...10)
            }
        }
    }

    private func save() {
        if let existing {
            store.updateClient(existing.id) { $0.name = cleanName; $0.contact = contact; $0.notes = notes }
        } else {
            store.addClient(Client(name: cleanName, contact: contact, notes: notes))
        }
    }
}

struct PackageEditSheet: View {
    let clientID: UUID
    let existing: ServicePackage?
    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var amount: String
    @State private var date: Date
    @State private var isPaid: Bool
    @State private var paidAt: Date

    init(clientID: UUID, existing: ServicePackage?) {
        self.clientID = clientID
        self.existing = existing
        _title = State(initialValue: existing?.title ?? "")
        _amount = State(initialValue: existing.map { package in
            let cents = package.amountCents
            return cents % 100 == 0 ? "\(cents / 100)" : String(format: "%d,%02d", cents / 100, cents % 100)
        } ?? "")
        _date = State(initialValue: existing?.date ?? Date())
        _isPaid = State(initialValue: existing?.isPaid ?? false)
        _paidAt = State(initialValue: existing?.paidAt ?? Date())
    }

    var body: some View {
        EditSheet(title: existing == nil ? "Nuovo pacchetto" : "Pacchetto",
                  canSave: Formatters.cents(from: amount) != nil, onSave: save) {
            Section {
                TextField("Nome, es. 8 reel gennaio", text: $title)
                TextField("Importo in euro", text: $amount).keyboardType(.decimalPad)
                DatePicker("Data", selection: $date, displayedComponents: .date)
            }
            Section {
                Toggle("Pagato", isOn: $isPaid)
                if isPaid { DatePicker("Pagato il", selection: $paidAt, displayedComponents: .date) }
            }
            if let existing {
                Section {
                    Button("Elimina pacchetto", role: .destructive) {
                        store.deletePackage(existing.id, of: clientID)
                        dismiss()
                    }
                }
            }
        }
    }

    private func save() {
        guard let cents = Formatters.cents(from: amount) else { return }
        var package = existing ?? ServicePackage(title: "")
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        package.title = clean.isEmpty ? "Pacchetto" : clean
        package.amountCents = cents
        package.date = date
        package.paidAt = isPaid ? paidAt : nil
        store.savePackage(package, for: clientID)
    }
}

struct DayEditSheet: View {
    let existing: Project?
    @Environment(LibraryStore.self) private var store
    @State private var name: String
    @State private var date: Date
    @State private var clientID: UUID?

    init(existing: Project?, clientID: UUID?) {
        self.existing = existing
        _name = State(initialValue: existing?.name ?? "")
        _date = State(initialValue: existing?.shootDate ?? Date())
        _clientID = State(initialValue: clientID)
    }

    var body: some View {
        EditSheet(title: existing == nil ? "Nuova giornata" : "Modifica giornata", canSave: true, onSave: save) {
            Section {
                TextField("Nome, es. Studio o Esterni", text: $name)
                DatePicker("Data", selection: $date, displayedComponents: .date)
                Picker("Cliente", selection: $clientID) {
                    Text("Nessuno").tag(UUID?.none)
                    ForEach(store.clients) { client in Text(client.name).tag(UUID?.some(client.id)) }
                }
            }
        }
    }

    private func save() {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let existing {
            store.editProject(existing.id) { project in
                if !clean.isEmpty { project.name = clean }
                project.shootDate = date
                project.clientID = clientID
            }
        } else {
            store.addProject(name: clean, clientID: clientID, shootDate: date)
        }
    }
}
