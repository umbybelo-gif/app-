import Foundation
import SwiftUI

struct SketchDetailView: View {
    let target: RecordingTarget
    @Environment(LibraryStore.self) private var store

    @State private var showCamera = false
    @State private var showRename = false
    @State private var renameText = ""
    @State private var editingScript = false
    @State private var editingNotes = false
    @State private var notesDraft = ""
    @State private var selection = Set<UUID>()
    @State private var isSelecting = false
    @State private var exportURL: URL?
    @State private var exporting = false
    @State private var message: String?
    @State private var showMovePicker = false
    @State private var showPhotoImport = false
    @State private var showFileImport = false
    @State private var confirmFreeSpace = false
    @State private var busy: String?
    @Environment(DeliveryManager.self) private var delivery

    private var sketch: Sketch? { store.sketch(target) }
    private var project: Project? { store.project(target.projectID) }
    private var accent: Color { Color.project(project?.colorIndex ?? 0) }

    private let columns = [GridItem(.adaptive(minimum: 158), spacing: 10)]

    var body: some View {
        ZStack {
            Ink.bg.ignoresSafeArea()

            if let sketch {
                content(sketch)
            } else {
                EmptyStateView(title: "Clip non trovata",
                               message: "Potrebbe essere stata eliminata.")
            }
        }
        .navigationTitle(sketch?.title ?? "Clip")
        .navigationBarTitleDisplayMode(.inline)
        .bandNavigationBar(accent)
        .toolbar(.hidden, for: .tabBar)
        .toolbar { toolbar }
        .safeAreaInset(edge: .bottom) { bottomBar }
        .fullScreenCover(isPresented: $showCamera) { CameraScreen(target: target) }
        .nameAlert("Rinomina clip", placeholder: "Titolo",
                   isPresented: $showRename, text: $renameText) {
            store.updateSketch(target, title: renameText.trimmingCharacters(in: .whitespaces))
        }
        .sheet(isPresented: $editingScript) {
            ScriptSheet(target: target, text: sketch?.script ?? "")
        }
        .sheet(isPresented: $editingNotes) {
            TextEditorSheet(title: "Istruzioni per chi monta", text: $notesDraft) {
                store.updateSketch(target, notes: notesDraft)
            }
        }
        .sheet(isPresented: $showMovePicker) {
            MoveClipsView(source: target, clipIDs: Array(selection)) {
                selection.removeAll()
                isSelecting = false
            }
        }
        .sheet(item: Binding(get: { exportURL.map(ExportPayload.init) },
                             set: { if $0 == nil { exportURL = nil } })) { payload in
            ShareSheet(items: [payload.url])
        }
        .messageAlert("Ciak", message: $message)
        .overlay { if let text = busy ?? (exporting ? "Preparo i file" : nil) { ProgressOverlay(text: text) } }
        .confirmationDialog("Liberare spazio sul telefono?", isPresented: $confirmFreeSpace,
                            titleVisibility: .visible) {
            Button("Togli dal telefono i video verificati", role: .destructive) { freeSpace() }
            Button("Annulla", role: .cancel) {}
        } message: {
            Text("Controllo che su Drive ci sia una copia identica di ogni ripresa, poi la tolgo dal telefono. Potrai riscaricarla quando vuoi.")
        }
        .videoImporter(target: target, showPhotos: $showPhotoImport, showFiles: $showFileImport)
    }

    // MARK: Contenuto

    private func content(_ sketch: Sketch) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                hero(sketch)

                ContentCard(target: target, sketch: sketch)

                if let link = sketch.driveLink { deliveryCard(sketch, link: link) }

                scriptCard(sketch)

