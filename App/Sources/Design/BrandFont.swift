import CoreText
import Foundation
import SwiftUI
import UIKit

/// Fraunces, the brand serif (ADR 0026, OFL, bundled with `UIAppFonts`). The file's default instance is
/// "9pt Black" (wght 900, WONK 1, opsz 9: docs/API_NOTES.md), so every use sets all four axes: weight per
/// role, SOFT 100, WONK 0, optical size = point size.
enum BrandFont {
    static let family = "Fraunces"
    static let fileName = "Fraunces-Variable.ttf"

    /// Typographic roles of docs/DESIGN.md that use Fraunces.
    enum Role {
        case screenTitle, playerTitle, sectionHeader

        var size: CGFloat {
            switch self {
            case .screenTitle: 34
            case .playerTitle: 26
            case .sectionHeader: 22
            }
        }

        var weight: Double { 500 }

        var textStyle: Font.TextStyle {
            switch self {
            case .screenTitle: .largeTitle
            case .playerTitle: .title2
            case .sectionHeader: .title3
            }
        }
    }

    /// Axis tags (4CC as integers).
    private static let opsz = 0x6F70_737A
    private static let wght = 0x7767_6874
    private static let soft = 0x534F_4654
    private static let wonk = 0x574F_4E4B

    /// `opticalSize` = the size the text is SEEN at, in points (it may differ from `size`, e.g. text drawn
    /// into a texture in pixels).
    static func variations(size: CGFloat, weight: Double, opticalSize: CGFloat? = nil) -> [NSNumber: NSNumber] {
        [
            NSNumber(value: opsz): NSNumber(value: Double(min(max(opticalSize ?? size, 9), 144))),
            NSNumber(value: wght): NSNumber(value: weight),
            NSNumber(value: soft): NSNumber(value: 100),
            NSNumber(value: wonk): NSNumber(value: 0),
        ]
    }

    /// UIKit / SwiftUI: the registered family with explicit axes; the system serif if the font is missing.
    @MainActor
    static func uiFont(size: CGFloat, weight: Double) -> UIFont {
        let descriptor = UIFontDescriptor(fontAttributes: [
            .family: family,
            UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String): variations(
                size: size, weight: weight),
        ])
        let font = UIFont(descriptor: descriptor, size: size)
        if font.familyName == family { return font }
        let serif = UIFont.systemFont(ofSize: size).fontDescriptor.withDesign(.serif)
        return serif.map { UIFont(descriptor: $0, size: size) } ?? font
    }

    /// Navigation bar titles in Fraunces (large 34 / 500, inline 17 / 600), scaled with Dynamic Type at
    /// launch. Colours stay the system's label colour (matches the theme's light / dark scheme).
    @MainActor
    static func applyNavigationBarTitles() {
        let appearance = UINavigationBar.appearance()
        // Built at the scaled size, so the optical size follows Dynamic Type too.
        let large = UIFontMetrics(forTextStyle: .largeTitle).scaledValue(for: 34)
        let inline = UIFontMetrics(forTextStyle: .headline).scaledValue(for: 17)
        appearance.largeTitleTextAttributes = [.font: uiFont(size: large, weight: 500)]
        appearance.titleTextAttributes = [.font: uiFont(size: inline, weight: 600)]
    }

    /// The font file as a descriptor, read once from the bundle (no registration needed): Core Text can use
    /// it from any thread. `nonisolated(unsafe)`: a `CTFontDescriptor` is immutable after creation; written
    /// once by the lazy static initializer, which Swift runs exactly once.
    nonisolated(unsafe) private static let fileDescriptor: CTFontDescriptor? = {
        guard let url = Bundle.main.url(forResource: fileName, withExtension: nil),
              let data = try? Data(contentsOf: url)
        else { return nil }
        return CTFontManagerCreateFontDescriptorFromData(data as CFData)
    }()

    /// Core Text font for off-main drawing (the disc label): `size` in the context's units, `opticalSize`
    /// in points as seen on screen. Falls back to the system font (sans) if the file is missing.
    nonisolated static func ctFont(size: CGFloat, weight: Double, opticalSize: CGFloat) -> CTFont {
        if let base = fileDescriptor {
            let attributes = [
                kCTFontVariationAttribute as String: variations(size: size, weight: weight, opticalSize: opticalSize),
            ]
            let descriptor = CTFontDescriptorCreateCopyWithAttributes(base, attributes as CFDictionary)
            return CTFontCreateWithFontDescriptor(descriptor, size, nil)
        }
        return CTFontCreateUIFontForLanguage(.system, size, nil) ?? CTFontCreateWithName("Georgia" as CFString, size, nil)
    }
}

/// Fraunces at a role's size, scaled with Dynamic Type relative to the role's text style.
private struct BrandFontModifier: ViewModifier {
    let role: BrandFont.Role
    @ScaledMetric private var size: CGFloat

    init(role: BrandFont.Role) {
        self.role = role
        _size = ScaledMetric(wrappedValue: role.size, relativeTo: role.textStyle)
    }

    func body(content: Content) -> some View {
        content.font(Font(BrandFont.uiFont(size: size, weight: role.weight)))
    }
}

extension View {
    /// Brand serif for a title role (docs/DESIGN.md "Typography").
    func brandFont(_ role: BrandFont.Role) -> some View {
        modifier(BrandFontModifier(role: role))
    }
}
