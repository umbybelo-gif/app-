import Foundation
import SwiftUI

/// Le due parti dell'app: la giornata di lavoro e i clienti.
struct MainView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(DeviceCalendar.self) private var device
    @Environment(\.scenePhase) private var scenePhase
    @Environment(PortalManager.self) private var portal
    @State private var refresh: Task<Void, Never>?
    @Environment(MessageInbox.self) private var inbox
    @State private var writing: MessageDraft?

    /// Dall'avviso o dal Calendario direttamente al messaggio.
    private func openMessage() {
        guard let key = inbox.key else { return }
        inbox.key = nil
        writing = MessageLink.draft(for: key, in: store.snapshot)
    }

    /// Solo ciò che può cambiare gli avvisi.
    private var reminders: [Reminder] { Reminder.upcoming(store.snapshot) }

    private var exported: [ExportedEvent] {
        device.isExporting ? CalendarExport.events(store.snapshot, includingReleases: device.exportsReleases) : []
    }

    var body: some View {
        TabView {
            HomeView().tabItem { Label("Agenda", systemImage: "calendar") }
            ClientsView().tabItem { Label("Clienti", systemImage: "person.2") }
        }
        .tint(Ink.text)
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 0) { DeliveryBanner(); PortalBanner(); CalendarBanner(); DraftBanner() }
        }
        .onAppear {
            // Una data cambiata nel Calendario deve arrivare anche al portale del cliente.
            device.onLibraryChanged = { portal.sync() }
            device.attach(store)
            openMessage()
        }
        .onChange(of: inbox.key) { _, _ in openMessage() }
        .sheet(item: $writing) { MessageSheet(draft: $0) }
        .onChange(of: exported) { _, _ in device.scheduleSync() }
        .onChange(of: scenePhase) { _, phase in if phase == .active { device.scheduleSync() } }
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

/// Tanti impegni spariti insieme dal Calendario: prima di eliminarli da Ciak si chiede.
struct CalendarBanner: View {
    @Environment(DeviceCalendar.self) private var device

    var body: some View {
        if device.suspiciousDeletions > 0 {
            VStack(alignment: .leading, spacing: 10) {
                Text("Nel Calendario non ci sono più \(device.suspiciousDeletions) impegni di Ciak. Li hai eliminati tu?")
                    .font(.system(size: 15))
                HStack(spacing: 10) {
                    Button("Sì, elimina anche qui") { device.resolveDeletions(.accept) }
                    Button("No, rimettili") { device.resolveDeletions(.restore) }
                }
                .buttonStyle(SmallButtonStyle())
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20).padding(.vertical, 12)
            .background(Ink.surfaceHigh)
        }
    }
}

/// Se iOS ha chiuso l'app mentre compilavi una scheda, la ripropone al rientro.
struct DraftBanner: View {
    @Environment(LibraryStore.self) private var store
    @State private var draft: Client?
    @State private var resuming: Client?

    var body: some View {
        VStack(spacing: 0) {
            if let draft {
                VStack(alignment: .leading, spacing: 10) {
                    Text(draft.name.isEmpty ? "Stavi compilando la scheda di un cliente."
                                            : "Stavi compilando la scheda di \(draft.name).").font(.system(size: 15))
                    HStack(spacing: 10) {
                        Button("Riprendi") { resuming = draft; self.draft = nil }
                        Button("Scarta") { FormDrafts.clear(FormDrafts.client); self.draft = nil }
                    }
                    .buttonStyle(SmallButtonStyle())
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20).padding(.vertical, 12)
                .background(Ink.surfaceHigh)
            }
        }
        // Solo all'apertura dell'app: dopo, una bozza vuol dire che il modulo è ancora sullo schermo.
        .onAppear { draft = FormDrafts.load(Client.self, FormDrafts.client) }
        .sheet(item: $resuming) { ClientEditSheet(existing: store.client($0.id), draft: $0) }
    }
}

