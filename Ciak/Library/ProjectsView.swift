import Foundation
import SwiftUI

/// Elenco di giornate, con le azioni a pressione lunga.
struct DayList: View {
    let projects: [Project]
    @Environment(LibraryStore.self) private var store
    @State private var editing: Project?
    @State private var pendingDelete: Project?

    var body: some View {
        VStack(spacing: 10) {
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

// MARK: - Scheda giornata

struct ProjectCard: View {
    let project: Project
    let store: LibraryStore

    private var accent: Color { Color.project(project.colorIndex) }
    private let coverHeight: CGFloat = 74

    private var recent: [Clip] {
        Array(project.sketches.flatMap(\.clips).sorted { $0.createdAt > $1.createdAt }.prefix(2))
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Capsule()
                .fill(accent)
                .frame(width: 3, height: 46)
                .shadow(color: accent.opacity(0.8), radius: 6)

            VStack(alignment: .leading, spacing: 8) {
                Text(Formatters.day.string(from: project.shootDate))
                    .techFont(9, weight: .bold)
                    .foregroundStyle(accent)

                Text(project.name)
                    .displayFont(23)
                    .foregroundStyle(project.isArchived ? Ink.dim : Ink.text)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                HStack(spacing: 6) {
                    TechChip(text: "\(project.sketches.count) clip")
                    if project.toShootCount > 0 {
                        TechChip(text: "\(project.toShootCount) da girare", tint: Ink.gold)
                    }
                    if project.isArchived {
                        TechChip(text: "archiviato", icon: "archivebox.fill", tint: Ink.faint)
                    }
                }
            }

            Spacer(minLength: 0)

            // Le ultime riprese, nel loro orientamento vero.
            if !recent.isEmpty {
                HStack(spacing: 4) {
                    ForEach(recent) { clip in
                        ClipThumbnail(clip: clip, url: store.url(for: clip), cornerRadius: 8)
                            .frame(width: clip.coverWidth(height: coverHeight), height: coverHeight)
                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(Ink.stroke, lineWidth: 1))
                    }
                }
            }

            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(Ink.faint)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack {
                Ink.surface
                RadialGradient(colors: [accent.opacity(0.22), .clear],
                               center: .topTrailing, startRadius: 0, endRadius: 200)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
            .strokeBorder(Ink.stroke, lineWidth: 1))
        .opacity(project.isArchived ? 0.55 : 1)
    }
}
