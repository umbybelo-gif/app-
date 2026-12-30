import Foundation
import SwiftUI

struct ProjectDetailView: View {
    let projectID: UUID
    @Environment(LibraryStore.self) private var store

    @State private var showNewSketch = false
    @State private var newSketchTitle = ""
    @State private var editingNotes = false
    @State private var notesDraft = ""
    @State private var exportURL: URL?
    @State private var exporting = false
    @State private var message: String?
    @State private var recordingTarget: RecordingTarget?
    @State private var pendingDelete: Sketch?
    @State private var editingDay = false
    @State private var writing: MessageDraft?
    @State private var addingList = false
    @State private var listDraft = ""
    @Environment(DeliveryManager.self) private var delivery

    private var project: Project? { store.project(projectID) }
    private var accent: Color { Color.project(project?.colorIndex ?? 0) }

    var body: some View {
        ZStack {
            Ink.bg.ignoresSafeArea()

            if let project {
                content(project)
            } else {
                EmptyStateView(title: "Giornata non trovata",
                               message: "Potrebbe essere stato eliminato.")
            }
        }
        .navigationTitle(project?.name ?? "Giornata")
        .navigationBarTitleDisplayMode(.inline)
        .bandNavigationBar(accent)
        .toolbar { toolbar }
        .nameAlert("Nuova clip", placeholder: "Titolo della clip",
                   isPresented: $showNewSketch, text: $newSketchTitle) {
            store.addSketch(to: projectID, title: newSketchTitle.trimmingCharacters(in: .whitespaces))
        }
        .sheet(isPresented: $editingDay) {
            if let project { DayEditSheet(existing: project, clientID: project.clientID) }
        }
        .sheet(item: $writing) { MessageSheet(draft: $0) }
        .sheet(isPresented: $addingList) {
            TextEditorSheet(title: "Una clip per riga", text: $listDraft) {
                store.addSketches(to: projectID, titles: listDraft)
            }
        }
        .sheet(isPresented: $editingNotes) {
            TextEditorSheet(title: "Note della giornata", text: $notesDraft) {
                store.updateProject(projectID, notes: notesDraft)
            }
        }
        .sheet(item: Binding(get: { exportURL.map(ExportPayload.init) },
                             set: { if $0 == nil { exportURL = nil } })) { payload in
            ShareSheet(items: [payload.url])
        }
        .fullScreenCover(item: $recordingTarget) { target in
            CameraScreen(target: target)
        }
        .messageAlert("Ciak", message: $message)
        .confirmationDialog("Eliminare “\(pendingDelete?.title ?? "")”?",
                            isPresented: Binding(get: { pendingDelete != nil },
                                                 set: { if !$0 { pendingDelete = nil } }),
                            titleVisibility: .visible) {
            Button("Elimina clip e riprese", role: .destructive) {
                if let pendingDelete {
                    store.deleteSketch(RecordingTarget(projectID: projectID, sketchID: pendingDelete.id))
                }
                pendingDelete = nil
            }
            Button("Annulla", role: .cancel) { pendingDelete = nil }
        }
        .overlay { if exporting { ProgressOverlay(text: "Preparo l'archivio") } }
    }

    // MARK: Contenuto

    private func content(_ project: Project) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                hero(project)

