import Foundation
import SwiftUI

/// Le due parti dell'app: la giornata di lavoro e i clienti.
struct MainView: View {
    @Environment(LibraryStore.self) private var store
    @State private var refresh: Task<Void, Never>?

    /// Solo ciò che può cambiare gli avvisi.
    private var reminders: [Reminder] { Reminder.upcoming(store.snapshot) }

    var body: some View {
        TabView {
            HomeView().tabItem { Label("Agenda", systemImage: "calendar") }
            ClientsView().tabItem { Label("Clienti", systemImage: "person.2") }
        }
        .tint(Ink.text)
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 0) { DeliveryBanner(); PortalBanner() }
        }
        .onChange(of: reminders, initial: true) { _, _ in
            refresh?.cancel()
            refresh = Task {
                // Più modifiche ravvicinate producono un solo aggiornamento.
                try? await Task.sleep(nanoseconds: 800_000_000)
                if !Task.isCancelled { await ReminderScheduler.refresh(store.snapshot) }
            }
        }
    }
}

struct HomeView: View {
    private enum NewItem: String, Identifiable {
        case appointment, day, release, todo
        var id: String { rawValue }
    }

    @Environment(LibraryStore.self) private var store
    @Environment(AuthManager.self) private var auth

    @State private var selected = Calendar.current.startOfDay(for: Date())
    @State private var isMonth = false
    @State private var adding: NewItem?
    @State private var showSettings = false

    var body: some View {
        let library = store.snapshot
        let agenda = Agenda(library)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    header
                    CalendarGrid(agenda: agenda, selected: $selected, isMonth: $isMonth)
                    today(agenda)
                    FollowUpList(items: FollowUp.all(in: library))
                    TodoList()
                    upcoming(agenda)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 40)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .screen()
            .toolbar(.hidden, for: .navigationBar)
            .routes()
            .onAppear { auth.closePrivate() }
            .sheet(isPresented: $showSettings) { SettingsView() }
        }
        .sheet(item: $adding) { item in
            switch item {
            case .appointment: AppointmentEditSheet(existing: nil, day: selected)
            case .day: DayEditSheet(existing: nil, clientID: nil, day: selected)
            case .release: ReleaseSheet(day: selected)
            case .todo: TodoEditSheet(existing: nil, day: selected)
            }
        }
    }

    private var header: some View {
        HStack(alignment: .bottom, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text(Formatters.weekdayName.string(from: selected).capitalized)
                    .font(.system(size: 17, weight: .semibold)).foregroundStyle(Ink.dim)
                Text(Formatters.dayMonth.string(from: selected)).displayFont(50).foregroundStyle(Ink.text)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            Spacer(minLength: 8)
            GlyphButton(icon: "lock", label: "Blocca l'app") { auth.lock(manual: true) }
            GlyphButton(icon: "gearshape", label: "Impostazioni") { showSettings = true }
            Menu {
                Button { adding = .appointment } label: { Label("Appuntamento", systemImage: "clock") }
                Button { adding = .day } label: { Label("Giornata di riprese", systemImage: "video") }
                Button { adding = .release } label: { Label("Uscita di un contenuto", systemImage: "paperplane") }
                Button { adding = .todo } label: { Label("Cosa da fare", systemImage: "checkmark.square") }
            } label: {
                Image(systemName: "plus").font(.system(size: 19, weight: .medium)).foregroundStyle(Ink.text)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("Aggiungi")
        }
        .padding(.top, 10)
    }

    @ViewBuilder
    private func today(_ agenda: Agenda) -> some View {
        let items = agenda.on(selected)
        VStack(alignment: .leading, spacing: 0) {
            if items.isEmpty {
                Text(Calendar.current.isDateInToday(selected) ? "Niente in programma oggi." : "Niente in programma.")
                    .font(.system(size: 16)).foregroundStyle(Ink.dim).padding(.vertical, 6)
            }
            ForEach(items) { AgendaRow(item: $0) }
        }
    }

    @ViewBuilder
    private func upcoming(_ agenda: Agenda) -> some View {
        let days = agenda.upcoming(after: selected, days: 14)
        if !days.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                SectionHeader(title: "Prossimi giorni")
                AgendaDays(days: days)
            }
        }
    }
}

struct AgendaDays: View {
    let days: [(day: Date, items: [AgendaItem])]

    var body: some View {
        ForEach(days, id: \.day) { group in
            VStack(alignment: .leading, spacing: 0) {
                Text(Formatters.weekday.string(from: group.day).capitalizedFirst)
                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(Ink.dim)
                ForEach(group.items) { AgendaRow(item: $0) }
            }
        }
    }
}

// MARK: - Calendario

