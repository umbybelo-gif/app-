import Foundation
import SwiftUI

struct SettingsView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(AuthManager.self) private var auth
    @Environment(\.dismiss) private var dismiss

    @State private var showChangePassword = false
    @State private var currentPassword = ""
    @State private var newPassword = ""
    @State private var confirmPassword = ""
    @State private var message: String?
    @State private var cleanupResult: String?
    @State private var checking = false
    @State private var showHours = false
    @Environment(DeliveryManager.self) private var delivery
    @Environment(PortalManager.self) private var portal
    @Environment(DeviceCalendar.self) private var device

    var body: some View {
        NavigationStack {
            InkForm {
                Section {
                    NavigationLink {
                        ConnectionsView()
                    } label: {
                        Label {
                            Text("Invio al montaggio")
                        } icon: { Image(systemName: "paperplane") }
                        .badge(delivery.google.isConnected ? "Collegato" : "Da collegare")
                    }
                    NavigationLink {
                        PortalSettingsView()
                    } label: {
                        Label("Portale clienti", systemImage: "globe")
                            .badge(portal.isConnected ? "Collegato" : "Da collegare")
                    }
                }

                Section {
                    Button { showHours = true } label: { Label("Orari di lavoro", systemImage: "clock") }
                        .sheet(isPresented: $showHours) { WorkHoursSheet(hours: store.workHours) }
                    NavigationLink {
                        DeviceCalendarView()
                    } label: {
                        Label("Calendario dell'iPhone", systemImage: "calendar")
                            .badge(device.isActive ? "Collegato" : "Da collegare")
                    }
                    NavigationLink { MessageSettingsView() } label: { Label("Messaggi ai clienti", systemImage: "message") }
                    NavigationLink(value: Route.payments) { Label("Area riservata", systemImage: "lock") }
                }

                Section("Sicurezza") {
                    if auth.biometricsAvailable {
                        Toggle(isOn: Binding(get: { auth.biometricsEnabled },
                                             set: { auth.setBiometricsEnabled($0) })) {
                            Label("Sblocca con \(auth.biometryLabel)", systemImage: auth.biometryIcon)
                        }
                    } else {
                        Label("Biometria non disponibile su questo dispositivo",
                              systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }

                    Picker("Blocco automatico", selection: Binding(get: { auth.autoLockSeconds },
                                                                   set: { auth.setAutoLockSeconds($0) })) {
                        Text("Subito").tag(0)
                        Text("Dopo 1 minuto").tag(60)
                        Text("Dopo 5 minuti").tag(300)
                        Text("Dopo 15 minuti").tag(900)
                    }

                    Button("Cambia password") { showChangePassword = true }
                    Button("Blocca adesso") {
                        auth.lock(manual: true)
                        dismiss()
                    }
                }

                Section {
                    LabeledContent("Clienti", value: "\(store.clients.count)")
                    LabeledContent("Giornate", value: "\(store.projects.count)")
                    LabeledContent("Riprese", value: "\(store.totalClips)")
                    LabeledContent("Spazio usato", value: Formatters.bytes(store.usedBytes))
                    LabeledContent("Spazio libero", value: Formatters.bytes(LibraryStore.availableBytes))
                } header: {
                    Text("Archivio")
                } footer: {
                    Text("I video restano dentro l'app finché non li invii tu. Puoi prelevarli anche via cavo da Finder › File.")
                }

                Section {
                    Button("Verifica l'archivio") {
                        checking = true
                        Task {
                            let result = await store.reconcile()
                            cleanupResult = "Schede senza video rimosse: \(result.removedEntries) · Video recuperati: \(result.recovered)"
                            checking = false
                        }
                    }
                    .disabled(checking || delivery.isWorking)
                    if let cleanupResult {
                        Text(cleanupResult).font(.footnote).foregroundStyle(.secondary)
                    }
                } footer: {
                    Text("Toglie le schede di video che non esistono più e raccoglie in una giornata i video rimasti senza scheda. Non cancella nessun video.")
                }
            }
            .darkForm()
            .routes()
            .onAppear { auth.closePrivate() }
            .navigationTitle("Impostazioni")
            .navigationBarTitleDisplayMode(.inline)
            .darkNavigationBar()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Fine") { dismiss() } }
            }
            .alert("Cambia password", isPresented: $showChangePassword) {
                SecureField("Password attuale", text: $currentPassword)
                SecureField("Nuova password", text: $newPassword)
                SecureField("Conferma nuova password", text: $confirmPassword)
                Button("Annulla", role: .cancel) { clearPasswordFields() }
                Button("Salva") {
                    message = auth.changePassword(current: currentPassword,
                                                  new: newPassword,
                                                  confirmation: confirmPassword)
                        ?? "Password aggiornata."
                    clearPasswordFields()
                }
            }
            .alert("Ciak", isPresented: Binding(get: { message != nil },
                                                set: { if !$0 { message = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(message ?? "") }
        }
        .tint(Ink.accent)
    }

    private func clearPasswordFields() {
        currentPassword = ""
        newPassword = ""
        confirmPassword = ""
    }
}
