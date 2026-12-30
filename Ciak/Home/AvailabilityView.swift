import Foundation
import SwiftUI

/// "Quando ci possiamo rivedere?" — la risposta mentre sei al telefono.
struct AvailabilityView: View {
    private struct Slot: Identifiable {
        var date: Date
        var id: Date { date }
    }

    var clientID: UUID?
    @Environment(LibraryStore.self) private var store
    @Environment(DeviceCalendar.self) private var device
    @Environment(\.dismiss) private var dismiss

    @State private var category = AgendaCategory.meeting
    @State private var minutes = 60
    @State private var part = Availability.PartOfDay.any
    @State private var countTentative = true
    @State private var picked: Slot?
    @State private var showHours = false
    @State private var writing: MessageDraft?

    /// Solo ciò che si fissa a un'ora precisa.
    private let categories: [AgendaCategory] = [.meeting, .call, .shoot, .editing, .delivery]
    private let columns = [GridItem(.adaptive(minimum: 76), spacing: 8)]

    var body: some View {
        let days = Availability(store.snapshot, external: device.events, countingTentative: countTentative).days(for: minutes, part: part)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    answer(days.first)
                    controls
                    ForEach(days) { day in
                        VStack(alignment: .leading, spacing: 10) {
                            SectionHeader(title: Formatters.weekday.string(from: day.date).capitalizedFirst)
                            LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
                                ForEach(day.starts, id: \.self) { start in
                                    Button { picked = Slot(date: start) } label: {
                                        Text(Formatters.hour.string(from: start))
                                            .font(.system(size: 17, weight: .semibold).monospacedDigit())
                                            .foregroundStyle(Ink.text)
                                            .frame(maxWidth: .infinity, minHeight: 46)
                                            .background(Ink.surface)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    if !days.isEmpty {
                        Button("Invia tre proposte") {
                            writing = MessageText.dates(days, client: store.client(clientID))
                        }
                        .buttonStyle(OutlineButtonStyle())
                        .sheet(item: $writing) { MessageSheet(draft: $0) }
                    }
                    if !device.isActive {
                        Text("Per ora conto solo gli impegni di Ciak. Collega il Calendario dell'iPhone da Impostazioni.")
                            .font(.system(size: 15)).foregroundStyle(Ink.dim)
                    }
                    Button("Cambia i tuoi orari di lavoro") { showHours = true }
                        .font(.system(size: 16)).foregroundStyle(Ink.dim)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 40)
            }
            .scrollIndicators(.hidden)
            .screen()
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .bandNavigationBar(category.color)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Chiudi") { dismiss() } } }
            .sheet(isPresented: $showHours) { WorkHoursSheet(hours: store.workHours) }
        }
        .tint(Ink.accent)
        .sheet(item: $picked) { slot in
            if category == .shoot {
                DayEditSheet(existing: nil, clientID: clientID, start: slot.date, minutes: minutes)
            } else {
                AppointmentEditSheet(clientID: clientID, start: slot.date, minutes: minutes, kind: category.kind ?? .meeting)
            }
        }
    }

    private func answer(_ day: Availability.Day?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Primo orario libero").font(.system(size: 16, weight: .semibold))
            if let start = day?.starts.first {
                Text("\(Formatters.weekday.string(from: start).capitalizedFirst), \(Formatters.hour.string(from: start))")
                    .displayFont(44).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Nessuno nei prossimi 90 giorni").displayFont(36).fixedSize(horizontal: false, vertical: true)
            }
        }
        .band(category.color)
    }

    private var controls: some View {
        VStack(spacing: 0) {
            line("Tipo") {
                Picker("Tipo", selection: $category) { ForEach(categories) { Text($0.label).tag($0) } }
            }
            line("Durata") {
                Picker("Durata", selection: $minutes) {
                    ForEach([15, 30, 45, 60, 90, 120, 180, 240, 480], id: \.self) { Text(Formatters.length($0)).tag($0) }
                }
            }
            line("Quando") {
                Picker("Quando", selection: $part) { ForEach(Availability.PartOfDay.allCases) { Text($0.rawValue).tag($0) } }
            }
            Toggle("Occupa anche ciò che è da confermare", isOn: $countTentative)
                .toggleStyle(SwitchToggleStyle(tint: Ink.good))
                .font(.system(size: 16)).foregroundStyle(Ink.text)
                .padding(.vertical, 10)
        }
        .onChange(of: category) { _, new in minutes = new.usualMinutes }
    }

    private func line<P: View>(_ title: String, @ViewBuilder picker: () -> P) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(title).font(.system(size: 16)).foregroundStyle(Ink.dim)
                Spacer()
                picker()
            }
            .frame(minHeight: 48)
            Rule()
        }
    }
}

struct WorkHoursSheet: View {
    @State var hours: WorkHours
    @Environment(LibraryStore.self) private var store
    private let days = [(2, "Lunedì"), (3, "Martedì"), (4, "Mercoledì"), (5, "Giovedì"), (6, "Venerdì"), (7, "Sabato"), (1, "Domenica")]

    var body: some View {
        EditSheet(title: "Orari di lavoro", canSave: !hours.windows.isEmpty && !hours.weekdays.isEmpty,
                  onSave: { store.setWorkHours(hours) }) {
            Section("Giorni") {
                ForEach(days, id: \.0) { day in
                    Toggle(day.1, isOn: Binding(get: { hours.weekdays.contains(day.0) }, set: { on in
                        if on { hours.weekdays.insert(day.0) } else { hours.weekdays.remove(day.0) }
                    }))
                }
            }
            Section("Orario") {
                time("Dalle", $hours.start)
                time("Alle", $hours.end)
                Toggle("Pausa", isOn: $hours.hasBreak)
                if hours.hasBreak {
                    time("Pausa dalle", $hours.breakStart)
                    time("Pausa alle", $hours.breakEnd)
                }
            }
            Section {
                Picker("Margine tra gli impegni", selection: $hours.buffer) {
                    ForEach([0, 10, 15, 30, 45, 60, 90], id: \.self) { Text($0 == 0 ? "Nessuno" : Formatters.length($0)).tag($0) }
                }
            } footer: {
                Text("Serve per spostarti e per i ritardi. Questi orari contano solo per le proposte: puoi sempre fissare fuori orario.")
            }
        }
    }

    private func time(_ title: String, _ minutes: Binding<Int>) -> some View {
        DatePicker(title, selection: Binding(
            get: { Calendar.current.date(bySettingHour: minutes.wrappedValue / 60, minute: minutes.wrappedValue % 60, second: 0, of: Date()) ?? Date() },
            set: {
                let parts = Calendar.current.dateComponents([.hour, .minute], from: $0)
                minutes.wrappedValue = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            }), displayedComponents: .hourAndMinute)
    }
}
