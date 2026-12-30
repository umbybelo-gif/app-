import Foundation

/// I testi che accompagnano il materiale. Non contengono mai pagamenti, contatti o note del cliente.
enum DeliveryText {
    static func takeName(_ clip: Clip, sketch: Sketch) -> String {
        let ext = (clip.fileName as NSString).pathExtension
        let number = String(format: "%02d", clip.take)
        return "\(sketch.title.fileSafe)_Ciak-\(number)\(clip.isSelect ? "_BUONA" : "").\(ext.isEmpty ? "mov" : ext)"
    }

    static func dayName(_ project: Project) -> String {
        "\(Formatters.folderDay.string(from: project.shootDate)) \(project.name)".fileSafe
    }

    static func instructions(client: Client?, project: Project, sketch: Sketch, clips: [Clip]) -> String {
        var lines = ["CLIP: \(sketch.title)",
                     "CLIENTE: \(client?.name ?? "—")",
                     "GIORNATA: \(project.name), \(Formatters.day.string(from: project.shootDate))",
                     ""]
        if !sketch.notes.isEmpty { lines += ["ISTRUZIONI", sketch.notes, ""] }
        if !sketch.script.isEmpty { lines += ["COPIONE", sketch.script, ""] }
        lines.append("RIPRESE")
        for clip in clips.sorted(by: { $0.take < $1.take }) {
            var line = "- \(takeName(clip, sketch: sketch)) · \(clip.durationLabel) · \(clip.technicalSummary)"
            if clip.isSelect { line += " · BUONA" }
            if !clip.note.isEmpty { line += "\n  \(clip.note)" }
            lines.append(line)
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Messaggio semplice, da incollare o condividere ovunque.
    static func plain(client: Client?, project: Project, sketch: Sketch) -> String {
        """
        🎬 Materiale pronto per il montaggio
        Cliente: \(client?.name ?? "—")
        Giornata: \(project.name), \(Formatters.day.string(from: project.shootDate))
        Clip: \(sketch.title)
        \(sketch.driveLink ?? "")
        """
    }

    static func telegram(client: Client?, project: Project, sketch: Sketch) -> String {
        let e = TelegramClient.escape
        var text = """
        🎬 <b>Materiale pronto per il montaggio</b>
        Cliente: \(e(client?.name ?? "—"))
        Giornata: \(e(project.name)), \(e(Formatters.day.string(from: project.shootDate)))
        Clip: <b>\(e(sketch.title))</b>
        """
        let body = sketch.notes.isEmpty ? sketch.script : sketch.notes
        if !body.isEmpty {
            // Telegram accetta 4096 caratteri: il copione intero è comunque su Drive.
            let short = String(body.prefix(1500))
            text += "\n\n\(e(short))\(short.count < body.count ? "…" : "")"
        }
        if let link = sketch.driveLink { text += "\n\n<a href=\"\(e(link))\">Apri la cartella su Drive</a>" }
        return text
    }
}
