import Foundation
import PhotosUI
import SwiftUI

/// Avanzamento ed errori del portale, in alto nella schermata iniziale.
struct PortalBanner: View {
    @Environment(PortalManager.self) private var portal

    var body: some View {
        if let step = portal.step {
            HStack(spacing: 12) {
                ProgressView().tint(Ink.accent)
                Text(step).font(.system(size: 13)).lineLimit(2)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
            .background(Ink.surfaceHigh)
        } else if let error = portal.error {
            HStack(spacing: 12) {
                Text(error).font(.system(size: 13)).lineLimit(4)
                Spacer(minLength: 0)
                Button("Riprova") { portal.sync() }.font(.system(size: 13, weight: .bold)).foregroundStyle(Ink.gold)
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
            .background(Ink.surfaceHigh)
        }
    }
}

// MARK: - Programmazione di una clip

struct ContentCard: View {
    let target: RecordingTarget
    let sketch: Sketch
    @State private var editing = false

    var body: some View {
        Button { editing = true } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Pubblicazione").techFont(9, weight: .bold).foregroundStyle(Ink.faint)
                    Spacer()
                    TechChip(text: sketch.isOnPortal ? "visibile al cliente" : "solo per te",
                             icon: sketch.isOnPortal ? "eye.fill" : "eye.slash",
                             tint: sketch.isOnPortal ? Ink.good : Ink.dim)
                }
                Text(sketch.publishAt.map { Formatters.date.string(from: $0) } ?? "Data da decidere")
                    .font(.system(size: 16, weight: .semibold)).foregroundStyle(Ink.text)
                if let answer = sketch.currentAnswer {
                    Text(answer.isApproval ? "Approvato da \(answer.author)" : "\(answer.author): \(answer.comment)")
                        .font(.system(size: 14))
                        .foregroundStyle(answer.isApproval ? Ink.good : Ink.gold)
                        .multilineTextAlignment(.leading)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .card(radius: 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $editing) { ContentEditSheet(target: target, sketch: sketch) }
    }
}

struct ContentEditSheet: View {
    let target: RecordingTarget
    @Environment(LibraryStore.self) private var store
    @Environment(PortalManager.self) private var portal

    @State private var hasDate: Bool
    @State private var date: Date
    @State private var platform: String
    @State private var caption: String
    @State private var isOnPortal: Bool
    @State private var picked: PhotosPickerItem?
    @State private var showPicker = false
    @State private var importing = false
    @State private var message: String?

    private static let platforms = ["Instagram", "TikTok", "YouTube", "Facebook", "LinkedIn"]

    init(target: RecordingTarget, sketch: Sketch) {
        self.target = target
        _hasDate = State(initialValue: sketch.publishAt != nil)
        _date = State(initialValue: sketch.publishAt ?? Date())
        _platform = State(initialValue: sketch.platform)
        _caption = State(initialValue: sketch.caption)
        _isOnPortal = State(initialValue: sketch.isOnPortal)
    }

    private var hasClient: Bool { store.client(store.project(target.projectID)?.clientID) != nil }
    private var hasFinal: Bool { store.sketch(target)?.finalFile != nil }

    var body: some View {
        EditSheet(title: "Pubblicazione", canSave: !importing, onSave: save) {
            Section {
                Toggle("Data decisa", isOn: $hasDate)
                if hasDate {
                    DatePicker("Quando", selection: $date, displayedComponents: [.date, .hourAndMinute])
                }
                Picker("Piattaforma", selection: $platform) {
                    Text("Da decidere").tag("")
                    ForEach(Self.platforms, id: \.self) { Text($0).tag($0) }
                }
            }
            Section("Testo del post") {
                TextField("Testo e hashtag", text: $caption, axis: .vertical).lineLimit(4...14)
            }
            Section {
                Button(importing ? "Importo…" : (hasFinal ? "Sostituisci il video montato" : "Scegli il video montato")) {
                    showPicker = true
                }
                .disabled(importing)
                if hasFinal {
                    Button("Togli il video montato", role: .destructive) { store.removeFinal(of: target) }
                }
            } footer: {
                Text(hasFinal ? "Video montato presente. Il cliente ne vede una copia leggera."
                              : "Senza video il cliente vede solo la programmazione, e non può ancora approvare.")
            }
            Section {
                Toggle("Visibile al cliente", isOn: $isOnPortal).disabled(!hasClient)
            } footer: {
                Text(hasClient
                     ? "Vanno online titolo, data, piattaforma, testo, stato e anteprima. Copione, note e pagamenti no."
                     : "Prima assegna la giornata a un cliente.")
            }
        }
        .photosPicker(isPresented: $showPicker, selection: $picked, matching: .videos)
        .onChange(of: picked) { _, item in
            if let item { importFinal(item) }
        }
        .messageAlert("Ciak", message: $message)
    }

    private func importFinal(_ item: PhotosPickerItem) {
        importing = true
        Task {
            do {
                guard let video = try await item.loadTransferable(type: PickedVideo.self) else {
                    throw PortalError.invalid("Questo video non si può importare.")
                }
                defer { try? FileManager.default.removeItem(at: video.url) }
                try store.setFinal(from: video.url, for: target)
            } catch {
                message = error.localizedDescription
            }
            picked = nil
            importing = false
        }
    }

    private func save() {
        store.editSketch(target) {
            $0.publishAt = hasDate ? date : nil
            $0.platform = platform
            $0.caption = caption
            $0.isOnPortal = isOnPortal && hasClient
        }
        portal.sync()
    }
}

// MARK: - Calendario

struct CalendarView: View {
    @Environment(LibraryStore.self) private var store
    @State private var showPast = false

    struct Entry: Identifiable {
        var target: RecordingTarget
        var sketch: Sketch
        var client: String
        var date: Date
        var id: UUID { sketch.id }
    }

    static func entries(in store: LibraryStore) -> [Entry] {
        store.projects.flatMap { project in
            project.sketches.compactMap { sketch in
                sketch.publishAt.map {
                    Entry(target: RecordingTarget(projectID: project.id, sketchID: sketch.id), sketch: sketch,
                          client: store.client(project.clientID)?.name ?? "Senza cliente", date: $0)
                }
            }
        }
        .sorted { $0.date < $1.date }
    }

    static func upcoming(in store: LibraryStore) -> [Entry] {
        let today = Calendar.current.startOfDay(for: Date())
        return entries(in: store).filter { $0.date >= today }
    }

    private var days: [(day: Date, entries: [Entry])] {
        let list = showPast ? Self.entries(in: store) : Self.upcoming(in: store)
        return Dictionary(grouping: list) { Calendar.current.startOfDay(for: $0.date) }
            .sorted { $0.key < $1.key }
            .map { (day: $0.key, entries: $0.value) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if days.isEmpty {
                    EmptyStateView(icon: "calendar", title: "Niente in programma",
                                   message: "Apri una clip e tocca “Pubblicazione” per darle una data.")
                }
                ForEach(days, id: \.day) { group in
                    VStack(alignment: .leading, spacing: 8) {
                        SectionHeader(title: Formatters.weekday.string(from: group.day))
                        ForEach(group.entries) { entry in row(entry) }
                    }
                }
                Button(showPast ? "Nascondi i giorni passati" : "Mostra i giorni passati") { showPast.toggle() }
                    .font(.system(size: 13)).foregroundStyle(Ink.dim)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
        }
        .screen()
        .navigationTitle("Calendario")
        .navigationBarTitleDisplayMode(.inline)
        .darkNavigationBar()
    }

    private func row(_ entry: Entry) -> some View {
        NavigationLink { SketchDetailView(target: entry.target) } label: {
            HStack(spacing: 12) {
                Text(Formatters.hour.string(from: entry.date))
                    .font(.system(size: 14, weight: .bold, design: .monospaced)).foregroundStyle(Ink.accent)
                VStack(alignment: .leading, spacing: 4) {
                    Text(entry.sketch.title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Ink.text)
                    Text(entry.sketch.platform.isEmpty ? entry.client : "\(entry.client), \(entry.sketch.platform)")
                        .font(.system(size: 12)).foregroundStyle(Ink.dim)
                }
                Spacer(minLength: 0)
                Image(systemName: icon(entry.sketch)).foregroundStyle(tint(entry.sketch))
            }
            .padding(14)
            .card(radius: 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func icon(_ sketch: Sketch) -> String {
        guard let answer = sketch.currentAnswer else { return sketch.status.icon }
        return answer.isApproval ? "hand.thumbsup.fill" : "text.bubble.fill"
    }

    private func tint(_ sketch: Sketch) -> Color {
        guard let answer = sketch.currentAnswer else { return sketch.status.tint }
        return answer.isApproval ? Ink.good : Ink.gold
    }
}

// MARK: - Accessi di un cliente

struct PortalAccessView: View {
    let client: Client
    @Environment(PortalManager.self) private var portal
    @Environment(\.dismiss) private var dismiss
    @State private var emails: [String] = []
    @State private var newEmail = ""
    @State private var busy = false
    @State private var message: String?

    var body: some View {
        NavigationStack {
            Form {
                if portal.isConnected {
                    Section {
                        ForEach(emails, id: \.self) { email in
                            HStack {
                                Text(email)
                                Spacer()
                                Button("Togli", role: .destructive) { run { try await portal.revoke(email, for: client) } }
                            }
                        }
                        TextField("Email del cliente", text: $newEmail)
                            .keyboardType(.emailAddress)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button("Dai accesso") {
                            run {
                                try await portal.allow(newEmail, for: client)
                                newEmail = ""
                            }
                        }
                        .disabled(newEmail.isEmpty)
                    } footer: {
                        Text("Chi è in elenco entra nel sito con un codice ricevuto via email e vede solo i contenuti di \(client.name) che hai reso visibili. Togliendolo l'accesso finisce subito; un video già aperto resta visibile al massimo dieci minuti.")
                    }
                } else {
                    Section { Text(PortalError.notConnected.localizedDescription) }
                }
            }
            .darkForm()
            .disabled(busy)
            .navigationTitle("Accesso al portale")
            .navigationBarTitleDisplayMode(.inline)
            .darkNavigationBar()
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fine") { dismiss() } } }
            .messageAlert("Ciak", message: $message)
        }
        .tint(Ink.accent)
        .task { if portal.isConnected { run {} } }
    }

    private func run(_ work: @escaping () async throws -> Void) {
        busy = true
        Task {
            do {
                try await work()
                emails = try await portal.emails(of: client)
            } catch {
                message = error.localizedDescription
            }
            busy = false
        }
    }
}

// MARK: - Collegamento

struct PortalSettingsView: View {
    @Environment(PortalManager.self) private var portal
    @State private var url = ""
    @State private var key = ""
    @State private var email = ""
    @State private var code = ""
    @State private var codeSent = false
    @State private var busy = false
    @State private var message: String?

    var body: some View {
        Form {
            if portal.isConnected {
                Section {
                    Label("Portale collegato", systemImage: "checkmark.circle.fill").foregroundStyle(Ink.good)
                    Button("Aggiorna adesso") { portal.sync() }
                    Button("Scollega", role: .destructive) { run { await portal.disconnect() } }
                } footer: {
                    Text("L'app si allinea da sola quando la apri e quando modifichi una pubblicazione.")
                }
            } else {
                Section {
                    TextField("https://….supabase.co", text: $url)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("Chiave publishable", text: $key, axis: .vertical)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("La tua email di titolare", text: $email)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Inviami il codice") {
                        run {
                            try await portal.requestCode(url: url, key: key, email: email)
                            codeSent = true
                        }
                    }
                    .disabled(url.isEmpty || key.isEmpty || email.isEmpty)
                } footer: {
                    Text("I passaggi per creare il portale sono in Portale/LEGGIMI.md.")
                }
                if codeSent {
                    Section {
                        TextField("Codice ricevuto via email", text: $code).keyboardType(.numberPad)
                        Button("Collega") { run { try await portal.confirm(email: email, code: code); code = "" } }
                            .disabled(code.isEmpty)
                    }
                }
            }
        }
        .darkForm()
        .disabled(busy)
        .overlay { if busy { ProgressView().tint(Ink.accent) } }
        .navigationTitle("Portale clienti")
        .navigationBarTitleDisplayMode(.inline)
        .darkNavigationBar()
        .onAppear { url = portal.url; key = portal.key }
        .messageAlert("Ciak", message: $message)
    }

    private func run(_ work: @escaping () async throws -> Void) {
        busy = true
        Task {
            do { try await work() } catch { message = error.localizedDescription }
            busy = false
        }
    }
}