struct CalendarGrid: View {
    let agenda: Agenda
    @Binding var selected: Date
    @Binding var isMonth: Bool

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: 7)

    var body: some View {
        let marks = Dictionary(grouping: agenda.items) { Calendar.current.startOfDay(for: $0.date) }
        let cells = isMonth ? Agenda.monthCells(selected) : Agenda.weekCells(selected)
        VStack(spacing: 6) {
            HStack(spacing: 0) {
                Button { withAnimation(.snappy) { isMonth.toggle() } } label: {
                    HStack(spacing: 6) {
                        Text(Formatters.monthYear.string(from: selected).capitalizedFirst)
                        Image(systemName: isMonth ? "chevron.up" : "chevron.down").font(.system(size: 12, weight: .bold))
                    }
                    .font(.system(size: 17, weight: .semibold)).foregroundStyle(Ink.text)
                    .frame(minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityHint(isMonth ? "Mostra solo la settimana" : "Mostra tutto il mese")
                Spacer()
                if !Calendar.current.isDateInToday(selected) {
                    Button("Oggi") { selected = Calendar.current.startOfDay(for: Date()) }
                        .font(.system(size: 16, weight: .medium)).foregroundStyle(Ink.text)
                        .padding(.trailing, 8)
                }
                GlyphButton(icon: "chevron.left", label: isMonth ? "Mese precedente" : "Settimana precedente") { move(-1) }
                GlyphButton(icon: "chevron.right", label: isMonth ? "Mese successivo" : "Settimana successiva") { move(1) }
            }
            LazyVGrid(columns: columns, spacing: 2) {
                ForEach(Array(["L", "M", "M", "G", "V", "S", "D"].enumerated()), id: \.offset) { _, name in
                    Text(name).font(.system(size: 13)).foregroundStyle(Ink.dim)
                }
                ForEach(Array(cells.enumerated()), id: \.offset) { _, day in
                    if let day { cell(day, marks[day] ?? []) } else { Color.clear.frame(height: 50) }
                }
            }
        }
    }

    private func move(_ step: Int) {
        let unit: Calendar.Component = isMonth ? .month : .weekOfYear
        selected = Calendar.current.date(byAdding: unit, value: step, to: selected) ?? selected
    }

    private func cell(_ day: Date, _ items: [AgendaItem]) -> some View {
        let isSelected = Calendar.current.isDate(day, inSameDayAs: selected)
        let isToday = Calendar.current.isDateInToday(day)
        return Button { selected = day } label: {
            VStack(spacing: 5) {
                Text("\(Calendar.current.component(.day, from: day))")
                    .font(.system(size: 18, weight: isToday || isSelected ? .bold : .regular).monospacedDigit())
                    .foregroundStyle(isSelected ? Ink.onTape : Ink.text)
                HStack(spacing: 2) {
                    ForEach(Array(items.prefix(3))) { item in
                        ClientMark(clientID: item.clientID, fallback: isSelected ? Ink.onTape : Ink.dim)
                            .frame(width: 9, height: 5)
                    }
                }
                .frame(height: 5)
            }
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(isSelected ? Ink.text : Color.clear)
            .overlay(Rectangle().strokeBorder(isToday && !isSelected ? Ink.text : Color.clear, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(Formatters.weekday.string(from: day)), \(Formatters.count(items.count, "impegno", "impegni"))")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Un segno nel colore del cliente.
struct ClientMark: View {
    let clientID: UUID?
    var fallback: Color = Ink.dim
    @Environment(LibraryStore.self) private var store

    var body: some View {
        Rectangle().fill(store.client(clientID).map { Color.project($0.colorIndex) } ?? fallback)
    }
}

// MARK: - Righe dell'agenda

struct AgendaRow: View {
    let item: AgendaItem
    @Environment(LibraryStore.self) private var store
    @State private var editing: Appointment?

    var body: some View {
        Group {
            switch item.source {
            case .appointment(let id):
                Button { editing = store.appointments.first { $0.id == id } } label: { row }
            case .shoot(let id):
                NavigationLink(value: Route.day(id)) { row }
            case .release(let target):
                NavigationLink(value: Route.sketch(target)) { row }
                    .contextMenu {
                        Button {
                            store.updateSketch(target, status: item.isDone ? .delivered : .published)
                        } label: {
                            Label(item.isDone ? "Non ancora pubblicata" : "Segna pubblicata", systemImage: "globe")
                        }
                    }
            }
        }
        .buttonStyle(.plain)
        .sheet(item: $editing) { AppointmentEditSheet(existing: $0, day: $0.start) }
    }

    private var row: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(item.isAllDay ? "Tutto\nil giorno" : Formatters.hour.string(from: item.date))
                    .font(.system(size: item.isAllDay ? 13 : 17, weight: item.isAllDay ? .regular : .semibold).monospacedDigit())
                    .foregroundStyle(item.isAllDay ? Ink.dim : Ink.text)
                    .frame(width: 58, alignment: .leading)
                ClientMark(clientID: item.clientID).frame(width: 6)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title).font(.system(size: 17, weight: .semibold)).foregroundStyle(Ink.text)
                        .multilineTextAlignment(.leading)
                    Text(item.detail).font(.system(size: 14)).foregroundStyle(Ink.dim)
                        .multilineTextAlignment(.leading)
                }
                .padding(.vertical, 4)
                Spacer(minLength: 0)
                if item.isDone {
                    Image(systemName: "checkmark").font(.system(size: 15, weight: .bold)).foregroundStyle(Ink.good)
                        .accessibilityLabel("Pubblicata")
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 10)
            Rule()
        }
        .contentShape(Rectangle())
        .opacity(item.isDone ? 0.6 : 1)
    }
}

// MARK: - Da seguire

struct FollowUpList: View {
    let items: [FollowUp]
    @Environment(LibraryStore.self) private var store

    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                SectionHeader(title: "Aspettano te")
                ForEach(items) { item in
                    VStack(spacing: 0) {
                        HStack(spacing: 12) {
                            NavigationLink(value: Route.sketch(item.target)) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.title).font(.system(size: 17, weight: .semibold)).foregroundStyle(Ink.text)
                                    Text(text(item)).font(.system(size: 14)).foregroundStyle(Ink.dim)
                                }
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            if item.reason == .releasePassed {
                                Button("Pubblicata") { store.updateSketch(item.target, status: .published) }
                                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(Ink.text)
                                    .padding(.horizontal, 12).frame(minHeight: 40)
                                    .overlay(Rectangle().strokeBorder(Ink.strokeStrong, lineWidth: 1))
                                    .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 12)
                        Rule()
                    }
                }
            }
        }
    }

    private func text(_ item: FollowUp) -> String {
        switch item.reason {
        case .changesRequested(let comment): return "\(item.clientName ?? "Il cliente") chiede: \(comment)"
        case .releasePassed:
            return [item.clientName, "l'ora di uscita è passata"].compactMap { $0 }.joined(separator: ", ")
        }
    }
}

