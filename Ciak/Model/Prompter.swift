import Foundation

struct PrompterSettings: Codable, Hashable {
    enum Mode: String, Codable, CaseIterable, Identifiable {
        case lines, scroll
        var id: String { rawValue }
        var label: String { self == .lines ? "Battuta per battuta" : "Scorrevole" }
    }

    var isOn = true
    var mode = Mode.lines
    var fontSize: Double = 28
    /// 0 è solo testo in filigrana, 1 è fondo pieno.
    var background: Double = 0.45
    var textOpacity: Double = 1
    var wordsPerMinute: Double = 130

    private static let key = "prompter.settings.v1"

    static func load() -> PrompterSettings {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(PrompterSettings.self, from: $0) }
            ?? PrompterSettings()
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Self.key) }
    }
}

enum Script {
    /// Una battuta per riga; le righe vuote servono solo a dare respiro.
    static func lines(_ text: String) -> [String] {
        text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    static func words(_ text: String) -> Int {
        text.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.count
    }

    static func seconds(_ text: String, wordsPerMinute: Double) -> Double {
        Double(words(text)) / max(wordsPerMinute, 1) * 60
    }
}

/// Il tempo dello scorrimento: parte, si ferma e si riprende senza salti.
struct PrompterClock: Equatable {
    private var stored: TimeInterval = 0
    private var startedAt: Date?

    var isRunning: Bool { startedAt != nil }

    func elapsed(at now: Date) -> TimeInterval { stored + (startedAt.map { max(now.timeIntervalSince($0), 0) } ?? 0) }

    mutating func start(at now: Date) { if startedAt == nil { startedAt = now } }

    mutating func pause(at now: Date) {
        stored = elapsed(at: now)
        startedAt = nil
    }

    mutating func seek(to time: TimeInterval, at now: Date) {
        stored = max(time, 0)
        if startedAt != nil { startedAt = now }
    }

    mutating func restart(at now: Date) { stored = 0; startedAt = now }
}