                if sketch.clips.isEmpty {
                    VStack(spacing: 10) {
                        EmptyStateView(title: "Nessuna ripresa",
                                       message: "Premi il pulsante rosso per girare la prima ripresa, oppure aggiungi un video che hai già.")
                        Button("Importa un video") { showPhotoImport = true }
                            .buttonStyle(OutlineButtonStyle())
                            .frame(maxWidth: 240)
                    }
                    .padding(.top, 20)
                } else {
                    SectionHeader(title: "Riprese", trailing: "\(sketch.clips.count)")

                    LazyVGrid(columns: columns, spacing: 10) {
                        ForEach(sketch.clips) { clip in
                            clipCell(clip)
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
    }

    @ViewBuilder
    private func scriptCard(_ sketch: Sketch) -> some View {
        Button { editingScript = true } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text("Copione").font(.system(size: 14, weight: .semibold)).foregroundStyle(Ink.dim)
                Text(sketch.script.isEmpty ? "Scrivilo o importalo: lo leggerai sullo schermo mentre registri."
                                           : sketch.script)
                    .font(.system(size: 16))
                    .foregroundStyle(sketch.script.isEmpty ? Ink.dim : Ink.text)
                    .lineLimit(6)
                    .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(Ink.surface)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        if !sketch.notes.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Istruzioni per chi monta").font(.system(size: 14, weight: .semibold)).foregroundStyle(Ink.dim)
                Text(sketch.notes).font(.system(size: 16)).foregroundStyle(Ink.text)
            }
        }
    }

