import Foundation

/// Il quadro di tutti i pagamenti, calcolato dalle schede dei clienti.
struct PaymentSummary {
    struct Entry: Identifiable {
        var client: Client
        var package: ServicePackage
        var id: UUID { package.id }
    }
    struct Income: Identifiable {
        var client: Client
        var package: ServicePackage
        var payment: Payment
        var id: UUID { payment.id }
    }
    struct Month: Identifiable {
        var date: Date
        var cents: Int
        var id: Date { date }
    }

    var overdue: [Entry]
    var pending: [Entry]
    var income: [Income]
    /// Gli ultimi sei mesi, compreso questo.
    var months: [Month]
    var yearCents: Int

    init(clients: [Client], today: Date = Date(), calendar: Calendar = .current) {
        let entries = clients.flatMap { client in client.packages.map { Entry(client: client, package: $0) } }
        overdue = entries.filter { $0.package.status(on: today) == .overdue }
            .sorted { ($0.package.dueDate ?? today) < ($1.package.dueDate ?? today) }
        // Prima ciò che scade prima; in fondo ciò che non ha scadenza.
        pending = entries.filter { [.unpaid, .partial].contains($0.package.status(on: today)) }
            .sorted { ($0.package.dueDate ?? .distantFuture, $0.package.date) < ($1.package.dueDate ?? .distantFuture, $1.package.date) }
        let all = entries.flatMap { entry in
            entry.package.payments.map { Income(client: entry.client, package: entry.package, payment: $0) }
        }
        income = all.sorted { $0.payment.date > $1.payment.date }
        let current = calendar.dateInterval(of: .month, for: today)?.start ?? today
        months = (0..<6).reversed().compactMap { back in
            guard let start = calendar.date(byAdding: .month, value: -back, to: current) else { return nil }
            let cents = all.filter { calendar.isDate($0.payment.date, equalTo: start, toGranularity: .month) }
                .reduce(0) { $0 + $1.payment.amountCents }
            return Month(date: start, cents: cents)
        }
        yearCents = all.filter { calendar.isDate($0.payment.date, equalTo: today, toGranularity: .year) }
            .reduce(0) { $0 + $1.payment.amountCents }
    }

    var overdueCents: Int { overdue.reduce(0) { $0 + $1.package.dueCents } }
}
