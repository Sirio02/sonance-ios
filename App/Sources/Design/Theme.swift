import Observation
import SonanceCore
import SwiftUI
import UIKit

// Design tokens -> SwiftUI / UIKit (ADR 0061, docs/DESIGN.md). Colours are defined in OKLCH in SonanceCore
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

/// The app's one theme: Notte with the accent of the record on the disc (ADR 0061 #6). Views read `colors`.
@MainActor
@Observable
final class ThemeStore {
    static let shared = ThemeStore()
    /// The last record, so the app has its accent from the first frame after a launch. Also in the backups.
    static let pressingKey = "theme.pressing"

    /// The colours views draw with.
    private(set) var colors: ThemeColors

    /// The record on the disc. Unobserved: only `colors` changes are published.
    @ObservationIgnored private var record: RecordPress?

    private init() {
        let saved: RecordPress? = Self.decode(UserDefaults.standard.array(forKey: Self.pressingKey) as? [Double])
        record = saved
        colors = ThemeColors(Self.palette(for: saved))
    }

    /// The record on the disc changed; nil = nothing on it (Notte, accent at rest). Saved for the next launch.
    func setRecord(_ press: RecordPress?) {
        guard press != record else { return }
        record = press
        if let press: RecordPress = press {
            UserDefaults.standard.set(Self.encode(press), forKey: Self.pressingKey)
        } else {
            UserDefaults.standard.removeObject(forKey: Self.pressingKey)
        }
        let next: ThemeColors = ThemeColors(Self.palette(for: press))
        guard next != colors else { return }
        withAnimation(.easeInOut(duration: MotionToken.colour)) { colors = next }
    }

    nonisolated private static func palette(for press: RecordPress?) -> ThemePalette {
        guard let press: RecordPress = press else { return Themes.notte }
        return Themes.record(accent: press.accent)
    }

    // MARK: The saved form

    /// [2, kind (0 colour, 1 latte, 2 black), body l c h, accent l c h, light (0 or 1)].
    nonisolated static func encode(_ press: RecordPress) -> [Double] {
        let kind: Double
        switch press.kind {
        case .colour: kind = 0
        case .latte: kind = 1
        case .black: kind = 2
        }
        return [
            2, kind, press.body.l, press.body.c, press.body.h, press.accent.l, press.accent.c, press.accent.h,
            press.isLight ? 1 : 0,
        ]
    }

    /// Also reads the format of build 66, still in old backups: [0] = classic black, or [1, dominant l c h, accents...]
    /// (the record is pressed again from the dominant colour). Nil for anything else.
    nonisolated static func decode(_ values: [Double]?) -> RecordPress? {
        guard let values: [Double] = values, let format: Double = values.first else { return nil }
        if format == 0 { return HousePress.press(cover: nil) }
        if format == 1 {
            guard values.count >= 4, (values.count - 4) % 3 == 0, let dominant: OKLCH = color(values, at: 1) else {
                return nil
            }
            return HousePress.press(cover: dominant)
        }
        guard format == 2, values.count == 9, let body: OKLCH = color(values, at: 2),
              let accent: OKLCH = color(values, at: 5)
        else { return nil }
        let kind: RecordPress.Kind
        if values[1] == 0 {
            kind = .colour
        } else if values[1] == 1 {
            kind = .latte
        } else if values[1] == 2 {
            kind = .black
        } else {
            return nil
        }
        return RecordPress(kind: kind, body: body, accent: accent, isLight: values[8] == 1)
    }

    /// The colour in three places of the list; nil when they cannot be one.
    nonisolated private static func color(_ values: [Double], at index: Int) -> OKLCH? {
        let l: Double = values[index]
        let c: Double = values[index + 1]
        let h: Double = values[index + 2]
        guard l >= 0, l <= 1, c >= 0, c <= 1, h.isFinite else { return nil }
        return OKLCH(l: l, c: c, h: h)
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

private struct SecondaryTextStyle: ViewModifier {
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View { content.foregroundStyle(theme.textSecondary) }
}

extension View {
    /// Secondary text on a themed page. Not the system's `.secondary`: its contrast is not
    /// checked against the theme's background (slice 5.4).
    func secondaryText() -> some View { modifier(SecondaryTextStyle()) }
}
