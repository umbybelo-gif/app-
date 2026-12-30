import Foundation

/// Ciò che si sta scrivendo in un modulo, tenuto da parte finché non si salva o si annulla.
/// Serve quando iOS chiude l'app in sottofondo: con l'app viva il modulo resta già aperto.
enum FormDrafts {
    private static var directory: URL { LibraryStore.documents.appendingPathComponent(".drafts", isDirectory: true) }
    private static func url(_ key: String) -> URL { directory.appendingPathComponent(key + ".json") }

    static func save<T: Encodable>(_ value: T, _ key: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: url(key), options: [.atomic, .completeFileProtectionUnlessOpen])
    }

    static func load<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
        (try? Data(contentsOf: url(key))).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    static func clear(_ key: String) { try? FileManager.default.removeItem(at: url(key)) }

    static let client = "client"
    static func script(_ target: RecordingTarget) -> String { "script-\(target.sketchID.uuidString)" }
}
