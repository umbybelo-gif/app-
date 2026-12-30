import Foundation
import PhotosUI
import SwiftUI

/// Cornice comune dei fogli di modifica.
struct EditSheet<Content: View>: View {
    let title: String
    let canSave: Bool
    let onSave: () -> Void
    @ViewBuilder let content: () -> Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            InkForm { content() }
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

/// Etichetta a sinistra, valore a destra: ogni informazione ha il suo posto.
struct FieldRow: View {
    let label: String
    let prompt: String
    @Binding var text: String

    var body: some View {
        HStack(spacing: 12) {
            Text(label).foregroundStyle(Ink.dim).frame(width: 96, alignment: .leading)
            TextField(prompt, text: $text)
        }
    }
}

struct ClientEditSheet: View {
    let existing: Client?
    @Environment(LibraryStore.self) private var store
    @State private var draft: Client
    @State private var photo: PhotosPickerItem?
    @State private var newPhoto: Data?
    @State private var message: String?

    init(existing: Client?, draft: Client? = nil) {
        self.existing = existing
        _draft = State(initialValue: draft ?? existing ?? Client(name: ""))
    }

    private var cleanName: String { draft.name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        EditSheet(title: existing == nil ? "Nuovo cliente" : "Modifica scheda",
                  canSave: !cleanName.isEmpty, onSave: save) {
            Section {
                HStack(spacing: 16) {
                    ClientPhoto(client: draft, width: 84, height: 105, preview: newPhoto)
                    VStack(alignment: .leading, spacing: 14) {
                        PhotosPicker(selection: $photo, matching: .images) {
                            Text(newPhoto == nil && draft.photoFile == nil ? "Scegli una foto" : "Cambia foto")
                                .fontWeight(.semibold)
                        }
                        if newPhoto != nil || draft.photoFile != nil {
                            Button("Togli la foto", role: .destructive) {
                                newPhoto = nil
                                photo = nil
                                draft.photoFile = nil
                            }
                        }
                    }
                    .buttonStyle(.borderless)
                }
            }
            Section("Chi è") {
                FieldRow(label: "Nome", prompt: "Attività o cliente", text: $draft.name)
                FieldRow(label: "Referente", prompt: "Con chi parli", text: $draft.person)
                FieldRow(label: "Settore", prompt: "Es. estetica, ristorante", text: $draft.sector)
            }
            Section("Contatti") {
                FieldRow(label: "Telefono", prompt: "+39 333 1234567", text: $draft.phone).keyboardType(.phonePad)
                FieldRow(label: "Email", prompt: "nome@esempio.it", text: $draft.email)
                    .keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                FieldRow(label: "Indirizzo", prompt: "Via, città", text: $draft.address)
            }
            Section("Online") {
                FieldRow(label: "Instagram", prompt: "nomeutente", text: $draft.instagram)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                FieldRow(label: "TikTok", prompt: "nomeutente", text: $draft.tiktok)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                FieldRow(label: "Sito", prompt: "esempio.it", text: $draft.website)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            Section("Note private") {
                TextField("Gusti, preferenze, accordi…", text: $draft.notes, axis: .vertical).lineLimit(3...10)
            }
        }
        .onChange(of: draft) { _, new in FormDrafts.save(new, FormDrafts.client) }
        // Salvata o annullata: la bozza non serve più.
        .onDisappear { FormDrafts.clear(FormDrafts.client) }
        .onChange(of: photo) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let small = ClientPhotos.resized(data) {
                    newPhoto = small
                } else {
                    message = "Questa foto non si può usare. Provane un'altra."
                }
            }
        }
        .messageAlert("Ciak", message: $message)
    }

