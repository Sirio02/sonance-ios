import SonanceCore
import SwiftUI

/// Whether the splash still has to run in this process: cold launch only (a return from the background keeps the
/// process and never shows it again), never with `-skipSplash YES` (UI tests).
@MainActor
enum SplashGate {
    /// Launch-argument key (`UserDefaults` argument domain) that skips the splash.
    static let skipKey = "skipSplash"
    /// Launch-argument key that keeps the splash on its last frame until a tap (UI-test screenshots: XCUITest waits
    /// for the app to be idle, longer than the splash lasts).
    static let holdKey = "holdSplash"

    static var holds: Bool { UserDefaults.standard.bool(forKey: holdKey) }
    private(set) static var finished = false

    static var shouldShow: Bool {
        !finished && !UserDefaults.standard.bool(forKey: skipKey)
    }

    static func markFinished() {
        finished = true
    }
}

/// The splash host, above everything in `ShellRoot` (ADR 0024 "one memorable moment", ADR 0025 #3). It owns its
/// visibility, so the root's body never depends on it. The shell is built underneath at once: the splash never
/// delays the first frame of the Home or the library load, and a tap anywhere dismisses it.
struct SplashHost: View {
    @State private var visible: Bool = SplashGate.shouldShow
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if visible {
                SplashView(reduceMotion: reduceMotion) { finish() }
                    .transition(.opacity)
            }
        }
    }

    private func finish() {
        guard visible else { return }
        SplashGate.markFinished()
        let fade: Double = reduceMotion ? MotionToken.reducedCrossFade : SplashView.exitFade
        withAnimation(.easeOut(duration: fade)) {
            visible = false
        }
    }
}

/// The Risonanza mark of `assets/brand/splash-*.svg` (terracotta label, spindle hole, five rings whose stroke and
/// opacity fall outward), the wordmark «Sonance» and the fixed English motto «Let it spin.». The rings
/// propagate ONCE out of the label (staggered `MotionToken.Splash.ringStagger`), then the wordmark settles
/// (`wordmarkFade`); the splash fades out so that it ends at `MotionToken.Splash.total` (1.8 s). Transforms and
/// opacity only. Reduce Motion: the static mark, a short hold, a cross-fade (`reducedCrossFade`).
/// Light / dark as the SVGs: cream on ink, or espresso on cream, following the theme (Crema = light).
/// VoiceOver: one element «Sonance» (decorative otherwise); it does not trap the focus (no modal trait) and its
/// activation dismisses it.
struct SplashView: View {
    let reduceMotion: Bool
    let onFinish: @MainActor () -> Void

    /// The theme's light / dark scheme, set synchronously at the root (`ThemeRoot`): right from the first frame.
    @Environment(\.theme) private var theme
    @State private var started = false

    /// Fade-out at the end (part of the total), seconds.
    static let exitFade: Double = 0.3
    /// Each ring's travel from the label to its place, seconds.
    private static let ringDuration: Double = 0.75
    private static let firstRingDelay: Double = 0.15
    private static let wordmarkDelay: Double = 0.55
    /// With Reduce Motion: the static mark for this long, then the cross-fade.
    private static let reducedHold: Double = 1.0

    /// The mark's side on screen, points (the SVG's 180 of 390).
    private static let markSide: CGFloat = 180
    /// SVG units (viewBox 1024) to points.
    private static let unit: CGFloat = markSide / 1_024
    private static let labelRadius: CGFloat = 118
    private static let holeRadius: CGFloat = 17

    private struct Ring {
        let radius: CGFloat
        let width: CGFloat
        let opacity: Double
    }

    /// As in `splash-*.svg` (and the app icon): radius, stroke, opacity in SVG units.
    private static let rings: [Ring] = [
        Ring(radius: 178, width: 26, opacity: 1),
        Ring(radius: 240, width: 22, opacity: 0.78),
        Ring(radius: 311, width: 18, opacity: 0.58),
        Ring(radius: 390, width: 14, opacity: 0.4),
        Ring(radius: 474, width: 10, opacity: 0.24),
    ]

    var body: some View {
        let dark: Bool = theme.palette.isDark
        let ink: Color = dark ? Color(BrandColor.cream) : Color(BrandColor.espresso)
        let paper: Color = dark ? Color(BrandColor.ink) : Color(BrandColor.cream)
        let shown: Bool = started || reduceMotion
        VStack(spacing: 0) {
            mark(ink: ink, paper: paper, shown: shown)
            wordmark(shown: shown)
                .foregroundStyle(ink)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(paper)
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .onTapGesture { onFinish() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "Sonance"))
        .accessibilityIdentifier("splash")
        .accessibilityAction { onFinish() }
        .task {
            // Set after the first frame, so the rings animate from the label.
            if !reduceMotion { started = true }
            guard !SplashGate.holds else { return }  // UI-test screenshots: dismissed by a tap only
            let hold: Double = reduceMotion ? Self.reducedHold : MotionToken.Splash.total - Self.exitFade
            try? await Task.sleep(for: .seconds(hold))
            guard !Task.isCancelled else { return }
            onFinish()
        }
    }

    private func mark(ink: Color, paper: Color, shown: Bool) -> some View {
        ZStack {
            ForEach(0..<Self.rings.count, id: \.self) { (index: Int) in
                ringView(Self.rings[index], index: index, ink: ink, shown: shown)
            }
            Circle()
                .fill(Color(BrandColor.terracotta))
                .frame(width: 2 * Self.labelRadius * Self.unit, height: 2 * Self.labelRadius * Self.unit)
            Circle()
                .fill(paper)
                .frame(width: 2 * Self.holeRadius * Self.unit, height: 2 * Self.holeRadius * Self.unit)
        }
        .frame(width: Self.markSide, height: Self.markSide)
    }

    /// A ring starts on the label's edge, invisible, and grows to its place and opacity.
    private func ringView(_ spec: Ring, index: Int, ink: Color, shown: Bool) -> some View {
        let delay: Double = Self.firstRingDelay + Double(index) * MotionToken.Splash.ringStagger
        let animation: Animation? = reduceMotion
            ? nil
            : Animation.easeOut(duration: Self.ringDuration).delay(delay)
        return Circle()
            .stroke(ink, lineWidth: spec.width * Self.unit)
            .frame(width: 2 * spec.radius * Self.unit, height: 2 * spec.radius * Self.unit)
            .scaleEffect(shown ? 1 : Self.labelRadius / spec.radius)
            .opacity(shown ? spec.opacity : 0)
            .animation(animation, value: shown)
    }

    private func wordmark(shown: Bool) -> some View {
        let animation: Animation? = reduceMotion
            ? nil
            : Animation.easeOut(duration: MotionToken.Splash.wordmarkFade).delay(Self.wordmarkDelay)
        return VStack(spacing: 4) {
            Text(verbatim: "Sonance")
                .font(Font(BrandFont.uiFont(size: 54, weight: 500)))
            // The motto is Sonance's fixed English line in every language (user decision 12-16, ADR 0037 #7).
            Text(verbatim: "Let it spin.")
                .font(Font(BrandFont.uiFont(size: 20, weight: 400)))
                .opacity(0.72)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.5)
        .padding(.top, 22)
        .opacity(shown ? 1 : 0)
        .offset(y: shown ? 0 : 8)
        .animation(animation, value: shown)
    }
}
