import Foundation
import SwiftUI

enum Route: Hashable {
    case client(UUID)
    case day(UUID)
    case unassigned
    case payments
    case calendar
}

/// Schermata iniziale: i clienti.
struct ClientsView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(AuthManager.self) private var auth

    @State private var search = ""
    @State private var showArchived = false
    @State private var showSettings = false
    @State private var addingClient = false

    private var visible: [Client] {
        let q = search.trimmingCharacters(in: .whitespaces)
        return store.clients
            .filter { showArchived || !$0.isArchived }
            .filter { client in
                q.isEmpty || client.name.localizedCaseInsensitiveContains(q)
                    || store.projects(of: client.id).contains { day in
                        day.name.localizedCaseInsensitiveContains(q)
                            || day.sketches.contains { $0.title.localizedCaseInsensitiveContains(q) }
                    }
            }
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottomTrailing) {
                Ink.bg.ignoresSafeArea()
                GlowBackdrop(color: Ink.accent, height: 340).opacity(0.5)

                ScrollView {
                    LazyVStack(spacing: 10) {
                        header
                        content
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 110)
                }
                .scrollIndicators(.hidden)

                addButton
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .client(let id): ClientDetailView(clientID: id)
                case .day(let id): ProjectDetailView(projectID: id)
                case .unassigned: UnassignedView()
                case .payments: PaymentsView()
                case .calendar: CalendarView()
                }
            }
            .sheet(isPresented: $showSettings) { SettingsView() }
        }
        .sheet(isPresented: $addingClient) { ClientEditSheet(existing: nil) }
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 0) { DeliveryBanner(); PortalBanner() }
        }
        .tint(Ink.accent)
    }

    @ViewBuilder
    private var content: some View {
        let unassigned = store.projects(of: nil)

        if store.clients.isEmpty && unassigned.isEmpty {
            EmptyStateView(icon: "person.crop.circle.badge.plus",
                           title: "Nessun cliente",
                           message: "Aggiungi un cliente: dentro ci vanno le giornate di riprese, le clip e i pacchetti da farti pagare.",
                           actionTitle: "Aggiungi cliente") { addingClient = true }
                .padding(.top, 40)
        }

        if !store.clients.isEmpty {
            NavigationLink(value: Route.calendar) {
                shortcut(icon: "calendar", title: "Calendario contenuti",
                         value: "\(CalendarView.upcoming(in: store).count)", tint: Ink.accent)
            }
            .buttonStyle(.plain)
        }
        if store.totalDueCents > 0 {
            NavigationLink(value: Route.payments) {
                shortcut(icon: "eurosign.circle.fill", title: "Da incassare",
                         value: Formatters.euro(store.totalDueCents), tint: Ink.gold)
            }
            .buttonStyle(.plain)
        }
        if !unassigned.isEmpty {
            NavigationLink(value: Route.unassigned) {
                shortcut(icon: "tray.fill", title: "Giornate da assegnare",
                         value: "\(unassigned.count)", tint: Ink.dim)
            }
            .buttonStyle(.plain)
        }

        ForEach(visible) { client in
            NavigationLink(value: Route.client(client.id)) { ClientCard(client: client) }
                .buttonStyle(.plain)
                .contextMenu {
                    Button {
                        store.updateClient(client.id) { $0.isArchived.toggle() }
                    } label: {
                        Label(client.isArchived ? "Ripristina" : "Archivia", systemImage: "archivebox")
                    }
                }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Ciak").techFont(10, weight: .bold).foregroundStyle(Ink.accent)
                    Text("Clienti").displayFont(40).foregroundStyle(Ink.text)
                }
                Spacer()
                HStack(spacing: 8) {
                    GlyphButton(icon: "lock.fill") { auth.lock(manual: true) }
                    GlyphButton(icon: "gearshape.fill") { showSettings = true }
                }
                .padding(.top, 6)
            }

            if store.clients.contains(where: \.isArchived) {
                Button {
                    withAnimation(.snappy) { showArchived.toggle() }
                } label: {
                    TechChip(text: "archiviati", icon: showArchived ? "eye.fill" : "eye.slash",
                             tint: showArchived ? Ink.accent : Ink.faint)
                }
            }
            if store.clients.count > 3 {
                SearchField(text: $search, placeholder: "Cerca clienti, giornate e clip")
            }
        }
        .padding(.top, 10)
        .padding(.bottom, 8)
    }

    private func shortcut(icon: String, title: String, value: String, tint: Color) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 18)).foregroundStyle(tint)
            Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Ink.text)
            Spacer()
            Text(value).font(.system(size: 15, weight: .bold, design: .monospaced)).foregroundStyle(tint)
            Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).foregroundStyle(Ink.faint)
        }
        .padding(16)
        .card(radius: 16)
        .contentShape(Rectangle())
    }

    private var addButton: some View {
        Button { addingClient = true } label: {
            Image(systemName: "plus")
                .font(.system(size: 21, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 58, height: 58)
                .background(Ink.accentGradient, in: Circle())
                .shadow(color: Ink.accent.opacity(0.45), radius: 18, y: 8)
        }
        .padding(.trailing, 22)
        .padding(.bottom, 28)
    }
}