    private func save() {
        var client = draft
        client.name = cleanName
        // Si salva solo il nome utente, comunque sia stato incollato il profilo.
        client.instagram = ContactLink.handle(draft.instagram) ?? draft.instagram
        client.tiktok = ContactLink.handle(draft.tiktok) ?? draft.tiktok

        if let newPhoto {
            let name = "\(UUID().uuidString).jpg"
            if (try? newPhoto.write(to: LibraryStore.photoURL(name), options: .atomic)) != nil { client.photoFile = name }
        }
        if let old = existing?.photoFile, old != client.photoFile { store.removePhoto(old) }

        if let existing {
            // Solo i campi di questa scheda: pacchetti e cartella Drive possono essere cambiati nel frattempo.
            store.updateClient(existing.id) {
                $0.name = client.name; $0.person = client.person; $0.sector = client.sector
                $0.phone = client.phone; $0.email = client.email; $0.address = client.address
                $0.instagram = client.instagram; $0.tiktok = client.tiktok; $0.website = client.website
                $0.notes = client.notes; $0.photoFile = client.photoFile
            }
        } else {
            store.addClient(client)
        }
    }
}

struct PackageEditSheet: View {
    let clientID: UUID
    let existing: ServicePackage?
    @Environment(LibraryStore.self) private var store
    @State private var title: String
    @State private var details: String
    @State private var amount: String
    @State private var contentCount: Int
    @State private var date: Date
    @State private var hasDue: Bool
    @State private var dueDate: Date

    init(clientID: UUID, existing: ServicePackage?) {
        self.clientID = clientID
        self.existing = existing
        _title = State(initialValue: existing?.title ?? "")
        _details = State(initialValue: existing?.details ?? "")
        _amount = State(initialValue: existing.map { Formatters.editable($0.amountCents) } ?? "")
        _contentCount = State(initialValue: existing?.contentCount ?? 0)
        _date = State(initialValue: existing?.date ?? Date())
        _hasDue = State(initialValue: existing?.dueDate != nil)
        _dueDate = State(initialValue: existing?.dueDate
            ?? Calendar.current.date(byAdding: .day, value: 30, to: Date()) ?? Date())
    }

    private var cents: Int? { Formatters.cents(from: amount).flatMap { $0 > 0 ? $0 : nil } }

    var body: some View {
        EditSheet(title: existing == nil ? "Nuovo pacchetto" : "Modifica pacchetto",
                  canSave: cents != nil, onSave: save) {
            Section("Cosa comprende") {
                FieldRow(label: "Nome", prompt: "Es. Reel di gennaio", text: $title)
                Stepper(contentCount == 0 ? "Numero contenuti non fissato" : Formatters.count(contentCount, "contenuto", "contenuti"),
                        value: $contentCount, in: 0...200)
                TextField("Dettagli degli accordi", text: $details, axis: .vertical).lineLimit(2...6)
            }
            Section("Quanto e quando") {
                FieldRow(label: "Importo €", prompt: "800", text: $amount).keyboardType(.decimalPad)
                DatePicker("Concordato il", selection: $date, displayedComponents: .date)
                Toggle("Ha una scadenza", isOn: $hasDue)
                if hasDue { DatePicker("Da pagare entro", selection: $dueDate, displayedComponents: .date) }
            }
        }
    }

    private func save() {
        guard let cents else { return }
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        // Si riparte dalla versione attuale, per non perdere pagamenti registrati nel frattempo.
        let current = store.client(clientID)?.packages.first { $0.id == existing?.id }
        var package = current ?? existing ?? ServicePackage(title: "")
        package.title = clean.isEmpty ? "Pacchetto" : clean
        package.details = details
        package.contentCount = contentCount
        package.amountCents = cents
        package.date = date
        package.dueDate = hasDue ? dueDate : nil
        store.savePackage(package, for: clientID)
    }
}

struct PaymentEditSheet: View {
    let clientID: UUID
    let package: ServicePackage
    @Environment(LibraryStore.self) private var store
    @State private var amount: String
    @State private var date = Date()
    @State private var method = PaymentMethod.transfer
    @State private var note = ""

