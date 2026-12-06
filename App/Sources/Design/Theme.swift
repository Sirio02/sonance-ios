import Observation
import SonanceCore
import SwiftUI
import UIKit

// Design tokens -> SwiftUI / UIKit (ADR 0026, docs/DESIGN.md). Colours are defined in OKLCH in SonanceCore
// (contrast tested on Linux); this file only converts them.

extension Color {
    /// The sRGB colour of an OKLCH token (gamut-mapped in Core).
    init(_ token: OKLCH) {
        let c = token.srgb
        self.init(.sRGB, red: c.red, green: c.green, blue: c.blue, opacity: 1)
    }
}

extension UIColor {
    convenience init(_ token: OKLCH) {
        let c = token.srgb
        self.init(red: CGFloat(c.red), green: CGFloat(c.green), blue: CGFloat(c.blue), alpha: 1)
    }
}

extension CGColor {
    static func token(_ token: OKLCH, alpha: CGFloat = 1) -> CGColor {
        let c = token.srgb
        return CGColor(srgbRed: CGFloat(c.red), green: CGFloat(c.green), blue: CGFloat(c.blue), alpha: alpha)
    }
}

/// SwiftUI colours of one theme palette.
struct ThemeColors: Equatable {
    let palette: ThemePalette
    let background: Color
    let surface: Color
    let textPrimary: Color
    let textSecondary: Color
    let accent: Color
    let onAccent: Color
    let separator: Color

    init(_ palette: ThemePalette) {
        self.palette = palette
        background = Color(palette.background)
        surface = Color(palette.surface)
        textPrimary = Color(palette.textPrimary)
        textSecondary = Color(palette.textSecondary)
        accent = Color(palette.accent)
        onAccent = Color(palette.onAccent)
        separator = Color(palette.separator)
    }

    static func == (lhs: ThemeColors, rhs: ThemeColors) -> Bool { lhs.palette == rhs.palette }

    var colorScheme: ColorScheme { palette.isDark ? .dark : .light }
}

extension ThemeName {
    /// Display name (UI string; the English localization comes with the string catalog).
    var title: LocalizedStringKey {
        switch self {
        case .notte: "Notte"
        case .crema: "Crema"
        case .aura: "Aura"
        case .carbone: "Carbone"
        }
    }
}

/// The chosen theme and, for Aura, the pressing of the disc. One per app; views read `colors`.
@MainActor
@Observable
final class ThemeStore {
    static let shared = ThemeStore()
    static let key = "theme"

    var name: ThemeName {
        didSet {
            guard name != oldValue else { return }
            UserDefaults.standard.set(name.rawValue, forKey: Self.key)
            refresh()
        }
    }

    /// The colours views draw with.
    private(set) var colors: ThemeColors

    /// Pressing of the disc (Aura reads it). Unobserved: only `colors` changes are published.
    @ObservationIgnored private var pressing: PressingPalette?

    private init() {
        let stored = UserDefaults.standard.string(forKey: Self.key).flatMap(ThemeName.init(rawValue:))
        let initial = stored ?? .notte
        name = initial
        colors = ThemeColors(Themes.palette(initial, pressing: nil))
    }

    /// The disc's pressing changed (new texture applied). Re-tints Aura only.
    func setPressing(_ palette: PressingPalette) {
        guard palette != pressing else { return }
        pressing = palette
        if name == .aura { refresh() }
    }

    private func refresh() {
        let next = ThemeColors(Themes.palette(name, pressing: pressing))
        if next != colors { colors = next }
    }
}

private struct ThemeColorsKey: EnvironmentKey {
    static let defaultValue = ThemeColors(Themes.notte)
}

extension EnvironmentValues {
    /// The current theme's colours (set once at the root).
    var theme: ThemeColors {
        get { self[ThemeColorsKey.self] }
        set { self[ThemeColorsKey.self] = newValue }
    }
}

/// Applies the theme at the root: colours in the environment, tint, light / dark scheme.
struct ThemeRoot: ViewModifier {
    let store: ThemeStore

    func body(content: Content) -> some View {
        let colors = store.colors
        content
            .environment(\.theme, colors)
            .tint(colors.accent)
            .preferredColorScheme(colors.colorScheme)
    }
}
