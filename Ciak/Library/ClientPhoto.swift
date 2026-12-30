import SwiftUI
import UIKit

/// Foto del cliente, o la sua iniziale sul suo colore.
struct ClientPhoto: View {
    let client: Client
    let width: CGFloat
    let height: CGFloat
    /// Foto appena scelta e non ancora salvata.
    var preview: Data?

    private var image: UIImage? {
        if let preview { return UIImage(data: preview) }
        return client.photoFile.flatMap(ClientPhotos.load)
    }

    var body: some View {
        ZStack {
            Color.project(client.colorIndex)
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
                    .frame(width: width, height: height)
            } else {
                Text(String(client.name.prefix(1)).uppercased())
                    .displayFont(height * 0.5).foregroundStyle(Ink.onTape)
            }
        }
        .frame(width: width, height: height)
        .clipped()
        .accessibilityHidden(true)
    }
}

enum ClientPhotos {
    private static let cache = NSCache<NSString, UIImage>()

    static func load(_ name: String) -> UIImage? {
        if let image = cache.object(forKey: name as NSString) { return image }
        guard let image = UIImage(contentsOfFile: LibraryStore.photoURL(name).path) else { return nil }
        cache.setObject(image, forKey: name as NSString)
        return image
    }

    /// Una foto dell'iPhone pesa diversi MB: qui basta un'immagine piccola.
    static func resized(_ data: Data, longSide: CGFloat = 900) -> Data? {
        guard let image = UIImage(data: data), image.size.width > 0, image.size.height > 0 else { return nil }
        let scale = min(1, longSide / max(image.size.width, image.size.height))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format)
            .jpegData(withCompressionQuality: 0.85) { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
    }
}
