import Foundation

struct TelegramError: LocalizedError {
    var message: String
    var errorDescription: String? { "Telegram: \(message)" }
}

struct TelegramChat: Decodable, Identifiable, Hashable {
    var id: Int64
    var title: String?
    var username: String?
    var first_name: String?

    var label: String { title ?? first_name ?? username.map { "@\($0)" } ?? String(id) }
}

private struct TelegramReply<T: Decodable>: Decodable {
    var ok: Bool
    var result: T?
    var description: String?
}

/// Avviso di materiale pronto. I video non passano da qui: i bot caricano al massimo 50 MB.
struct TelegramClient {
    var token: String
    var base = URL(string: "https://api.telegram.org")!
    var session: URLSession = .shared

    func sendMessage(_ html: String, to chatID: String) async throws {
        struct Sent: Decodable { var message_id: Int }
        let _: Sent = try await call("sendMessage", ["chat_id": chatID, "text": html, "parse_mode": "HTML"])
    }

    /// Le chat da cui il bot ha ricevuto un messaggio di recente.
    func recentChats() async throws -> [TelegramChat] {
        struct Message: Decodable { var chat: TelegramChat }
        struct Update: Decodable { var message: Message?; var channel_post: Message?; var my_chat_member: Message? }
        let updates: [Update] = try await call("getUpdates", [:])
        var seen = Set<Int64>()
        return updates.reversed()
            .compactMap { ($0.message ?? $0.channel_post ?? $0.my_chat_member)?.chat }
            .filter { seen.insert($0.id).inserted }
    }

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private func call<T: Decodable>(_ method: String, _ body: [String: Any]) async throws -> T {
        var request = URLRequest(url: base.appendingPathComponent("bot\(token)/\(method)"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let data: Data
        do {
            (data, _) = try await session.data(for: request)
        } catch let error as URLError {
            // L'errore di sistema può contenere l'indirizzo, e l'indirizzo contiene il token.
            throw TelegramError(message: "connessione non riuscita (\(error.code.rawValue))")
        }
        guard let reply = try? JSONDecoder().decode(TelegramReply<T>.self, from: data) else {
            throw TelegramError(message: "risposta inattesa")
        }
        guard reply.ok, let result = reply.result else {
            throw TelegramError(message: reply.description ?? "richiesta rifiutata")
        }
        return result
    }
}
