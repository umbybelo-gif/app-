import Foundation
import SwiftUI

/// Elenco di giornate, con le azioni a pressione lunga.
struct DayList: View {
    let projects: [Project]
    @Environment(LibraryStore.self) private var store
    @State private var editing: Project?
    @State private var pendingDelete: Project?

    var body: some View {
        VStack(spacing: 0) {
            ForEach(projects) { project in
                NavigationLink(value: Route.day(project.id)) {
                    ProjectCard(project: project, store: store)
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button { editing = project } label: {
                        Label("Modifica o cambia cliente", systemImage: "pencil")
                    }
                    Button {
                        store.updateProject(project.id, isArchived: !project.isArchived)
                    } label: {
                        Label(project.isArchived ? "Ripristina" : "Archivia",
                              systemImage: project.isArchived ? "tray.and.arrow.up" : "archivebox")
                    }
                    Button(role: .destructive) { pendingDelete = project } label: {
                        Label("Elimina giornata", systemImage: "trash")
                    }
                }
            }
        }
        .sheet(item: $editing) { DayEditSheet(existing: $0, clientID: $0.clientID) }
        .confirmationDialog("Eliminare “\(pendingDelete?.name ?? "")”?",
                            isPresented: Binding(get: { pendingDelete != nil },
                                                 set: { if !$0 { pendingDelete = nil } }),
                            titleVisibility: .visible) {
            Button("Elimina giornata e video", role: .destructive) {
                if let pendingDelete { store.deleteProject(pendingDelete.id) }
                pendingDelete = nil
            }
            Button("Annulla", role: .cancel) { pendingDelete = nil }
        } message: {
            Text("Vengono cancellati dal telefono tutti i video che contiene. Le copie già inviate restano su Drive.")
        }
    }
}

/// Le giornate senza cliente: quelle nate prima della scheda clienti, o recuperate.
struct UnassignedView: View {
    @Environment(LibraryStore.self) private var store

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Tieni premuta una giornata per assegnarla a un cliente.")
                    .font(.system(size: 13)).foregroundStyle(Ink.dim)
                DayList(projects: store.projects(of: nil))
            }
            .padding(20)
        }
        .scrollIndicators(.hidden)
        .screen()
        .navigationTitle("Da assegnare")
        .navigationBarTitleDisplayMode(.inline)
        .darkNavigationBar()
    }
}

// MARK: - Riga di una giornata

struct ProjectCard: View {
    let project: Project
    let store: LibraryStore

    private let coverHeight: CGFloat = 72

    private var recent: [Clip] {
        Array(project.sketches.flatMap(\.clips).sorted { $0.createdAt > $1.createdAt }.prefix(2))
    }

    private var summary: String {
        var text = Formatters.count(project.sketches.count, "clip", "clip")
        if project.toShootCount > 0 { text += ", \(project.toShootCount) da girare" }
        return project.isArchived ? text + ", archiviata" : text
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 0) {
                    if project.isPlanning {
                        Image(systemName: "calendar").font(.system(size: 26)).foregroundStyle(Ink.text)
                    } else {
                        Text(Formatters.dayNumber.string(from: project.shootDate)).displayFont(38)
                            .foregroundStyle(Ink.text)
                        Text(Formatters.monthShort.string(from: project.shootDate)).font(.system(size: 14))
                            .foregroundStyle(Ink.dim)
                    }
                }
                .frame(width: 46, alignment: .leading)

                VStack(alignment: .leading, spacing: 4) {
                    Text(project.name).font(.system(size: 17, weight: .semibold)).foregroundStyle(Ink.text)
                        .lineLimit(2).multilineTextAlignment(.leading)
                    Text(summary).font(.system(size: 14)).foregroundStyle(Ink.dim)
                }
                Spacer(minLength: 0)
                HStack(spacing: 3) {
                    ForEach(recent) { clip in
                        ClipThumbnail(clip: clip, url: store.url(for: clip), cornerRadius: 0)
                            .frame(width: min(clip.coverWidth(height: coverHeight), 72), height: coverHeight)
                    }
                }
            }
            .padding(.vertical, 12)
            Rule()
        }
        .contentShape(Rectangle())
        .opacity(project.isArchived ? 0.55 : 1)
    }
}