    private func hero(_ sketch: Sketch) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text([store.client(project?.clientID)?.name, project?.name].compactMap { $0 }.joined(separator: ", "))
                .font(.system(size: 16, weight: .semibold))
            Text(sketch.title).displayFont(46).fixedSize(horizontal: false, vertical: true)
            HStack {
                Text(summary(sketch)).font(.system(size: 15))
                Spacer()
                Menu {
                    StatusOptions(target: target, status: sketch.status)
                } label: {
                    HStack(spacing: 6) {
                        Text(sketch.status.label)
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: 11, weight: .bold))
                    }
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(sketch.status.tint)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 40)
                    .background(Ink.onTape)
                }
            }
        }
        .band(accent)
    }

    private func summary(_ sketch: Sketch) -> String {
        var parts = [Formatters.count(sketch.clips.count, "ripresa", "riprese")]
        if sketch.selectsCount > 0 { parts.append(Formatters.count(sketch.selectsCount, "buona", "buone")) }
        if sketch.totalDuration > 0 { parts.append(Formatters.duration(sketch.totalDuration)) }
        return parts.joined(separator: ", ")
    }

    private func deliveryCard(_ sketch: Sketch, link: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(sketch.sentAt.map { "Su Drive dal \(Formatters.date.string(from: $0))" } ?? "Su Drive")
                .techFont(9, weight: .bold).foregroundStyle(Ink.faint)
            HStack(spacing: 10) {
                if let url = URL(string: link) {
                    Link(destination: url) { deliveryTile("folder", "Apri") }
                }
                if let project {
                    // Condiviso da te e non da un bot: lo vedono anche gli altri bot di Telegram.
                    ShareLink(item: DeliveryText.plain(client: store.client(project.clientID),
                                                       project: project, sketch: sketch)) {
                        deliveryTile("square.and.arrow.up", "Inoltra")
                    }
                }
                if delivery.telegramReady {
                    Button { notifyAgain() } label: { deliveryTile("paperplane", "Telegram") }
                }
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .card(radius: 14)
    }

    private func deliveryTile(_ icon: String, _ label: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 15, weight: .semibold))
            Text(label).techFont(8.5)
        }
        .foregroundStyle(Ink.text)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 11)
        .card(radius: 12, fill: Ink.surfaceHigh)
    }

    private func clipCell(_ clip: Clip) -> some View {
        let selected = selection.contains(clip.id)
        return ZStack(alignment: .topTrailing) {
            if isSelecting {
                ClipCard(clip: clip, url: store.url(for: clip), selected: selected)
                    .onTapGesture {
                        if selected { selection.remove(clip.id) } else { selection.insert(clip.id) }
                    }
            } else {
                NavigationLink {
                    ClipDetailView(target: target, clipID: clip.id)
                } label: {
                    ClipCard(clip: clip, url: store.url(for: clip), selected: false)
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button {
                        toggleSelect(clip)
                    } label: {
                        Label(clip.isSelect ? "Togli da buone" : "Segna come buona",
                              systemImage: clip.isSelect ? "star.slash" : "star")
                    }
                    Button {
                        if store.hasLocalFile(clip) { exportURL = store.url(for: clip) }
                        else { message = ExportError.notOnPhone(1).localizedDescription }
                    } label: {
                        Label("Condividi", systemImage: "square.and.arrow.up")
                    }
                    Button { saveToPhotos([clip]) } label: {
                        Label("Salva in Foto", systemImage: "photo.badge.arrow.down")
                    }
                    Divider()
                    Button(role: .destructive) {
                        store.deleteClip(clip.id, in: target)
                    } label: { Label("Elimina", systemImage: "trash") }
                }
            }

            // Marcare una ripresa come buona deve costare un tocco, non un menu.
            badge(for: clip, selected: selected)
                .padding(7)
        }
    }

    private func badge(for clip: Clip, selected: Bool) -> some View {
        Group {
            if isSelecting {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(selected ? Ink.accent : .white.opacity(0.7))
                    .background(Circle().fill(.black.opacity(selected ? 0 : 0.35)))
                    .allowsHitTesting(false)
            } else {
                Button {
                    toggleSelect(clip)
                } label: {
                    Image(systemName: clip.isSelect ? "star.fill" : "star")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(clip.isSelect ? Ink.bg : .white)
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(clip.isSelect ? Ink.gold : .black.opacity(0.45)))
                        .overlay(Circle().strokeBorder(.white.opacity(clip.isSelect ? 0 : 0.25), lineWidth: 1))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func toggleSelect(_ clip: Clip) {
        store.updateClip(clip.id, in: target, isSelect: !clip.isSelect)
    }

    // MARK: Barra inferiore

    private var bottomBar: some View {
        Group {
            if isSelecting {
                HStack(spacing: 12) {
                    Button("Annulla") { isSelecting = false; selection.removeAll() }
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Ink.dim)

                    Spacer()
                    Text("\(selection.count) selezionate").techFont(10).foregroundStyle(Ink.text)
                    Spacer()

                    Menu {
                        Button { exportSelection() } label: { Label("Esporta .zip", systemImage: "square.and.arrow.up") }
                        Button { saveToPhotos(selectedClips) } label: { Label("Salva in Foto", systemImage: "photo.badge.arrow.down") }
                        Button { showMovePicker = true } label: { Label("Sposta in…", systemImage: "folder") }
                        Divider()
                        Button(role: .destructive) {
                            for id in selection { store.deleteClip(id, in: target) }
                            selection.removeAll(); isSelecting = false
                        } label: { Label("Elimina", systemImage: "trash") }
                    } label: {
                        Image(systemName: "ellipsis.circle.fill")
                            .font(.system(size: 26))
                            .foregroundStyle(selection.isEmpty ? Ink.faint : Ink.accent)
                    }
                    .disabled(selection.isEmpty)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
                .background(Ink.surfaceHigh)
            } else {
                HStack(spacing: 10) {
                    Button {
                        showCamera = true
                    } label: {
                        HStack(spacing: 8) {
                            Circle().fill(Ink.onTape).frame(width: 10, height: 10)
                            Text("Registra ciak \(sketch?.nextTake ?? 1)")
                        }
                    }
                    .buttonStyle(AccentButtonStyle(tint: Ink.live))

                    Menu {
                        Button { sendToEditing(.all) } label: { Label("Invia tutte le riprese", systemImage: "paperplane") }
                        Button { sendToEditing(.selects) } label: { Label("Invia solo le buone", systemImage: "star") }
                    } label: {
                        Image(systemName: "paperplane.fill")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(Ink.text)
                            .frame(width: 52, height: 52)
                            .card(radius: 14, fill: Ink.surfaceHigh)
                    }
                    .disabled(sketch?.clips.isEmpty ?? true)

                    Menu {
                        Button { showPhotoImport = true } label: { Label("Importa da Foto", systemImage: "photo.on.rectangle") }
                        Button { showFileImport = true } label: { Label("Importa da File", systemImage: "folder.badge.plus") }
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(Ink.text)
                            .frame(width: 52, height: 52)
                            .card(radius: 14, fill: Ink.surfaceHigh)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 10)
                .background(Ink.bg)
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Button {
                    isSelecting.toggle()
                    selection.removeAll()
                } label: { Label(isSelecting ? "Fine selezione" : "Seleziona", systemImage: "checkmark.circle") }

                Button {
                    renameText = sketch?.title ?? ""
                    showRename = true
                } label: { Label("Rinomina", systemImage: "pencil") }

                Button {
                    editingScript = true
                } label: { Label("Copione", systemImage: "text.alignleft") }

                Button {
                    notesDraft = sketch?.notes ?? ""
                    editingNotes = true
                } label: { Label("Istruzioni per chi monta", systemImage: "scissors") }

                Divider()

                Button { sendToEditing(.all) } label: {
                    Label("Invia tutto al montaggio", systemImage: "paperplane")
                }
                Button { sendToEditing(.selects) } label: {
                    Label("Invia solo le buone", systemImage: "star")
                }
                if sketch?.clips.contains(where: { $0.driveFileID != nil && !$0.isOffloaded }) == true {
                    Button { confirmFreeSpace = true } label: {
                        Label("Libera spazio sul telefono", systemImage: "iphone.and.arrow.forward")
                    }
                }

                Divider()

                Button { showPhotoImport = true } label: { Label("Importa da Foto", systemImage: "photo.on.rectangle") }
                Button { showFileImport = true } label: { Label("Importa da File", systemImage: "folder.badge.plus") }

                Divider()

                Button { exportAll() } label: { Label("Esporta tutto (.zip)", systemImage: "square.and.arrow.up") }
                Button { exportSelects() } label: { Label("Esporta solo le buone", systemImage: "star") }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 15, weight: .bold))
            }
        }
    }

    // MARK: Azioni

    private func sendToEditing(_ scope: DeliveryManager.Scope) {
        let clips = sketch?.clips ?? []
        guard clips.contains(where: { scope == .all || $0.isSelect }) else {
            message = scope == .all ? "Non ci sono riprese da inviare."
                                    : "Nessuna ripresa è segnata come buona: tocca la stella per marcarla."
            return
        }
        delivery.send([target], scope: scope, notify: delivery.telegramReady)
    }

    private func notifyAgain() {
        busy = "Avviso su Telegram"
        Task {
            do {
                try await delivery.notify(target)
                message = "Avviso inviato."
            } catch {
                message = error.localizedDescription
            }
            busy = nil
        }
    }

    private func freeSpace() {
        busy = "Verifico le copie"
        Task {
            do {
                let freed = try await delivery.freeSpace(target)
                message = freed > 0 ? "Liberati \(Formatters.bytes(freed))."
                                    : "Nessuna ripresa ha ancora una copia identica su Drive: non ho tolto nulla."
            } catch {
                message = error.localizedDescription
            }
            busy = nil
        }
    }

    private var selectedClips: [Clip] {
        (sketch?.clips ?? []).filter { selection.contains($0.id) }
    }

    private func saveToPhotos(_ clips: [Clip]) {
        let urls = clips.map { store.url(for: $0) }
        Task {
            do {
                try await Exporter.saveToPhotoLibrary(urls)
                message = urls.count == 1 ? "Video salvato in Foto." : "\(urls.count) video salvati in Foto."
                isSelecting = false
                selection.removeAll()
            } catch {
                message = error.localizedDescription
            }
        }
    }

    private func exportAll() { export(clips: sketch?.clips ?? []) }

    private func exportSelects() {
        let selects = (sketch?.clips ?? []).filter(\.isSelect)
        if selects.isEmpty {
            message = "Nessuna clip è segnata come buona. Tienile premute per marcarle."
            return
        }
        export(clips: selects)
    }

    private func exportSelection() { export(clips: selectedClips) }

    private func export(clips: [Clip]) {
        guard let sketch, !clips.isEmpty else {
            message = "Non c'è nulla da esportare."
            return
        }
        exporting = true
        let name = "\(project?.name ?? "Giornata") - \(sketch.title)"
        let groups = [(sketch: sketch, clips: clips)]
        Task {
            do {
                let url = try await Exporter.makeArchiveAsync(projectName: name, groups: groups)
                exporting = false
                exportURL = url
                isSelecting = false
                selection.removeAll()
            } catch {
                exporting = false
                message = error.localizedDescription
            }
        }
    }
}

// MARK: - Scheda clip

struct ClipCard: View {
    let clip: Clip
    let url: URL
    let selected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topLeading) {
                // Il riquadro prende la forma del girato: i verticali restano verticali.
                ClipThumbnail(clip: clip, url: url, cornerRadius: 0)
                    .aspectRatio(clip.aspectRatio, contentMode: .fit)

                HStack(spacing: 5) {
                    Text(String(format: "%02d", clip.take))
                        .font(.system(size: 17, weight: .bold).monospacedDigit())
                        .foregroundStyle(Ink.onTape)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(clip.isSelect ? Ink.gold : Ink.text)

                    if clip.isOffloaded || clip.driveFileID != nil {
                        Image(systemName: clip.isOffloaded ? "icloud.and.arrow.down" : "checkmark.icloud")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(5)
                            .background(.black.opacity(0.55), in: Circle())
                    }
                    if clip.isImported {
                        Image(systemName: "square.and.arrow.down")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(5)
                            .background(.black.opacity(0.55), in: Circle())
                    }
                }
            }
            .overlay(alignment: .bottomTrailing) {
                Text(clip.durationLabel)
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.black.opacity(0.5), in: Rectangle())
                    .padding(8)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(clip.technicalSummary)
                    .techFont(8.5)
                    .foregroundStyle(Ink.faint)
                    .lineLimit(1)
                if !clip.note.isEmpty {
                    Text(clip.note)
                        .font(.system(size: 13))
                        .foregroundStyle(Ink.dim)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(9)
        }
        .background(Ink.surface)
        .clipShape(Rectangle())
        .overlay(
            Rectangle()
                .strokeBorder(selected ? Ink.accent : (clip.isSelect ? Ink.gold : Color.clear),
                              lineWidth: selected || clip.isSelect ? 2 : 1)
        )
    }
}

