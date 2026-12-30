import Foundation
import PDFKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Scrivere, incollare o importare il copione di una clip.
struct ScriptSheet: View {
    let target: RecordingTarget
    @State private var text: String
    @State private var importing = false
    @State private var message: String?
    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    init(target: RecordingTarget, text: String) {
        self.target = target
        _text = State(initialValue: FormDrafts.load(String.self, FormDrafts.script(target)) ?? text)
    }

    private var summary: String {
        let lines = Script.lines(text).count
        guard lines > 0 else { return "Una battuta per riga: sullo schermo le vedrai una alla volta." }
        let seconds = Script.seconds(text, wordsPerMinute: 130)
        return "\(Formatters.count(lines, "battuta", "battute")), circa \(Formatters.duration(seconds)) a voce"
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                TextEditor(text: $text)
                    .scrollContentBackground(.hidden)
                    .font(.system(size: 18))
                    .foregroundStyle(Ink.text)
                    .padding(10)
                    .background(Ink.surface)
                Text(summary).font(.system(size: 14)).foregroundStyle(Ink.dim)
                Button("Importa da un file") { importing = true }.buttonStyle(OutlineButtonStyle())
            }
            .padding(20)
            .screen()
            .navigationTitle("Copione")
            .navigationBarTitleDisplayMode(.inline)
            .darkNavigationBar()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Salva") {
                        store.updateSketch(target, script: text)
                        dismiss()
                    }
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.plainText, .rtf, .pdf]) { result in
                do {
                    let imported = try ScriptFile.read(result.get())
                    // Si aggiunge in fondo: importare non deve cancellare ciò che era già scritto.
                    text = text.isEmpty ? imported : text + "\n\n" + imported
                } catch {
                    message = error.localizedDescription
                }
            }
            .messageAlert("Ciak", message: $message)
            .onChange(of: text) { _, new in FormDrafts.save(new, FormDrafts.script(target)) }
            .onDisappear { FormDrafts.clear(FormDrafts.script(target)) }
        }
        .tint(Ink.accent)
    }
}

enum ScriptFile {
    struct Unreadable: LocalizedError {
        var errorDescription: String? {
            "Non riesco a leggere il testo di questo file. Se è un PDF fatto di immagini o un documento Word, copia il testo e incollalo qui."
        }
    }

    static func read(_ url: URL) throws -> String {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        let text: String?
        switch url.pathExtension.lowercased() {
        case "pdf": text = PDFDocument(data: data)?.string
        case "rtf": text = try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf],
                                                   documentAttributes: nil).string
        default: text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252)
        }
        guard let clean = text?.trimmingCharacters(in: .whitespacesAndNewlines), !clean.isEmpty else { throw Unreadable() }
        return clean
    }
}
