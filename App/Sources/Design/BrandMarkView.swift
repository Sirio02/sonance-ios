import SonanceCore
import SwiftUI

/// The outlines of the mark "Solco e anello" (ADR 0061 #2) on its 1024 grid, built once.
enum BrandMarkPaths {
    static let groove: Path = Path(handOutline: BrandMarkGeometry.grooveOutline(), scale: 1)
    /// The ring and its dot: one colour, one path.
    static let ring: Path = Path(handOutline: BrandMarkGeometry.ringOutline() + [BrandMarkGeometry.dot], scale: 1)
}

/// The mark, `size` points wide (at least 24). Decorative: the name beside it is what VoiceOver reads.
struct BrandMarkView: View {
    private let size: CGFloat
    private let groove: Color?
    private let ring: Color?
    @Environment(\.theme) private var theme

    /// Groove: the theme's primary text (cream) by default; ring and dot: terracotta.
    init(size: CGFloat, groove: Color? = nil, ring: Color? = nil) {
        self.size = size
        self.groove = groove
        self.ring = ring
    }

    var body: some View {
        let scale: CGFloat = size / CGFloat(BrandMarkGeometry.grid)
        let transform: CGAffineTransform = CGAffineTransform(scaleX: scale, y: scale)
        ZStack {
            BrandMarkPaths.groove.applying(transform)
                .fill(groove ?? theme.textPrimary)
            BrandMarkPaths.ring.applying(transform)
                .fill(ring ?? Color(BrandColor.terracotta))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