struct HomeView: View {
    private enum NewItem: String, Identifiable {
        case appointment, day, release, todo, availability
        var id: String { rawValue }
    }

    @Environment(LibraryStore.self) private var store
    @Environment(AuthManager.self) private var auth
    @Environment(DeviceCalendar.self) private var device

    @State private var selected = Calendar.current.startOfDay(for: Date())
    @State private var isMonth = false
    @State private var adding: NewItem?
    @State private var showSettings = false

    var body: some View {
        let library = store.snapshot
        let agenda = Agenda(library, external: device.events)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    header
                    CalendarGrid(agenda: agenda, selected: $selected, isMonth: $isMonth)
                    today(agenda)
                    availability(library)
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
            .sheet(isPresented: $showSettings) { SettingsView() }
        }
        .sheet(item: $adding) { item in
            switch item {
            case .appointment: AppointmentEditSheet(start: AppointmentEditSheet.suggestedStart(on: selected))
            case .day: DayEditSheet(existing: nil, clientID: nil, start: AppointmentEditSheet.suggestedStart(on: selected))
            case .availability: AvailabilityView()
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

    private func availability(_ library: LibraryFile) -> some View {
        Button { adding = .availability } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Quando sono libero?").font(.system(size: 17, weight: .semibold)).foregroundStyle(Ink.text)
                    Text(Availability(library, external: device.events).first(for: 60).map {
                        "Prima ora libera: \(Formatters.weekday.string(from: $0)), \(Formatters.hour.string(from: $0))"
                    } ?? "Nessuna ora libera nei prossimi 90 giorni")
                    .font(.system(size: 14)).foregroundStyle(Ink.dim).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(Ink.dim)
            }
            .padding(16)
            .background(Ink.surface)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
            let shown = Set(cells.compactMap { $0 }.flatMap { marks[$0] ?? [] }.map(\.category))
            if !shown.isEmpty {
                CategoryLegend(categories: AgendaCategory.allCases.filter(shown.contains)).padding(.top, 8)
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
                        // Sul giorno scelto il fondo è chiaro: i colori non si leggerebbero.
                        CategoryMark(item: item, tint: isSelected ? Ink.onTape : nil).frame(width: 9, height: 6)
                    }
                }
                .frame(height: 6)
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

/// Il segno di un impegno: pieno se è confermato, solo contorno se è in sospeso.
struct CategoryMark: View {
    let item: AgendaItem
    var tint: Color?

    var body: some View {
        let color = tint ?? item.category.color
        if item.isTentative {
            Rectangle().strokeBorder(color, lineWidth: 1.5)
        } else {
            Rectangle().fill(color)
        }
    }
}

/// Cosa vuol dire ogni colore: solo i tipi presenti nel periodo mostrato.
struct CategoryLegend: View {
    let categories: [AgendaCategory]
    private let columns = [GridItem(.adaptive(minimum: 104), spacing: 10)]

    var body: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
            ForEach(categories) { category in
                HStack(spacing: 6) {
                    Rectangle().fill(category.color).frame(width: 12, height: 12)
                    Text(category == .meeting ? "Incontro" : category.label).font(.system(size: 13))
                        .foregroundStyle(Ink.dim).lineLimit(1)
                }
            }
        }
    }
}

// MARK: - Righe dell'agenda

struct AgendaRow: View {
    let item: AgendaItem
    @Environment(LibraryStore.self) private var store
    @Environment(\.openURL) private var openURL
    @State private var editing: Appointment?
    @State private var writing: MessageDraft?

    @ViewBuilder
    private func writeButton(_ key: String) -> some View {
        if item.clientID != nil {
            Button { writing = MessageLink.draft(for: key, in: store.snapshot) } label: {
                Label("Scrivi al cliente", systemImage: "message")
            }
        }
    }

