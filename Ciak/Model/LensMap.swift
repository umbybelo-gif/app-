import CoreGraphics
import Foundation

/// Le lenti fisiche dietro la fotocamera combinata, con l'ingrandimento che la persona vede (0.5×, 1×, 3×…).
struct LensMap: Equatable {
    /// In ordine, dalla più larga alla più lunga.
    let factors: [CGFloat]
    /// Quanto vale 1× nella scala della fotocamera combinata.
    let base: CGFloat

    init(lensCount: Int, switchOvers: [CGFloat], hasUltraWide: Bool) {
        let base = hasUltraWide ? (switchOvers.first ?? 2) : 1
        self.base = base
        factors = ([1] + switchOvers).prefix(max(lensCount, 1)).map { $0 / base }
    }

    /// La lente migliore per un ingrandimento: la più lunga che non lo supera.
    func index(for display: CGFloat) -> Int { factors.lastIndex { $0 <= display + 0.01 } ?? 0 }
}
