import Foundation
import Observation
import SwiftUI
import UserNotifications

/// Il messaggio pronto: si legge, si ritocca e si apre WhatsApp. L'invio resta alla persona.
struct MessageSheet: View {
    let draft: MessageDraft
    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var kind: MessageKind
    @State private var text = ""
    @State private var editingStandard = false
    @State private var message: String?

    init(draft: MessageDraft) {
        self.draft = draft
        _kind = State(initialValue: draft.kinds.first ?? .reminder)
    }

    private var client: Client? { store.client(draft.clientID) }
    private var hasPhone: Bool { ContactLink.whatsApp(client?.phone ?? "") != nil }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                Text(client.map { "Per \($0.name)" } ?? "Messaggio").displayFont(36).foregroundStyle(Ink.text)
                if draft.kinds.count > 1 {
                    Picker("Messaggio", selection: $kind) {
                        ForEach(draft.kinds) { Text($0.label).tag($0) }
                    }
                }
                TextEditor(text: $text)
                    .scrollContentBackground(.hidden)
                    .font(.system(size: 18))
                    .foregroundStyle(Ink.text)
                    .padding(10)
                    .background(Ink.surface)
                if !hasPhone {
                    Text("Nella scheda non c'è un numero di telefono: il contatto lo scegli in WhatsApp.")
                        .font(.system(size: 14)).foregroundStyle(Ink.dim)
                }
                Button("Apri WhatsApp") { send() }
                    .buttonStyle(AccentButtonStyle())
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                ShareLink(item: text) { Text("Invia in un altro modo") }.buttonStyle(OutlineButtonStyle())
                Button("Cambia il testo predefinito") { editingStandard = true }
                    .font(.system(size: 16)).foregroundStyle(Ink.dim)
            }
            .padding(20)
            .screen()
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .darkNavigationBar()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Chiudi") { dismiss() } } }
            .sheet(isPresented: $editingStandard) {
                MessageTextSheet(kind: kind, text: store.messages.text(kind))
            }
            .messageAlert("Ciak", message: $message)
        }
        .tint(Ink.accent)
        .onAppear { if text.isEmpty { refill() } }
        .onChange(of: kind) { _, _ in refill() }
        .onChange(of: store.messages) { _, _ in refill() }
    }

    private func refill() { text = MessageText.fill(store.messages.text(kind), draft.values) }

    private func send() {
        guard let url = ContactLink.whatsApp(client?.phone ?? "", message: text) ?? ContactLink.whatsAppAnyone(text) else { return }
        openURL(url) { accepted in
            if accepted { dismiss() } else { message = "Non riesco ad aprire WhatsApp. Usa “Invia in un altro modo”." }
        }
    }
}

/// Modifica di un testo predefinito, con l'anteprima di come arriverà.
struct MessageTextSheet: View {
    let kind: MessageKind
    @State var text: String
    @Environment(LibraryStore.self) private var store

    var body: some View {
        EditSheet(title: kind.label, canSave: true, onSave: save) {
            Section {
                TextField("Testo", text: $text, axis: .vertical).lineLimit(4...14)
            } footer: {
                Text("Le parole tra parentesi graffe le riempie Ciak. Se un dato manca, per esempio il luogo, viene tolto da solo.")
            }
            Section("Aggiungi in fondo") {
                ForEach(kind.fields, id: \.self) { field in
                    Button("{\(field)}") { text += (text.isEmpty || text.hasSuffix(" ") ? "" : " ") + "{\(field)}" }
                }
            }
            Section("Esempio") { Text(MessageText.fill(text, kind.example)) }
            Section {
                Button("Torna al testo originale") { text = kind.standard }
            }
        }
    }

    private func save() {
        var settings = store.messages
        settings.set(text, for: kind)
        store.setMessages(settings)
    }
}

struct MessageSettingsView: View {
    @Environment(LibraryStore.self) private var store
    @State private var editing: MessageKind?

    var body: some View {
        InkForm {
            Section {
                ForEach(MessageKind.allCases) { kind in
                    Button { editing = kind } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(kind.label).foregroundStyle(Ink.text)
                            Text(store.messages.text(kind)).font(.system(size: 14)).foregroundStyle(Ink.dim)
                                .lineLimit(2).multilineTextAlignment(.leading)
                        }
                    }
                }
            } header: {
                Text("Testi predefiniti")
            } footer: {
                Text("Prima di ogni invio puoi ritoccare il singolo messaggio. Ciak apre WhatsApp, ma a inviare sei sempre tu.")
            }
            Section {
                Toggle("Avvisami il giorno prima", isOn: Binding(get: { store.messages.remindsDayBefore }, set: { on in
                    var settings = store.messages
                    settings.remindsDayBefore = on
                    store.setMessages(settings)
                }))
            } footer: {
                Text("Alle 10 del giorno prima di incontri, call, consegne e riprese con un cliente. Tocca l'avviso per aprire il messaggio già pronto.")
            }
        }
        .navigationTitle("Messaggi ai clienti")
        .navigationBarTitleDisplayMode(.inline)
        .darkNavigationBar()
        .sheet(item: $editing) { MessageTextSheet(kind: $0, text: store.messages.text($0)) }
    }
}

/// Riceve gli avvisi toccati. Se Ciak è bloccata, aspetta che venga sbloccata.
@MainActor
@Observable
final class MessageInbox: NSObject, UNUserNotificationCenterDelegate {
    var key: String?

    func start() { UNUserNotificationCenter.current().delegate = self }

    func open(_ url: URL) {
        let text = url.absoluteString
        if text.hasPrefix(ExportedEvent.scheme) { key = String(text.dropFirst(ExportedEvent.scheme.count)) }
    }

    // iOS pretende la risposta sul thread principale: con le versioni "async" non è garantito e l'app si chiuderebbe.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let id = response.notification.request.identifier
        if id.hasPrefix(ReminderScheduler.prefix) {
            let key = String(id.dropFirst(ReminderScheduler.prefix.count))
            Task { @MainActor in self.key = key }
        }
        completionHandler()
    }

    /// Senza questo, con l'app aperta l'avviso non si vedrebbe.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}