    init(clientID: UUID, package: ServicePackage) {
        self.clientID = clientID
        self.package = package
        _amount = State(initialValue: Formatters.editable(package.dueCents))
        _method = State(initialValue: package.payments.first?.method ?? .transfer)
    }

    private var cents: Int? { Formatters.cents(from: amount).flatMap { $0 > 0 ? $0 : nil } }

    var body: some View {
        EditSheet(title: "Pagamento ricevuto", canSave: cents != nil, onSave: save) {
            Section {
                FieldRow(label: "Importo €", prompt: "0", text: $amount).keyboardType(.decimalPad)
                DatePicker("Ricevuto il", selection: $date, displayedComponents: .date)
                Picker("Come", selection: $method) {
                    ForEach(PaymentMethod.allCases) { Text($0.label).tag($0) }
                }
                FieldRow(label: "Nota", prompt: "Facoltativa", text: $note)
            } footer: {
                Text(footer)
            }
        }
    }

    private var footer: String {
        guard let cents else { return "Scrivi quanto hai ricevuto." }
        let left = package.dueCents - cents
        if left > 0 { return "È un acconto: resteranno da incassare \(Formatters.euro(left))." }
        return left == 0 ? "Con questo pagamento il pacchetto è saldato."
                         : "Sono \(Formatters.euro(-left)) in più di quanto manca."
    }

    private func save() {
        guard let cents else { return }
        store.editPackage(package.id, of: clientID) {
            $0.payments.append(Payment(amountCents: cents, date: date, method: method, note: note))
        }
    }
}

struct DayEditSheet: View {
    let existing: Project?
    @Environment(LibraryStore.self) private var store
    @State private var name: String
    @State private var date: Date
    @State private var hasTime: Bool
    @State private var minutes: Int
    @State private var isInAgenda: Bool
    @State private var clientID: UUID?

    /// Con `minutes` la giornata nasce già con un orario preciso.
    init(existing: Project?, clientID: UUID?, start: Date = AppointmentEditSheet.suggestedStart(on: Date()), minutes: Int? = nil) {
        self.existing = existing
        _name = State(initialValue: existing?.name ?? "")
        _date = State(initialValue: existing?.shootDate ?? start)
        _hasTime = State(initialValue: existing?.hasTime ?? (minutes != nil))
        _minutes = State(initialValue: existing?.minutes ?? minutes ?? 240)
        _isInAgenda = State(initialValue: !(existing?.isOffAgenda ?? false))
        _clientID = State(initialValue: clientID)
    }

    private var isPlanning: Bool { existing?.isPlanning ?? false }

    var body: some View {
        EditSheet(title: existing == nil ? "Nuova giornata" : "Modifica giornata", canSave: true, onSave: save) {
            Section {
                TextField("Nome, es. Studio o Esterni", text: $name)
                if !isPlanning {
                    DatePicker("Data", selection: $date, displayedComponents: hasTime ? [.date, .hourAndMinute] : .date)
                    Toggle("In agenda", isOn: $isInAgenda)
                    Toggle("Con orario", isOn: $hasTime)
                    if hasTime {
                        Picker("Durata", selection: $minutes) {
                            ForEach(Formatters.durations(including: minutes), id: \.self) { Text(Formatters.length($0)).tag($0) }
                        }
                    }
                }
                ClientPicker(selection: $clientID)
            } footer: {
                if !isPlanning && !hasTime { Text("Senza orario, in agenda tutto il giorno risulta occupato.") }
            }
        }
    }

    private func save() {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let id = existing?.id ?? store.addProject(name: clean, clientID: clientID, shootDate: date).id
        store.editProject(id) { project in
            if !clean.isEmpty { project.name = clean }
            project.shootDate = date
            project.hasTime = hasTime
            project.minutes = minutes
            project.isOffAgenda = !isInAgenda
            project.clientID = clientID
        }
    }
}
