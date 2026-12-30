import Foundation
import SwiftUI

/// Riga di un pacchetto: quanto manca, entro quando, e a che punto è.
struct PackageRow: View {
    let package: ServicePackage
    var clientName: String?

    static func timing(_ package: ServicePackage) -> String {
        switch package.status() {
        case .paid:
            return package.payments.map(\.date).max().map { "Saldato il \(Formatters.day.string(from: $0))" } ?? "Saldato"
        case .overdue:
            let calendar = Calendar.current
            let days = package.dueDate.flatMap {
                calendar.dateComponents([.day], from: calendar.startOfDay(for: $0), to: calendar.startOfDay(for: Date())).day
            } ?? 0
            return "Scaduto da \(Formatters.count(days, "giorno", "giorni"))"
        case .partial, .unpaid:
            return package.dueDate.map { "Entro il \(Formatters.day.string(from: $0))" } ?? "Senza scadenza"
        }
    }

    var body: some View {
        let status = package.status()
        VStack(spacing: 0) {
            VStack(spacing: 10) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(package.title).font(.system(size: 17, weight: .semibold)).foregroundStyle(Ink.text)
                            .multilineTextAlignment(.leading)
                        Text([clientName, Self.timing(package)].compactMap { $0 }.joined(separator: ", "))
                            .font(.system(size: 14))
                            .foregroundStyle(status == .overdue ? Ink.live : Ink.dim)
                            .multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 0)
                    VStack(alignment: .trailing, spacing: 3) {
                        Text(Formatters.euro(package.isPaid ? package.amountCents : package.dueCents))
                            .font(.system(size: 17, weight: .semibold).monospacedDigit())
                            .foregroundStyle(status.tint)
                        if status == .partial || (status == .overdue && package.paidCents > 0) {
                            Text("su \(Formatters.euro(package.amountCents))").font(.system(size: 14))
                                .foregroundStyle(Ink.dim)
                        }
                    }
                }
                if !package.isPaid && package.paidCents > 0 { PaidBar(package: package) }
            }
            .padding(.vertical, 14)
            Rule()
        }
        .contentShape(Rectangle())
    }
}

struct PaidBar: View {
    let package: ServicePackage

    var body: some View {
        GeometryReader { geo in
            let part = min(Double(package.paidCents) / Double(max(package.amountCents, 1)), 1)
            Rectangle().fill(Ink.surfaceHigh)
                .overlay(alignment: .leading) { Rectangle().fill(Ink.text).frame(width: geo.size.width * part) }
        }
        .frame(height: 6)
        .accessibilityLabel("Incassati \(Formatters.euro(package.paidCents)) su \(Formatters.euro(package.amountCents))")
    }
}

// MARK: - Pagamenti di un cliente

struct ClientPaymentsView: View {
    let clientID: UUID
    @Environment(LibraryStore.self) private var store
    @State private var addingPackage = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let client = store.client(clientID) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(client.name).font(.system(size: 17, weight: .semibold)).foregroundStyle(Ink.dim)
                        Text(verdict(client)).displayFont(44).foregroundStyle(Ink.text)
                    }
                    payments(client)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
        }
        .scrollIndicators(.hidden)
        .screen()
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .darkNavigationBar()
        .sheet(isPresented: $addingPackage) { PackageEditSheet(clientID: clientID, existing: nil) }
    }

    private func verdict(_ client: Client) -> String {
        if client.packages.isEmpty { return "Pagamenti" }
        if client.hasOverdue { return "In ritardo" }
        return client.dueCents > 0 ? "Deve ancora pagare" : "Ha pagato tutto"
    }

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
}

// MARK: - Un pacchetto

struct PackageView: View {
    let clientID: UUID
    let packageID: UUID
    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var editing = false
    @State private var addingPayment = false
    @State private var confirmDelete = false
    @State private var message: String?

    private var client: Client? { store.client(clientID) }
    private var package: ServicePackage? { client?.packages.first { $0.id == packageID } }