                if !project.notes.isEmpty {
                    Text(project.notes)
                        .font(.system(size: 13))
                        .foregroundStyle(Ink.dim)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                SectionHeader(title: "Clip", trailing: "\(project.sketches.count)")

                if project.sketches.isEmpty {
                    EmptyStateView(title: "Nessuna clip",
                                   message: "Una clip è un video finito. Dentro finiscono tutte le riprese che la compongono.",
                                   actionTitle: "Crea clip") { startNewSketch() }
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(project.sketches.enumerated()), id: \.element.id) { index, sketch in
                            NavigationLink {
                                SketchDetailView(target: RecordingTarget(projectID: projectID, sketchID: sketch.id))
                            } label: {
                                SketchCard(sketch: sketch, store: store)
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button {
                                    recordingTarget = RecordingTarget(projectID: projectID, sketchID: sketch.id)
                                } label: { Label("Registra", systemImage: "record.circle") }

                                Button {
                                    delivery.send([RecordingTarget(projectID: projectID, sketchID: sketch.id)],
                                                  scope: .all, notify: delivery.telegramReady)
                                } label: { Label("Invia al montaggio", systemImage: "paperplane") }
                                .disabled(sketch.clips.isEmpty)

                                StatusMenu(target: RecordingTarget(projectID: projectID, sketchID: sketch.id),
                                           status: sketch.status)

                                Menu {
                                    ForEach(otherDays) { day in
                                        Button("\(day.name), \(Formatters.day.string(from: day.shootDate))") {
                                            store.moveSketch(RecordingTarget(projectID: projectID, sketchID: sketch.id),
                                                             to: day.id)
                                        }
                                    }
                                } label: { Label("Sposta in un'altra giornata", systemImage: "folder") }
                                .disabled(otherDays.isEmpty)

                                if index > 0 {
                                    Button {
                                        store.moveSketches(in: projectID,
                                                           from: IndexSet(integer: index), to: index - 1)
                                    } label: { Label("Sposta su", systemImage: "arrow.up") }
                                }
                                if index < project.sketches.count - 1 {
                                    Button {
                                        store.moveSketches(in: projectID,
                                                           from: IndexSet(integer: index), to: index + 2)
                                    } label: { Label("Sposta giù", systemImage: "arrow.down") }
                                }

                                Button(role: .destructive) {
                                    pendingDelete = sketch
                                } label: { Label("Elimina clip", systemImage: "trash") }
                            }
                        }
                    }

                    Button {
                        startNewSketch()
                    } label: {
                        Label("Nuova clip", systemImage: "plus")
                    }
                    .buttonStyle(OutlineButtonStyle())
                    .padding(.top, 2)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 60)
        }
        .scrollIndicators(.hidden)
    }

    private func hero(_ project: Project) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(store.client(project.clientID)?.name ?? "Senza cliente").font(.system(size: 16, weight: .semibold))
            Text(project.name).displayFont(46).fixedSize(horizontal: false, vertical: true)
            Text(summary(project)).font(.system(size: 15))
        }
        .band(accent)
    }

    private var otherDays: [Project] {
        store.projects(of: project?.clientID).filter { $0.id != projectID && !$0.isPlanning && !$0.isArchived }
    }

    private func summary(_ project: Project) -> String {
        var parts = [Formatters.count(project.clipCount, "ripresa", "riprese")]
        if !project.isPlanning {
            var day = Formatters.weekday.string(from: project.shootDate)
            if project.hasTime { day += " alle \(Formatters.hour.string(from: project.shootDate))" }
            parts.insert(day, at: 0)
        }
        if project.totalDuration > 0 { parts.append(Formatters.duration(project.totalDuration)) }
        if project.toShootCount > 0 { parts.append("\(project.toShootCount) da girare") }
        return parts.joined(separator: ", ")
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Button { startNewSketch() } label: { Label("Nuova clip", systemImage: "plus") }
                Button {
                    listDraft = ""
                    addingList = true
                } label: { Label("Lista clip da girare", systemImage: "list.bullet") }
                Button { editingDay = true } label: {
                    Label("Modifica giornata", systemImage: "pencil")
                }
                if let project, !project.isPlanning, let client = store.client(project.clientID) {
                    Button { writing = MessageText.shoot(project, client: client) } label: {
                        Label("Scrivi al cliente", systemImage: "message")
                    }
                }
                Button {
                    notesDraft = project?.notes ?? ""
                    editingNotes = true
                } label: { Label("Note della giornata", systemImage: "note.text") }

                Divider()

                Button { sendDay(.all) } label: {
                    Label("Invia tutto al montaggio", systemImage: "paperplane")
                }
                Button { sendDay(.selects) } label: {
                    Label("Invia solo le riprese buone", systemImage: "star")
                }
                Button { exportProject() } label: {
                    Label("Esporta tutto (.zip)", systemImage: "square.and.arrow.up")
                }

                if let project {
                    Menu("Colore") {
                        ForEach(ProjectPalette.colors.indices, id: \.self) { index in
                            Button {
                                store.updateProject(projectID, colorIndex: index)
                            } label: {
                                Label("Colore \(index + 1)",
                                      systemImage: project.colorIndex == index ? "checkmark.circle.fill" : "circle.fill")
                            }
                        }
                    }
                }

                Button {
                    store.updateProject(projectID, isArchived: !(project?.isArchived ?? false))
                } label: {
                    Label(project?.isArchived == true ? "Ripristina" : "Archivia", systemImage: "archivebox")
                }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 15, weight: .bold))
            }
        }
    }

    private func startNewSketch() {
        newSketchTitle = ""
        showNewSketch = true
    }

    private func sendDay(_ scope: DeliveryManager.Scope) {
        let targets = (project?.sketches ?? [])
            .filter { sketch in sketch.clips.contains { scope == .all || $0.isSelect } }
            .map { RecordingTarget(projectID: projectID, sketchID: $0.id) }
        if targets.isEmpty {
            message = scope == .all ? "Non ci sono riprese da inviare." : "Nessuna ripresa è segnata come buona."
        } else {
            delivery.send(targets, scope: scope, notify: delivery.telegramReady)
        }
    }

    private func exportProject() {
        guard let project else { return }
        exporting = true
        let groups = project.sketches.map { (sketch: $0, clips: $0.clips) }
        let name = project.name
        Task {
            do {
                let url = try await Exporter.makeArchiveAsync(projectName: name, groups: groups)
                exporting = false
                exportURL = url
            } catch {
                exporting = false
                message = error.localizedDescription
            }
        }
    }
}

