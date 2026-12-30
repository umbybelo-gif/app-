import AVFoundation
import Foundation

/// Prepara una copia leggera del video montato. L'originale non lascia il telefono.
enum PortalVideo {
    static func preview(of source: URL) async throws -> URL {
        guard FileManager.default.fileExists(atPath: source.path) else {
            throw PortalError.invalid("Il video montato non è più sul telefono. Sceglilo di nuovo.")
        }
        guard let session = AVAssetExportSession(asset: AVURLAsset(url: source),
                                                 presetName: AVAssetExportPreset1280x720) else {
            throw PortalError.invalid("Questo video non si può convertire.")
        }
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("anteprima-\(UUID().uuidString).mp4")
        session.outputURL = destination
        session.outputFileType = .mp4
        session.shouldOptimizeForNetworkUse = true
        // Il portale accetta file fino a 50 MB.
        session.fileLengthLimit = 45_000_000
        await session.export()
        guard session.status == .completed else {
            throw PortalError.invalid("Anteprima non riuscita: \(session.error?.localizedDescription ?? "errore sconosciuto")")
        }
        return destination
    }
}