    var body: some View {
        ZStack {
            Ink.bg.ignoresSafeArea()
            if let client, let package { content(package, client) }
        }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .bandNavigationBar(package?.status().tint ?? Ink.bg)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { editing = true } label: { Label("Modifica pacchetto", systemImage: "pencil") }
                    Button { repeatNextMonth() } label: { Label("Ripeti il mese dopo", systemImage: "arrow.clockwise") }
                    Button(role: .destructive) { confirmDelete = true } label: {
                        Label("Elimina pacchetto", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 15, weight: .bold))
                }
            }
        }
        .sheet(isPresented: $editing) { PackageEditSheet(clientID: clientID, existing: package) }
        .messageAlert("Ciak", message: $message)
        .confirmationDialog("Eliminare questo pacchetto?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Elimina pacchetto e pagamenti", role: .destructive) {
                dismiss()
                store.deletePackage(packageID, of: clientID)
            }
            Button("Annulla", role: .cancel) {}
        }
    }

    private func content(_ package: ServicePackage, _ client: Client) -> some View {
        let status = package.status()
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(client.name), \(package.title)").font(.system(size: 16, weight: .semibold))
                    Text(Formatters.euro(package.isPaid ? package.amountCents : package.dueCents))
                        .displayFont(66).lineLimit(1).minimumScaleFactor(0.5)
                    Text(package.isPaid ? PackageRow.timing(package)
                                        : "\(status.label). \(PackageRow.timing(package))").font(.system(size: 16))
                }
                .band(status.tint)

                if !package.isPaid {
                    if package.paidCents > 0 {
                        Text("Incassati \(Formatters.euro(package.paidCents)) su \(Formatters.euro(package.amountCents))")
                            .font(.system(size: 15)).foregroundStyle(Ink.dim)
                        PaidBar(package: package)
                    }
                    Button("Registra un pagamento") { addingPayment = true }.buttonStyle(AccentButtonStyle())
                    if let url = ContactLink.whatsApp(client.phone, message: ContactLink.reminder(for: package, client: client)) {
                        Button("Prepara un promemoria su WhatsApp") { openURL(url) }.buttonStyle(OutlineButtonStyle())
                    }
                }

                VStack(spacing: 0) {
                    row("Totale", Formatters.euro(package.amountCents))
                    if package.contentCount > 0 { row("Contenuti", "\(package.contentCount)") }
                    row("Concordato il", Formatters.day.string(from: package.date))
                    if let due = package.dueDate { row("Da pagare entro", Formatters.day.string(from: due)) }
                }
                if !package.details.isEmpty {
                    Text(package.details).font(.system(size: 16)).foregroundStyle(Ink.text)
                }

                if !package.payments.isEmpty {
                    SectionHeader(title: "Pagamenti ricevuti")
                    VStack(spacing: 0) {
                        ForEach(package.payments) { payment in paymentRow(payment) }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 60)
        }
        .scrollIndicators(.hidden)
        .sheet(isPresented: $addingPayment) { PaymentEditSheet(clientID: clientID, package: package) }
    }

    private func row(_ label: String, _ value: String) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(label).foregroundStyle(Ink.dim)
                Spacer()
                Text(value).foregroundStyle(Ink.text)
            }
            .font(.system(size: 16))
            .padding(.vertical, 13)
            Rule()
        }
    }

    private func paymentRow(_ payment: Payment) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(Formatters.day.string(from: payment.date)).font(.system(size: 16)).foregroundStyle(Ink.text)
                    Text(payment.note.isEmpty ? payment.method.label : "\(payment.method.label), \(payment.note)")
                        .font(.system(size: 14)).foregroundStyle(Ink.dim)
                }
                Spacer()
                Text(Formatters.euro(payment.amountCents))
                    .font(.system(size: 16, weight: .semibold).monospacedDigit()).foregroundStyle(Ink.text)
                Menu {
                    Button("Elimina pagamento", role: .destructive) {
                        store.editPackage(packageID, of: clientID) { $0.payments.removeAll { $0.id == payment.id } }
                    }
                } label: {
                    Image(systemName: "ellipsis").foregroundStyle(Ink.dim).frame(width: 36, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Opzioni pagamento")
            }
            .padding(.vertical, 8)
            Rule()
        }
    }

    private func repeatNextMonth() {
        guard let next = package?.nextMonth() else { return }
        store.savePackage(next, for: clientID)
        message = "Creato un nuovo pacchetto dal \(Formatters.day.string(from: next.date)), da pagare."
    }
}

