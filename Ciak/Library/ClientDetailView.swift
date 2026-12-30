import Foundation
import SwiftUI

struct ClientDetailView: View {
    let clientID: UUID
    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var editingClient = false
    @State private var addingDay = false
    @State private var addingPackage = false
    @State private var editingPackage: ServicePackage?
    @State private var confirmDelete = false
    @State private var showArchived = false
    @State private var showPortal = false

    private var client: Client? { store.client(clientID) }

    var body: some View {
        ZStack {
            Ink.bg.ignoresSafeArea()
            if let client {
                GlowBackdrop(color: Color.project(client.colorIndex), height: 300)
                content(client)
            } else {
                EmptyStateView(icon: "person.crop.circle.badge.questionmark",
                               title: "Cliente non trovato", message: "Potrebbe essere stato eliminato.")
            }
        }
        .navigationTitle(client?.name ?? "Cliente")
        .navigationBarTitleDisplayMode(.inline)
        .darkNavigationBar()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { editingClient = true } label: { Label("Modifica cliente", systemImage: "pencil") }
                    Button(role: .destructive) { confirmDelete = true } label: {
                        Label("Elimina cliente", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 15, weight: .bold))
                }
            }
        }
        .sheet(isPresented: $editingClient) { ClientEditSheet(existing: client) }
        .confirmationDialog("Eliminare la scheda di “\(client?.name ?? "")”?",
                            isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Elimina cliente e pagamenti", role: .destructive) {
                dismiss()
                store.deleteClient(clientID)
            }
            Button("Annulla", role: .cancel) {}
        } message: {
            Text("Le giornate e i video restano, sotto “Giornate da assegnare”. Il cliente perde l'accesso al portale.")
        }
    }

    private func content(_ client: Client) -> some View {
        let days = store.projects(of: clientID)
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(client.name).displayFont(36).foregroundStyle(Ink.text)
                    if !client.contact.isEmpty {
                        Text(client.contact).font(.system(size: 14)).foregroundStyle(Ink.dim).textSelection(.enabled)
                    }
                    if !client.notes.isEmpty {
                        Text(client.notes).font(.system(size: 13)).foregroundStyle(Ink.dim)
                    }
                }

                SectionHeader(title: "Pacchetti",
                              trailing: client.hasUnpaid ? "da incassare \(Formatters.euro(client.dueCents))" : nil)
                ForEach(client.packages) { package in packageRow(package) }
                Button { addingPackage = true } label: { Label("Nuovo pacchetto", systemImage: "plus") }
                    .buttonStyle(OutlineButtonStyle())

                Button { showPortal = true } label: {
                    HStack {
                        Label("Accesso al portale", systemImage: "person.badge.key")
                            .font(.system(size: 15, weight: .semibold)).foregroundStyle(Ink.text)
                        Spacer()
                        Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).foregroundStyle(Ink.faint)
                    }
                    .padding(16)
                    .card(radius: 14)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                SectionHeader(title: "Giornate", trailing: "\(days.count)")
                    .padding(.top, 8)
                DayList(projects: days.filter { showArchived || !$0.isArchived })
                if days.contains(where: \.isArchived) {
                    Button(showArchived ? "Nascondi archiviate" : "Mostra archiviate") { showArchived.toggle() }
                        .font(.system(size: 13)).foregroundStyle(Ink.dim)
                }
                Button { addingDay = true } label: { Label("Nuova giornata", systemImage: "plus") }
                    .buttonStyle(AccentButtonStyle())
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 60)
        }
        .scrollIndicators(.hidden)
        .sheet(isPresented: $addingDay) { DayEditSheet(existing: nil, clientID: clientID) }
        .background {
            // Su viste diverse, così ogni foglio ha il suo punto di partenza.
            Color.clear.sheet(isPresented: $showPortal) { PortalAccessView(client: client) }
            Color.clear.sheet(isPresented: $addingPackage) { PackageEditSheet(clientID: clientID, existing: nil) }
            Color.clear.sheet(item: $editingPackage) { PackageEditSheet(clientID: clientID, existing: $0) }
        }
    }

    private func packageRow(_ package: ServicePackage) -> some View {
        HStack(spacing: 12) {
            Button { togglePaid(package) } label: {
                Image(systemName: package.isPaid ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 26))
                    .foregroundStyle(package.isPaid ? Ink.good : Ink.gold)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(package.isPaid ? "Segna da pagare" : "Segna pagato")

            Button { editingPackage = package } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(package.title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Ink.text)
                        Text(PaymentsView.caption(package))
                            .font(.system(size: 12))
                            .foregroundStyle(package.isPaid ? Ink.good : Ink.gold)
                    }
                    Spacer()
                    Text(Formatters.euro(package.amountCents))
                        .font(.system(size: 15, weight: .bold, design: .monospaced)).foregroundStyle(Ink.text)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .card(radius: 14)
    }

    private func togglePaid(_ package: ServicePackage) {
        var changed = package
        changed.paidAt = package.isPaid ? nil : Date()
        store.savePackage(changed, for: clientID)
    }
}

// MARK: - Da incassare

struct PaymentsView: View {
    @Environment(LibraryStore.self) private var store

    static func caption(_ package: ServicePackage) -> String {
        if let paid = package.paidAt { return "Pagato il \(Formatters.day.string(from: paid))" }
        return "Da pagare · dal \(Formatters.day.string(from: package.date))"
    }

    private struct Entry: Identifiable {
        var client: Client
        var package: ServicePackage
        var id: UUID { package.id }
    }

    private var entries: [Entry] {
        store.clients
            .flatMap { client in client.packages.filter { !$0.isPaid }.map { Entry(client: client, package: $0) } }
            .sorted { $0.package.date < $1.package.date }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(Formatters.euro(store.totalDueCents)).displayFont(44).foregroundStyle(Ink.gold)
                ForEach(entries) { entry in
                    NavigationLink(value: Route.client(entry.client.id)) {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(entry.client.name).font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(Ink.text)
                                Text("\(entry.package.title) · \(Formatters.day.string(from: entry.package.date))")
                                    .font(.system(size: 12)).foregroundStyle(Ink.dim)
                            }
                            Spacer()
                            Text(Formatters.euro(entry.package.amountCents))
                                .font(.system(size: 15, weight: .bold, design: .monospaced))
                                .foregroundStyle(Ink.text)
                        }
                        .padding(14)
                        .card(radius: 14)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
        }
        .screen()
        .navigationTitle("Da incassare")
        .navigationBarTitleDisplayMode(.inline)
        .darkNavigationBar()
    }
}
