import Foundation
import SwiftUI

/// Collegamento a Google Drive e Telegram, e copie di sicurezza.
struct ConnectionsView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(DeliveryManager.self) private var delivery

    @State private var clientID = ""
    @State private var botToken = ""
    @State private var chatID = ""
    @State private var chats: [TelegramChat] = []
    @State private var backups: [DriveFile] = []
    @State private var pendingRestore: DriveFile?
    @State private var busy = false
    @State private var message: String?

    private var google: GoogleAuth { delivery.google }

    var body: some View {
        Form {
            driveSection
            telegramSection
            if google.isConnected { backupSection }
        }
        .darkForm()
        .disabled(busy)
        .overlay { if busy { ProgressView().tint(Ink.accent) } }
        .navigationTitle("Invio al montaggio")
        .navigationBarTitleDisplayMode(.inline)
        .darkNavigationBar()
        .onAppear {
            clientID = google.clientID
            chatID = delivery.telegramChatID
        }
        .messageAlert("Ciak", message: $message)
        .confirmationDialog("Sostituire l'archivio con questa copia?",
                            isPresented: Binding(get: { pendingRestore != nil },
                                                 set: { if !$0 { pendingRestore = nil } }),
                            titleVisibility: .visible) {
            Button("Ripristina", role: .destructive) {
                guard let backup = pendingRestore else { return }
                run { try await delivery.restore(backup); return "Archivio ripristinato." }
            }
            Button("Annulla", role: .cancel) {}
        } message: {
            Text("Clienti, giornate e pagamenti tornano a quella copia. I video sul telefono non vengono toccati: quelli rimasti fuori si recuperano con “Verifica l'archivio”.")
        }
    }

    private var driveSection: some View {
        Section {
            if google.isConnected {
                Label("Google Drive collegato", systemImage: "checkmark.circle.fill").foregroundStyle(Ink.good)
                Toggle("Chiunque abbia il link può aprirlo",
                       isOn: Binding(get: { delivery.linkIsPublic }, set: { delivery.setLinkIsPublic($0) }))
                Button("Scollega", role: .destructive) { google.disconnect() }
                    .disabled(delivery.isWorking)
            } else {
                TextField("ID client Google", text: $clientID, axis: .vertical)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Collega Google Drive") {
                    google.setClientID(clientID)
                    run { try await google.connect() ? "Google Drive collegato." : nil }
                }
                .disabled(clientID.isEmpty)
            }
        } header: {
            Text("Google Drive")
        } footer: {
            Text(google.isConnected
                 ? "I video finiscono in Ciak › Cliente › Giornata › Clip. Per il tuo team, condividi una volta sola la cartella “Ciak” da Google Drive. Il link aperto a tutti serve solo se chi monta non ha accesso alla cartella: vale per le clip inviate da quel momento e si toglie da Drive."
                 : "L'ID si crea gratis su Google, una volta sola: i passaggi sono nel README, alla voce “Collegare Google Drive”.")
        }
    }

    private var telegramSection: some View {
        Section {
            if delivery.hasTelegramToken {
                Label("Bot salvato", systemImage: "checkmark.circle.fill").foregroundStyle(Ink.good)
                TextField("ID della chat", text: $chatID)
                    .autocorrectionDisabled()
                    .onChange(of: chatID) { _, new in delivery.setTelegramChatID(new) }
                Button("Trova la chat") {
                    run {
                        chats = try await delivery.telegram().recentChats()
                        return chats.isEmpty ? "Nessun messaggio trovato. Scrivi qualcosa al bot su Telegram e riprova." : nil
                    }
                }
                ForEach(chats) { chat in
                    Button { chatID = String(chat.id) } label: {
                        LabeledContent(chat.label) {
                            if chatID == String(chat.id) { Image(systemName: "checkmark") }
                        }
                    }
                }
                Button("Invia un messaggio di prova") {
                    run {
                        try await delivery.telegram().sendMessage("Ciak è collegato ✅", to: chatID)
                        return "Messaggio inviato."
                    }
                }
                .disabled(chatID.isEmpty)
                Button("Rimuovi il bot", role: .destructive) {
                    delivery.setTelegramToken("")
                    chats = []
                }
            } else {
                SecureField("Token del bot", text: $botToken)
                Button("Salva il bot") {
                    delivery.setTelegramToken(botToken)
                    botToken = ""
                }
                .disabled(botToken.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        } header: {
            Text("Telegram")
        } footer: {
            Text("Crea il bot con @BotFather e scrivigli un messaggio, oppure aggiungilo al gruppo di chi monta. A ogni invio arriva un avviso con il link alla cartella.")
        }
    }

    private var backupSection: some View {
        Section {
            LabeledContent("Ultima copia", value: delivery.lastBackup.map { Formatters.date.string(from: $0) } ?? "mai")
            Button("Fai una copia adesso") {
                run { try await delivery.backUp(); return "Copia salvata su Drive." }
            }
            Button("Cerca copie da ripristinare") {
                run {
                    backups = try await delivery.backups()
                    return backups.isEmpty ? "Su Drive non c'è nessuna copia." : nil
                }
            }
            ForEach(backups, id: \.id) { backup in
                Button { pendingRestore = backup } label: {
                    Text(backup.name ?? "Copia")
                }
            }
        } header: {
            Text("Copia dell'archivio")
        } footer: {
            Text("Clienti, giornate, note e pagamenti, non i video. Si aggiorna dopo ogni invio e sta in “Ciak - Backup privato”: contiene i pagamenti, non condividerla.")
        }
        .disabled(delivery.isWorking)
    }

    private func run(_ work: @escaping () async throws -> String?) {
        busy = true
        Task {
            do { message = try await work() } catch { message = error.localizedDescription }
            busy = false
        }
    }
}

/// Mostrata al posto dell'archivio quando l'indice non si legge: niente viene scritto finché non si sceglie.
struct RecoveryView: View {
    @Environment(LibraryStore.self) private var store
    @State private var message: String?
    @State private var confirmRebuild = false

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                EmptyStateView(icon: "externaldrive.badge.exclamationmark",
                               title: "Archivio non leggibile",
                               message: "I video sono ancora sul telefono e non verrà cancellato nulla. Non disinstallare l'app.")
                Text(store.loadError ?? "").font(.system(size: 12)).foregroundStyle(Ink.faint)
                Button("Riprova") { store.retryLoad() }.buttonStyle(AccentButtonStyle())
                if store.hasLocalBackup {
                    Button("Usa l'ultima copia di sicurezza") {
                        do { try store.restoreLocalBackup() } catch { message = error.localizedDescription }
                    }
                    .buttonStyle(OutlineButtonStyle())
                }
                Button("Ricomincia recuperando i video") { confirmRebuild = true }.buttonStyle(OutlineButtonStyle())
            }
            .padding(24)
        }
        .screen()
        .messageAlert("Ciak", message: $message)
        .confirmationDialog("Ricominciare con un elenco nuovo?", isPresented: $confirmRebuild,
                            titleVisibility: .visible) {
            Button("Ricomincia", role: .destructive) {
                Task {
                    do { try await store.rebuildFromVideos() } catch { message = error.localizedDescription }
                }
            }
            Button("Annulla", role: .cancel) {}
        } message: {
            Text("Tutti i video vanno in una sola giornata da riordinare. Clienti e pagamenti si perdono, salvo ripristinarli da Drive.")
        }
    }
}
