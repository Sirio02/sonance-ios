import SonanceCore
import SwiftUI
import Synchronization

/// The outlines of our icons on their 24 pt grid, each built the first time it is drawn: `Shape.path(in:)` runs on any
/// thread, so the table has a lock.
enum GlyphPaths {
    private struct Key: Hashable, Sendable {
        let glyph: Glyph
        let isFirm: Bool
    }

    static let box: CGSize = CGSize(width: CGFloat(GlyphLibrary.grid), height: CGFloat(GlyphLibrary.grid))
    static let heartFill: Path = Path(handOutline: [GlyphLibrary.heartFill], scale: 1)
    private static let known: Mutex<[Key: Path]> = Mutex<[Key: Path]>([:])

    /// `isFirm`: the same drawing with a firmer hand, for the active tab and beside a semibold text.
    static func path(_ glyph: Glyph, isFirm: Bool) -> Path {
        let key: Key = Key(glyph: glyph, isFirm: isFirm)
        let found: Path? = known.withLock { (table: inout [Key: Path]) -> Path? in table[key] }
        if let found: Path = found { return found }
        let extra: Double = isFirm ? GlyphLibrary.activeExtraWidth : 0
        let made: Path = Path(handOutline: GlyphLibrary.outline(glyph, extraWidth: extra), scale: 1)
        known.withLock { (table: inout [Key: Path]) -> Void in table[key] = made }
        return made
    }
}

/// One of our icons, fitted in the rectangle. Fill it, never stroke it.
struct GlyphShape: Shape {
    let glyph: Glyph
    var isFirm: Bool = false

    func path(in rect: CGRect) -> Path {
        GlyphPaths.path(glyph, isFirm: isFirm).applying(HandFit(box: GlyphPaths.box, in: rect).transform)
    }
}

/// The inside of the heart, on the same grid as `GlyphShape(glyph: .heart)`: lay one over the other.
struct HeartFillShape: Shape {
    func path(in rect: CGRect) -> Path {
        GlyphPaths.heartFill.applying(HandFit(box: GlyphPaths.box, in: rect).transform)
    }
}

/// An icon in the current foreground style. Hidden from VoiceOver: the control that hosts it carries the label.
struct GlyphView: View {
    private let glyph: Glyph
    private let size: CGFloat
    private let isFirm: Bool

    init(_ glyph: Glyph, size: CGFloat = 24, isFirm: Bool = false) {
        self.glyph = glyph
        self.size = size
        self.isFirm = isFirm
    }

    var body: some View {
        GlyphShape(glyph: glyph, isFirm: isFirm)
            .fill(.foreground)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// A plain button with one icon and a target of at least 44 x 44 pt.
struct GlyphButton: View {
    private let glyph: Glyph
    private let label: LocalizedStringKey
    private let size: CGFloat
    private let action: () -> Void

    init(_ glyph: Glyph, label: LocalizedStringKey, size: CGFloat = 24, action: @escaping () -> Void) {
        self.glyph = glyph
        self.label = label
        self.size = size
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            GlyphView(glyph, size: size)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
    }
}