// MARK: - Tutti i pagamenti

struct PaymentsView: View {
    @Environment(LibraryStore.self) private var store

    var body: some View {
        let summary = PaymentSummary(clients: store.clients)
        let due = store.totalDueCents
        let color = due > 0 ? Ink.gold : Ink.good
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Da incassare").font(.system(size: 16, weight: .semibold))
                    Text(Formatters.euro(due)).displayFont(70).lineLimit(1).minimumScaleFactor(0.5)
                    Text(due == 0 ? "Nessuno ti deve niente."
                         : summary.overdueCents > 0 ? "Di cui \(Formatters.euro(summary.overdueCents)) già scaduti"
                         : "Niente di scaduto").font(.system(size: 16))
                }
                .band(color)

                chart(summary)
                list("Scaduti", summary.overdue)
                list("Da pagare", summary.pending)

                if !summary.income.isEmpty {
                    SectionHeader(title: "Ultimi incassi")
                    VStack(spacing: 0) {
                        ForEach(Array(summary.income.prefix(20))) { item in incomeRow(item) }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 60)
        }
        .scrollIndicators(.hidden)
        .screen()
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .bandNavigationBar(color)
    }

    private func chart(_ summary: PaymentSummary) -> some View {
        let top = max(summary.months.map(\.cents).max() ?? 0, 1)
        return VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Incassi", trailing: "\(Formatters.euro(summary.yearCents)) quest'anno")
            HStack(alignment: .bottom, spacing: 8) {
                ForEach(summary.months) { month in
                    let isCurrent = month.id == summary.months.last?.id
                    VStack(spacing: 5) {
                        Text(month.cents > 0 ? Formatters.euro(month.cents / 100 * 100) : "")
                            .font(.system(size: 12, weight: .medium)).lineLimit(1).minimumScaleFactor(0.6)
                            .foregroundStyle(Ink.text)
                        Rectangle().fill(isCurrent ? Ink.text : Ink.strokeStrong)
                            .frame(height: max(CGFloat(month.cents) / CGFloat(top) * 90, 2))
                        Text(Formatters.monthShort.string(from: month.date)).font(.system(size: 13))
                            .foregroundStyle(isCurrent ? Ink.text : Ink.dim)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }

    @ViewBuilder
    private func list(_ title: String, _ entries: [PaymentSummary.Entry]) -> some View {
        if !entries.isEmpty {
            SectionHeader(title: title, trailing: Formatters.euro(entries.reduce(0) { $0 + $1.package.dueCents }))
            VStack(spacing: 0) {
                ForEach(entries) { entry in
                    NavigationLink(value: Route.package(client: entry.client.id, package: entry.package.id)) {
                        PackageRow(package: entry.package, clientName: entry.client.name)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func incomeRow(_ item: PaymentSummary.Income) -> some View {
        NavigationLink(value: Route.package(client: item.client.id, package: item.package.id)) {
            VStack(spacing: 0) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.client.name).font(.system(size: 16, weight: .medium)).foregroundStyle(Ink.text)
                        Text("\(Formatters.day.string(from: item.payment.date)), \(item.payment.method.label.lowercased())")
                            .font(.system(size: 14)).foregroundStyle(Ink.dim)
                    }
                    Spacer()
                    Text(Formatters.euro(item.payment.amountCents))
                        .font(.system(size: 16, weight: .semibold).monospacedDigit()).foregroundStyle(Ink.good)
                }
                .padding(.vertical, 12)
                Rule()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