// MARK: - Scheda sketch

struct SketchCard: View {
    let sketch: Sketch
    let store: LibraryStore

    private let coverHeight: CGFloat = 80
    private var cover: Clip? { sketch.clips.first(where: \.isSelect) ?? sketch.clips.last }

    private var summary: String {
        guard !sketch.clips.isEmpty else { return "Nessuna ripresa" }
        let takes = Formatters.count(sketch.clips.count, "ripresa", "riprese")
        return sketch.selectsCount > 0 ? "\(takes), \(Formatters.count(sketch.selectsCount, "buona", "buone"))" : takes
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                if let cover {
                    ClipThumbnail(clip: cover, url: store.url(for: cover), cornerRadius: 0)
                        .frame(width: cover.coverWidth(height: coverHeight), height: coverHeight)
                } else {
                    Rectangle().fill(Ink.surfaceHigh).frame(width: 45, height: coverHeight)
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text(sketch.title).displayFont(24).foregroundStyle(Ink.text).lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(summary).font(.system(size: 14)).foregroundStyle(Ink.dim)
                    if let answer = sketch.currentAnswer {
                        Text(answer.isApproval ? "Approvata dal cliente" : "Il cliente chiede modifiche")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(answer.isApproval ? Ink.good : Ink.gold)
                    }
                }
                Spacer(minLength: 0)
                TechChip(text: sketch.status.label, tint: sketch.status.tint)
            }
            .padding(.vertical, 12)
            Rule()
        }
        .contentShape(Rectangle())
    }
}

// MARK: - Editor di testo a tutta pagina

struct TextEditorSheet: View {
    let title: String
    @Binding var text: String
    let onSave: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var draft = ""

    var body: some View {
        NavigationStack {
            ZStack {
                Ink.bg.ignoresSafeArea()
                TextEditor(text: $draft)
                    .scrollContentBackground(.hidden)
                    .font(.system(size: 15))
                    .foregroundStyle(Ink.text)
                    .padding(14)
                    .background(Ink.surface, in: Rectangle())
                    .padding(16)
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .darkNavigationBar()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annulla") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Salva") {
                        text = draft
                        onSave()
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .onAppear { draft = text }
        }
        .tint(Ink.accent)
    }
}
