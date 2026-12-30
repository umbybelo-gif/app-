import Foundation
import SwiftUI
import UIKit

struct ClientDetailView: View {
    private enum Tab: String, CaseIterable, Identifiable {
        case work = "Lavoro", payments = "Pagamenti", contact = "Contatto"
        var id: String { rawValue }
    }

    let clientID: UUID
    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    @State private var tab = Tab.work
    @State private var editingClient = false
    @State private var addingDay = false
    @State private var addingPackage = false
    @State private var showPortal = false
    @State private var confirmDelete = false
    @State private var showArchived = false

    private var client: Client? { store.client(clientID) }
    private var color: Color { Color.project(client?.colorIndex ?? 0) }

    var body: some View {
        ZStack {
            Ink.bg.ignoresSafeArea()
            if let client {
                content(client)
            } else {
                EmptyStateView(title: "Cliente non trovato", message: "Potrebbe essere stato eliminato.").padding(20)
            }
        }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .bandNavigationBar(color)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { editingClient = true } label: { Label("Modifica scheda", systemImage: "pencil") }
                    Button { showPortal = true } label: { Label("Accesso al portale", systemImage: "globe") }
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
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(spacing: 0) {
                    header(client)
                    contactBar(client)
                }
                tabs
                switch tab {
                case .work: work(client)
                case .payments: payments(client)
                case .contact: contact(client)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 60)
        }
        .scrollIndicators(.hidden)
        .background {
            // Su viste diverse, così ogni foglio ha il suo punto di partenza.
            Color.clear.sheet(isPresented: $addingDay) { DayEditSheet(existing: nil, clientID: clientID) }
            Color.clear.sheet(isPresented: $addingPackage) { PackageEditSheet(clientID: clientID, existing: nil) }
            Color.clear.sheet(isPresented: $showPortal) { PortalAccessView(client: client) }
        }
    }

    // MARK: Intestazione

    private func header(_ client: Client) -> some View {
        HStack(alignment: .bottom, spacing: 16) {
            ClientPhoto(client: client, width: 104, height: 130)
            VStack(alignment: .leading, spacing: 4) {
                Text(client.name).displayFont(44).lineLimit(3).minimumScaleFactor(0.6)
                if !client.person.isEmpty { Text(client.person).font(.system(size: 16, weight: .semibold)) }
                if !client.sector.isEmpty { Text(client.sector).font(.system(size: 15)) }
            }
        }
        .band(color)
    }

    @ViewBuilder
    private func contactBar(_ client: Client) -> some View {
        let call = ContactLink.phone(client.phone)
        let whatsApp = ContactLink.whatsApp(client.phone)
        let instagram = ContactLink.instagramWeb(client.instagram)
        let email = ContactLink.email(client.email)
        if call != nil || whatsApp != nil || instagram != nil || email != nil {
            HStack(spacing: 1) {
                if let call { barButton("Chiama") { openURL(call) } }
                if let whatsApp { barButton("WhatsApp") { openURL(whatsApp) } }
                if instagram != nil { barButton("Instagram") { openInstagram(client.instagram) } }
                if let email { barButton("Email") { openURL(email) } }
            }
            .padding(.horizontal, -20)
        } else {
            barButton("Completa la scheda con i contatti") { editingClient = true }.padding(.horizontal, -20)
        }
    }

    private func barButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 14, weight: .medium)).foregroundStyle(Ink.text)
                .lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(Ink.surfaceHigh)
        }
        .buttonStyle(.plain)
    }

    /// Apre l'app di Instagram; se non è installata, il profilo nel browser.
    private func openInstagram(_ name: String) {
        guard let app = ContactLink.instagramApp(name), let web = ContactLink.instagramWeb(name) else { return }
        openURL(app) { accepted in
            if !accepted { openURL(web) }
        }
    }

    private var tabs: some View {
        HStack(spacing: 26) {
            ForEach(Tab.allCases) { item in
                Button { tab = item } label: {
                    Text(item.rawValue)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(tab == item ? Ink.text : Ink.dim)
                        .padding(.vertical, 8)
                        .overlay(alignment: .bottom) {
                            Rectangle().fill(tab == item ? Ink.text : Color.clear).frame(height: 3)
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(tab == item ? .isSelected : [])
            }
        }
    }

    // MARK: Lavoro

    @ViewBuilder
    private func work(_ client: Client) -> some View {
        let days = store.projects(of: clientID)
        if days.isEmpty {
            EmptyStateView(title: "Nessuna giornata",
                           message: "Una giornata raccoglie le clip girate insieme. Creane una e comincia a riprendere.")
        }
        DayList(projects: days.filter { showArchived || !$0.isArchived })
        if days.contains(where: \.isArchived) {
            Button(showArchived ? "Nascondi archiviate" : "Mostra archiviate") { showArchived.toggle() }
                .font(.system(size: 15)).foregroundStyle(Ink.dim)
        }
        Button("Nuova giornata") { addingDay = true }.buttonStyle(AccentButtonStyle())
    }

    // MARK: Pagamenti

    @ViewBuilder
    private func payments(_ client: Client) -> some View {
        if client.packages.isEmpty {
            EmptyStateView(title: "Nessun pacchetto",
                           message: "Segna cosa hai venduto, a quanto e entro quando va pagato. Poi registri acconti e saldo.")
        } else {
            let paid = client.packages.reduce(0) { $0 + $1.paidCents }
            HStack(alignment: .top, spacing: 24) {
                figure("Da incassare", client.dueCents, client.hasOverdue ? Ink.live : (client.dueCents > 0 ? Ink.gold : Ink.text))
                figure("Incassato", paid, Ink.text)
            }
            VStack(spacing: 0) {
                ForEach(client.packages) { package in
                    NavigationLink(value: Route.package(client: clientID, package: package.id)) {
                        PackageRow(package: package)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        Button("Nuovo pacchetto") { addingPackage = true }.buttonStyle(AccentButtonStyle())
    }

    private func figure(_ title: String, _ cents: Int, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 14)).foregroundStyle(Ink.dim)
            Text(Formatters.euro(cents)).displayFont(36).foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Contatto

    @ViewBuilder
    private func contact(_ client: Client) -> some View {
        VStack(spacing: 0) {
            contactRow("Telefono", client.phone) { ContactLink.phone(client.phone).map { openURL($0) } }
            contactRow("Email", client.email) { ContactLink.email(client.email).map { openURL($0) } }
            contactRow("Instagram", client.instagram.isEmpty ? "" : "@\(client.instagram)") { openInstagram(client.instagram) }
            contactRow("TikTok", client.tiktok.isEmpty ? "" : "@\(client.tiktok)") {
                ContactLink.tiktok(client.tiktok).map { openURL($0) }
            }
            contactRow("Sito", client.website) { ContactLink.website(client.website).map { openURL($0) } }
            contactRow("Indirizzo", client.address) { ContactLink.map(client.address).map { openURL($0) } }
        }
        if !client.notes.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Note private").font(.system(size: 14)).foregroundStyle(Ink.dim)
                Text(client.notes).font(.system(size: 16)).foregroundStyle(Ink.text).textSelection(.enabled)
            }
        }
        Button("Modifica scheda") { editingClient = true }.buttonStyle(OutlineButtonStyle())
    }

    @ViewBuilder
    private func contactRow(_ label: String, _ value: String, action: @escaping () -> Void?) -> some View {
        if !value.isEmpty {
            Button { _ = action() } label: {
                VStack(spacing: 0) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(label).font(.system(size: 15)).foregroundStyle(Ink.dim).frame(width: 84, alignment: .leading)
                        Text(value).font(.system(size: 16, weight: .medium)).foregroundStyle(Ink.text)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.up.right").font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Ink.dim)
                    }
                    .padding(.vertical, 15)
                    Rule()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button { UIPasteboard.general.string = value } label: { Label("Copia", systemImage: "doc.on.doc") }
            }
        }
    }
}
