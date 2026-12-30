import Foundation
import SwiftUI

enum Route: Hashable {
    case client(UUID)
    case day(UUID)
    case unassigned
    case payments
    case package(client: UUID, package: UUID)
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
            ZStack {
                Ink.bg.ignoresSafeArea()

                ScrollView {
                    LazyVStack(spacing: 0) {
                        header
                        content
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 40)
                }
                .scrollIndicators(.hidden)
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .client(let id): ClientDetailView(clientID: id)
                case .day(let id): ProjectDetailView(projectID: id)
                case .unassigned: UnassignedView()
                case .payments: PaymentsView()
                case .package(let client, let package): PackageView(clientID: client, packageID: package)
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
            EmptyStateView(title: "Nessun cliente",
                           message: "Aggiungi un cliente: dentro ci vanno le giornate di riprese, le clip e i pacchetti da farti pagare.",
                           actionTitle: "Aggiungi cliente") { addingClient = true }
                .padding(.top, 40)
        }

        if !store.clients.isEmpty {
            HStack(spacing: 0) {
                NavigationLink(value: Route.calendar) {
                    counter("In calendario", "\(CalendarView.upcoming(in: store).count)", fill: Ink.surface, ink: Ink.text)
                }
                NavigationLink(value: Route.payments) {
                    let due = store.totalDueCents
                    counter("Da incassare", Formatters.euro(due),
                            fill: due > 0 ? Ink.gold : Ink.surfaceHigh, ink: due > 0 ? Ink.onTape : Ink.text)
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, -20)
        }
        if !unassigned.isEmpty {
            NavigationLink(value: Route.unassigned) {
                VStack(spacing: 0) {
                    HStack {
                        Text("Giornate da assegnare").font(.system(size: 16, weight: .medium))
                        Spacer()
                        Text("\(unassigned.count)").font(.system(size: 16, weight: .semibold))
                    }
                    .foregroundStyle(Ink.text)
                    .padding(.vertical, 16)
                    Rule()
                }
                .contentShape(Rectangle())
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
            HStack(alignment: .bottom, spacing: 0) {
                Text("Clienti").displayFont(58).foregroundStyle(Ink.text)
                Spacer()
                GlyphButton(icon: "lock", label: "Blocca l'app") { auth.lock(manual: true) }
                GlyphButton(icon: "gearshape", label: "Impostazioni") { showSettings = true }
                GlyphButton(icon: "plus", label: "Nuovo cliente") { addingClient = true }
            }

            if store.clients.contains(where: \.isArchived) {
                Button {
                    withAnimation(.snappy) { showArchived.toggle() }
                } label: {
                    Text(showArchived ? "Nascondi archiviati" : "Mostra archiviati")
                        .font(.system(size: 15)).foregroundStyle(Ink.dim)
                }
            }
            if store.clients.count > 3 {
                SearchField(text: $search, placeholder: "Cerca clienti, giornate e clip")
            }
        }
        .padding(.top, 10)
        .padding(.bottom, 8)
    }

    private func counter(_ title: String, _ value: String, fill: Color, ink: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 14))
            Text(value).displayFont(32).lineLimit(1).minimumScaleFactor(0.6)
        }
        .foregroundStyle(ink)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .background(fill)
    }
}

struct ClientCard: View {
    let client: Client
    @Environment(LibraryStore.self) private var store

    var body: some View {
        let days = Formatters.count(store.projects(of: client.id).count, "giornata", "giornate")
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                ClientPhoto(client: client, width: 62, height: 78)
                VStack(alignment: .leading, spacing: 3) {
                    Text(client.name).displayFont(30).foregroundStyle(Ink.text).lineLimit(1)
                    Text(client.person.isEmpty ? days : "\(client.person), \(days)")
                        .font(.system(size: 14)).foregroundStyle(Ink.dim).lineLimit(1)
                }
                Spacer(minLength: 0)
                if client.hasOverdue {
                    TechChip(text: "scaduto", tint: Ink.live)
                } else if client.dueCents > 0 {
                    TechChip(text: Formatters.euro(client.dueCents), tint: Ink.gold)
                } else if !client.packages.isEmpty {
                    TechChip(text: "saldato")
                }
            }
            .padding(.vertical, 12)
            Rule()
        }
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