// MARK: - Scelta della destinazione

struct MoveClipsView: View {
    let source: RecordingTarget
    let clipIDs: [UUID]
    let onDone: () -> Void

    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                Ink.bg.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        ForEach(store.projects.filter { !$0.isArchived }) { project in
                            VStack(alignment: .leading, spacing: 8) {
                                SectionHeader(title: project.name)
                                ForEach(project.sketches) { sketch in
                                    let destination = RecordingTarget(projectID: project.id, sketchID: sketch.id)
                                    Button {
                                        for id in clipIDs { store.moveClip(id, from: source, to: destination) }
                                        onDone()
                                        dismiss()
                                    } label: {
                                        HStack {
                                            Text(sketch.title)
                                                .font(.system(size: 15, weight: .medium))
                                                .foregroundStyle(destination == source ? Ink.faint : Ink.text)
                                            Spacer()
                                            if destination == source {
                                                Text("attuale").techFont(9).foregroundStyle(Ink.faint)
                                            } else {
                                                Image(systemName: "arrow.right")
                                                    .font(.system(size: 12, weight: .bold))
                                                    .foregroundStyle(Ink.faint)
                                            }
                                        }
                                        .padding(14)
                                        .card(radius: 14)
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(destination == source)
                                }
                            }
                        }
                    }
                    .padding(20)
                }
                .scrollIndicators(.hidden)
            }
            .navigationTitle("Sposta in")
            .navigationBarTitleDisplayMode(.inline)
            .darkNavigationBar()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } }
            }
        }
        .tint(Ink.accent)
    }
}