struct ClientCard: View {
    let client: Client
    @Environment(LibraryStore.self) private var store

    var body: some View {
        let days = store.projects(of: client.id)
        let accent = Color.project(client.colorIndex)
        HStack(spacing: 14) {
            Text(String(client.name.prefix(1)).uppercased())
                .displayFont(24)
                .foregroundStyle(accent)
                .frame(width: 50, height: 50)
                .background(accent.opacity(0.14), in: Circle())

            VStack(alignment: .leading, spacing: 8) {
                Text(client.name).displayFont(23).foregroundStyle(Ink.text).lineLimit(1)
                HStack(spacing: 6) {
                    TechChip(text: days.count == 1 ? "1 giornata" : "\(days.count) giornate")
                    if client.hasUnpaid {
                        TechChip(text: "da pagare \(Formatters.euro(client.dueCents))", tint: Ink.gold)
                    } else if !client.packages.isEmpty {
                        TechChip(text: "pagato", icon: "checkmark", tint: Ink.good)
                    }
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(Ink.faint)
        }
        .padding(14)
        .card()
        .contentShape(Rectangle())
        .opacity(client.isArchived ? 0.55 : 1)
    }
}

/// Avanzamento ed esito degli invii, sempre visibile in alto.
struct DeliveryBanner: View {
    @Environment(DeliveryManager.self) private var delivery

    var body: some View {
        if delivery.isWorking {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(delivery.step).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Spacer()
                    Button("Interrompi") { delivery.cancel() }
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(Ink.dim)
                }
                ProgressView(value: min(max(delivery.progress, 0), 1)).tint(Ink.accent)
                Text(delivery.queue.isEmpty ? "Tieni aperta l'app fino alla fine"
                                            : "Altre \(delivery.queue.count) clip in coda · tieni aperta l'app")
                    .font(.system(size: 11)).foregroundStyle(Ink.dim)
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
            .background(Ink.surfaceHigh)
        } else if let outcome = delivery.outcome {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: outcome.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(outcome.isError ? Ink.gold : Ink.good)
                Text(outcome.text).font(.system(size: 13)).lineLimit(6)
                Spacer(minLength: 0)
                Button { delivery.outcome = nil } label: {
                    Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundStyle(Ink.dim)
                        .padding(6)
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
            .background(Ink.surfaceHigh)
        }
    }
}

// MARK: - Stato della clip

struct StatusOptions: View {
    let target: RecordingTarget
    let status: SketchStatus
    @Environment(LibraryStore.self) private var store

    var body: some View {
        ForEach(SketchStatus.allCases) { option in
            Button {
                store.updateSketch(target, status: option)
            } label: {
                Label(option.label, systemImage: option == status ? "checkmark" : option.icon)
            }
        }
    }
}

struct StatusMenu: View {
    let target: RecordingTarget
    let status: SketchStatus

    var body: some View {
        Menu {
            StatusOptions(target: target, status: status)
        } label: {
            Label("Stato: \(status.label)", systemImage: status.icon)
        }
    }
}