    var body: some View {
        Group {
            switch item.source {
            case .appointment(let id):
                Button { editing = store.appointments.first { $0.id == id } } label: { row }
                    .contextMenu {
                        Button { store.setConfirmed(id, item.isTentative) } label: {
                            Label(item.isTentative ? "Segna confermato" : "Segna da confermare",
                                  systemImage: item.isTentative ? "checkmark" : "questionmark")
                        }
                        writeButton("app-\(id)")
                    }
            case .shoot(let id):
                NavigationLink(value: Route.day(id)) { row }.contextMenu { writeButton("set-\(id)") }
            case .external:
                Button { openCalendar() } label: { row }.accessibilityHint("Apre il Calendario")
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
        .sheet(item: $editing) { AppointmentEditSheet(existing: $0) }
        // Su una vista a parte: due fogli sulla stessa si ostacolano.
        .background { Color.clear.sheet(item: $writing) { MessageSheet(draft: $0) } }
    }

    /// Gli impegni dell'iPhone si modificano nella loro app.
    private func openCalendar() {
        if let url = URL(string: "calshow:\(Int(item.date.timeIntervalSinceReferenceDate))") { openURL(url) }
    }

    private var row: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    if item.isAllDay {
                        Text("Tutto\nil giorno").font(.system(size: 13)).foregroundStyle(Ink.dim)
                    } else {
                        Text(Formatters.hour.string(from: item.date))
                            .font(.system(size: 17, weight: .semibold).monospacedDigit()).foregroundStyle(Ink.text)
                        if let end = item.end {
                            Text(Formatters.hour.string(from: end)).font(.system(size: 14).monospacedDigit())
                                .foregroundStyle(Ink.dim)
                        }
                    }
                }
                .frame(width: 58, alignment: .leading)
                CategoryMark(item: item).frame(width: 7)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title).font(.system(size: 17, weight: .semibold)).foregroundStyle(Ink.text)
                        .multilineTextAlignment(.leading)
                    Text(item.detail).font(.system(size: 14)).foregroundStyle(Ink.dim)
                        .multilineTextAlignment(.leading)
                    if item.isTentative {
                        Text("Da confermare").font(.system(size: 14, weight: .semibold)).foregroundStyle(Ink.text)
                    }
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
    @State private var editing: Appointment?

    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                SectionHeader(title: "Aspettano te").sheet(item: $editing) { AppointmentEditSheet(existing: $0) }
                ForEach(items) { item in
                    VStack(spacing: 0) {
                        HStack(spacing: 12) {
                            open(item) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.title).font(.system(size: 17, weight: .semibold)).foregroundStyle(Ink.text)
                                    Text(text(item)).font(.system(size: 14)).foregroundStyle(Ink.dim)
                                }
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            quickAction(item)
                        }
                        .padding(.vertical, 12)
                        Rule()
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func open<L: View>(_ item: FollowUp, @ViewBuilder label: () -> L) -> some View {
        switch item.source {
        case .release(let target): NavigationLink(value: Route.sketch(target), label: label)
        case .shoot(let id): NavigationLink(value: Route.day(id), label: label)
        case .external: label()
        case .appointment(let id): Button(action: { editing = store.appointments.first { $0.id == id } }, label: label)
        }
    }

    @ViewBuilder
    private func quickAction(_ item: FollowUp) -> some View {
        switch (item.reason, item.source) {
        case (.releasePassed, .release(let target)):
            Button("Pubblicata") { store.updateSketch(target, status: .published) }.buttonStyle(SmallButtonStyle())
        case (.unconfirmed, .appointment(let id)):
            Button("Confermato") { store.setConfirmed(id, true) }.buttonStyle(SmallButtonStyle())
        default:
            EmptyView()
        }
    }

    private func text(_ item: FollowUp) -> String {
        switch item.reason {
        case .unconfirmed(let date):
            let when = "\(Formatters.weekday.string(from: date)) alle \(Formatters.hour.string(from: date)), da confermare"
            return [item.clientName, when].compactMap { $0 }.joined(separator: ", ")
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