// MARK: - Cose da fare

struct TodoList: View {
    var clientID: UUID?
    @Environment(LibraryStore.self) private var store
    @State private var newTitle = ""
    @State private var editing: TodoItem?
    @State private var showDone = false
    @FocusState private var isTyping: Bool

    private var mine: [TodoItem] { store.todos.filter { clientID == nil || $0.clientID == clientID } }

    var body: some View {
        let open = TodoOrder.open(mine)
        let done = mine.filter(\.isDone).sorted { ($0.doneAt ?? .distantPast) > ($1.doneAt ?? .distantPast) }
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: "Da fare", trailing: open.isEmpty ? nil : "\(open.count)")
            HStack(spacing: 12) {
                Image(systemName: "plus").font(.system(size: 17, weight: .medium)).foregroundStyle(Ink.dim)
                    .frame(width: 26)
                TextField("", text: $newTitle, prompt: Text("Aggiungi una cosa da fare").foregroundColor(Ink.dim))
                    .font(.system(size: 17)).foregroundStyle(Ink.text)
                    .focused($isTyping)
                    .submitLabel(.done)
                    .onSubmit(add)
            }
            .padding(.vertical, 14)
            Rule()
            ForEach(open) { row($0) }
            if !done.isEmpty {
                HStack {
                    Button(showDone ? "Nascondi completate" : "Mostra completate (\(done.count))") { showDone.toggle() }
                    Spacer()
                    if showDone && clientID == nil {
                        Button("Elimina completate") { store.deleteCompletedTodos() }
                    }
                }
                .font(.system(size: 15)).foregroundStyle(Ink.dim)
                .padding(.vertical, 14)
                if showDone { ForEach(done) { row($0) } }
            }
        }
        .sheet(item: $editing) { TodoEditSheet(existing: $0, day: nil) }
    }

    private func add() {
        let title = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        store.saveTodo(TodoItem(title: title, clientID: clientID))
        newTitle = ""
        // Resta pronto per la successiva.
        isTyping = true
    }

    private func row(_ todo: TodoItem) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button { store.toggleTodo(todo.id) } label: {
                    Image(systemName: todo.isDone ? "checkmark.square.fill" : "square")
                        .font(.system(size: 23)).foregroundStyle(todo.isDone ? Ink.good : Ink.text)
                        .frame(width: 26, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel(todo.isDone ? "Segna da fare: \(todo.title)" : "Segna fatta: \(todo.title)")
                Button { editing = todo } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(todo.title).font(.system(size: 17, weight: todo.isImportant ? .bold : .regular))
                            .strikethrough(todo.isDone).foregroundStyle(todo.isDone ? Ink.dim : Ink.text)
                        if let detail = detail(todo) {
                            Text(detail).font(.system(size: 14))
                                .foregroundStyle(todo.isLate() ? Ink.live : Ink.dim)
                        }
                    }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
            }
            .buttonStyle(.plain)
            .padding(.vertical, 5)
            Rule()
        }
        .contextMenu {
            Button(role: .destructive) { store.deleteTodo(todo.id) } label: { Label("Elimina", systemImage: "trash") }
        }
    }

    private func detail(_ todo: TodoItem) -> String? {
        var parts: [String] = []
        if let due = todo.dueDate, !todo.isDone {
            if todo.isLate() { parts.append("Era per il \(Formatters.day.string(from: due))") }
            else if Calendar.current.isDateInToday(due) { parts.append("Oggi") }
            else { parts.append(Formatters.weekday.string(from: due).capitalizedFirst) }
        }
        if clientID == nil, let client = store.client(todo.clientID) { parts.append(client.name) }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
}
