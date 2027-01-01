import SonanceCore
import SwiftUI
import UIKit

// Our icons where the app used a symbol (docs/DESIGN.md "Icons"): beside a text, as the icon of a `Label` or of a button,
// and as an image for what the system draws from one (menus, swipe actions, the buttons of a bar).

/// An icon beside a text: it grows with the text style and stands on the line as a symbol does.
struct TextGlyph: View {
    private let glyph: Glyph
    private let isFirm: Bool
    @ScaledMetric private var side: CGFloat

    init(_ glyph: Glyph, size: CGFloat = 22, relativeTo style: Font.TextStyle = .body, isFirm: Bool = false) {
        self.glyph = glyph
        self.isFirm = isFirm
        _side = ScaledMetric(wrappedValue: size, relativeTo: style)
    }

    var body: some View {
        // Where the line of the text cuts the glyph's box: its middle falls on the middle of the capital letters.
        GlyphView(glyph, size: side, isFirm: isFirm)
            .alignmentGuide(.firstTextBaseline) { (d: ViewDimensions) -> CGFloat in d.height * 0.77 }
            .alignmentGuide(.lastTextBaseline) { (d: ViewDimensions) -> CGFloat in d.height * 0.77 }
    }
}

extension Label where Title == Text, Icon == TextGlyph {
    /// What `Label(_:systemImage:)` is for a symbol. `isFirm`: beside a semibold text.
    @MainActor
    init(
        _ title: LocalizedStringKey, glyph: Glyph, size: CGFloat = 22, relativeTo style: Font.TextStyle = .body,
        isFirm: Bool = false
    ) {
        self.init(
            title: { Text(title) },
            icon: { TextGlyph(glyph, size: size, relativeTo: style, isFirm: isFirm) })
    }
}

extension Label where Title == Text, Icon == Image {
    /// For the items of a menu and for a swipe action: the system takes only a text and an image. `isDestructive`: for a
    /// menu only, a swipe action is white on red.
    @MainActor
    init(_ title: LocalizedStringKey, menuGlyph glyph: Glyph, isDestructive: Bool = false) {
        let image: Image = GlyphImages.menu(glyph, isDestructive: isDestructive)
        self.init(title: { Text(title) }, icon: { image })
    }

    /// For a button of a navigation bar, which shows the image and reads the title.
    @MainActor
    init(_ title: LocalizedStringKey, barGlyph glyph: Glyph) {
        let image: Image = GlyphImages.bar(glyph)
        self.init(title: { Text(title) }, icon: { image })
    }
}

extension Button where Label == SwiftUI.Label<Text, TextGlyph> {
    /// What `Button(_:systemImage:role:action:)` is for a symbol, on a page.
    @MainActor
    init(
        _ title: LocalizedStringKey, glyph: Glyph, role: ButtonRole? = nil, action: @escaping @MainActor () -> Void
    ) {
        self.init(role: role, action: action) {
            SwiftUI.Label(title, glyph: glyph)
        }
    }
}

extension Button where Label == SwiftUI.Label<Text, Image> {
    /// The same, for an item of a menu.
    @MainActor
    init(
        _ title: LocalizedStringKey, menuGlyph: Glyph, role: ButtonRole? = nil, action: @escaping @MainActor () -> Void
    ) {
        self.init(role: role, action: action) {
            SwiftUI.Label(title, menuGlyph: menuGlyph, isDestructive: role == ButtonRole.destructive)
        }
    }
}

/// Our icons as template images, which take the colour of the control like a symbol. Each is drawn once for its size.
@MainActor
enum GlyphImages {
    private struct Key: Hashable {
        let glyph: Glyph
        let side: Int
        let isDestructive: Bool
    }

    private static var known: [Key: UIImage] = [:]
    /// A menu grows with the text, but its images are drawn at their own size: past this one they push the words away.
    private static let largestMenuSide: CGFloat = 40

    /// The red of a destructive item's text, on the app's one dark theme.
    private static let destructiveRed: UIColor = UIColor.systemRed.resolvedColor(
        with: UITraitCollection(userInterfaceStyle: .dark))

    /// For a menu, at the size of its text. A template takes the accent there, whatever the role of the item: a destructive
    /// one is drawn in its red.
    static func menu(_ glyph: Glyph, isDestructive: Bool = false) -> Image {
        let side: CGFloat = min(UIFontMetrics(forTextStyle: .body).scaledValue(for: 22), largestMenuSide)
        if isDestructive {
            return Image(uiImage: drawn(glyph, side: side, isDestructive: true)).renderingMode(.original)
        }
        return Image(uiImage: template(glyph, side: side)).renderingMode(.template)
    }

    /// For a button of a navigation bar, which keeps its size at every text size.
    static func bar(_ glyph: Glyph) -> Image {
        return Image(uiImage: template(glyph, side: 24)).renderingMode(.template)
    }

    static func template(_ glyph: Glyph, side: CGFloat) -> UIImage {
        return drawn(glyph, side: side, isDestructive: false)
    }

    private static func drawn(_ glyph: Glyph, side: CGFloat, isDestructive: Bool) -> UIImage {
        let key: Key = Key(glyph: glyph, side: Int(side.rounded()), isDestructive: isDestructive)
        if let image: UIImage = known[key] { return image }
        let size: CGSize = CGSize(width: CGFloat(key.side), height: CGFloat(key.side))
        let outline: CGPath = GlyphShape(glyph: glyph).path(in: CGRect(origin: .zero, size: size)).cgPath
        let color: UIColor = isDestructive ? destructiveRed : UIColor.black
        let picture: UIImage = UIGraphicsImageRenderer(size: size).image { (renderer: UIGraphicsImageRendererContext) in
            renderer.cgContext.addPath(outline)
            renderer.cgContext.setFillColor(color.cgColor)
            renderer.cgContext.fillPath(using: .winding)
        }
        let image: UIImage = picture.withRenderingMode(isDestructive ? .alwaysOriginal : .alwaysTemplate)
        known[key] = image
        return image
    }
}

/// A page, or a part of one, with nothing in it: the system's layout with our icon.
struct EmptyNotice: View {
    private let title: LocalizedStringKey
    private let glyph: Glyph
    private let detail: LocalizedStringKey?
    @Environment(\.theme) private var theme

    init(_ title: LocalizedStringKey, glyph: Glyph, detail: LocalizedStringKey? = nil) {
        self.title = title
        self.glyph = glyph
        self.detail = detail
    }

    var body: some View {
        ContentUnavailableView {
            Label {
                Text(title)
                    .foregroundStyle(theme.textPrimary)
            } icon: {
                TextGlyph(glyph, size: 56, relativeTo: .largeTitle)
                    .foregroundStyle(theme.textSecondary)
            }
        } description: {
            if let detail: LocalizedStringKey = detail {
                Text(detail)
                    .foregroundStyle(theme.textSecondary)
            }
        }
    }
}

/// The words of a row that opens a page, with our chevron at the end: put `houseDisclosure()` on its link, which hides
/// the one of the list.
struct DisclosureRow<Content: View>: View {
    private let content: Content
    @Environment(\.theme) private var theme

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        HStack(spacing: 8) {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
            GlyphView(.chevronForward, size: 16)
                .foregroundStyle(theme.textSecondary)
        }
    }
}

extension View {
    /// On a link whose label is a `DisclosureRow`.
    func houseDisclosure() -> some View {
        navigationLinkIndicatorVisibility(.hidden)
    }
}
