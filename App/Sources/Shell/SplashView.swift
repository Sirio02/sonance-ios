import CoreText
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

/// The splash host, above everything in `ShellRoot` (ADR 0024 "one memorable moment", ADR 0061 #12). It owns its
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
        let fade: Double = reduceMotion ? MotionToken.reducedCrossFade : MotionToken.SplashLine.exitFade
        withAnimation(.easeOut(duration: fade)) {
            visible = false
        }
    }
}

/// The splash as one line (ADR 0061 #12): a thread falls from the top into the motto, the motto writes itself, the line
/// leaves its full stop, becomes the groove of the mark, then its ring and its dot; meanwhile the thread is pulled away and
/// the wordmark fades in. Cream and terracotta on ink. One clock runs once from 0 to `MotionToken.SplashLine.limit`;
/// `SplashTimeline` says what is drawn at each moment and `SplashGeometry` where. After it nothing runs.
/// Reduce Motion: the finished picture, a short hold, a cross-fade (`reducedCrossFade`).
/// VoiceOver: one element «Sonance» (decorative otherwise); it does not trap the focus (no modal trait) and its
/// activation dismisses it.
struct SplashView: View {
    let reduceMotion: Bool
    let onFinish: @MainActor () -> Void

    /// Seconds from the first frame; SwiftUI runs through the values in between.
    @State private var time: Double = 0
    /// The clock has reached its end: the finished picture is on screen.
    @State private var drawn: Bool = false
    /// The clock's own end is what dismisses the splash; if it is never reported, this much later than expected.
    private static let lateBy: Double = 3.0

    var body: some View {
        GeometryReader { (proxy: GeometryProxy) in
            SplashStage(time: reduceMotion ? MotionToken.SplashLine.limit : time, size: proxy.size)
        }
        .background(Color(BrandColor.ink))
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .onTapGesture { onFinish() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "Sonance"))
        .accessibilityIdentifier("splash")
        .accessibilityAction { onFinish() }
        .task {
            guard !reduceMotion else {
                await finish(after: MotionToken.SplashLine.reducedHold)
                return
            }
            // Started after the first frame, so the line is drawn from its beginning. The end is the clock's own: a busy
            // launch delays the first animated frame, and a timer started here would fade the splash out mid-line.
            withAnimation(.linear(duration: MotionToken.SplashLine.limit), completionCriteria: .logicallyComplete) {
                time = MotionToken.SplashLine.limit
            } completion: {
                drawn = true
            }
            await finish(after: MotionToken.SplashLine.limit + MotionToken.SplashLine.hold + Self.lateBy)
        }
        .task(id: drawn) {
            guard drawn else { return }
            await finish(after: MotionToken.SplashLine.hold)
        }
    }

    /// `onFinish` may be called more than once: the host acts on the first call only.
    private func finish(after seconds: Double) async {
        guard !SplashGate.holds else { return }  // UI-test screenshots: dismissed by a tap only
        try? await Task.sleep(for: .seconds(seconds))
        guard !Task.isCancelled else { return }
        onFinish()
    }
}

/// The picture at one moment. SwiftUI animates `time`, so the body runs at every frame until the clock stops, and never
/// again. Always the same views: a piece that is not drawn yet has an empty path.
private struct SplashStage: View, Animatable {
    var time: Double
    let size: CGSize

    /// `Animatable` is not bound to the main actor, `View` is.
    nonisolated var animatableData: Double {
        get { time }
        set { time = newValue }
    }

    var body: some View {
        let state: SplashState = SplashTimeline.state(at: time)
        let place: SplashPlace = SplashPlace(size: size)
        let cream: Color = Color(BrandColor.cream)
        let terracotta: Color = Color(BrandColor.terracotta)
        ZStack {
            place.thread(state)
                .fill(cream)
            place.motto(state)
                .fill(cream)
                .clipShape(place.wipe(state))
            place.lineOut(state)
                .fill(cream)
            place.groove(state)
                .fill(cream)
            place.ring(state)
                .fill(terracotta)
            place.dot(state)
                .fill(terracotta)
            place.wordmark(state)
                .fill(cream)
                .opacity(state.wordmark)
        }
    }
}

/// The pieces of the splash as paths on a screen of one size.
struct SplashPlace {
    private let scale: CGFloat
    private let offset: CGPoint

    init(size: CGSize) {
        let fit: SplashFit = SplashGeometry.fit(width: Double(size.width), height: Double(size.height))
        scale = CGFloat(fit.scale)
        offset = CGPoint(x: CGFloat(fit.offsetX), y: CGFloat(fit.offsetY))
    }

    // MARK: Lines

    func thread(_ state: SplashState) -> Path {
        Path(handOutline: SplashGeometry.threadOutline(from: state.threadStart, to: state.threadEnd),
             scale: scale, offset: offset)
    }

    func lineOut(_ state: SplashState) -> Path {
        Path(handOutline: SplashGeometry.lineOutOutline(to: state.lineOut), scale: scale, offset: offset)
    }

    // MARK: Mark

    func groove(_ state: SplashState) -> Path {
        guard state.groove < 1 else { return BrandMarkPaths.groove.applying(onMark) }
        return Path(handOutline: BrandMarkGeometry.grooveOutline(to: state.groove), scale: 1).applying(onMark)
    }

    func ring(_ state: SplashState) -> Path {
        guard state.ring < 1 else { return Self.wholeRing.applying(onMark) }
        return Path(handOutline: BrandMarkGeometry.ringOutline(to: state.ring), scale: 1).applying(onMark)
    }

    /// It grows from its centre.
    func dot(_ state: SplashState) -> Path {
        guard state.dotScale > 0 else { return Path() }
        let grown: CGFloat = CGFloat(state.dotScale)
        let center: CGPoint = CGPoint(
            x: CGFloat(BrandMarkGeometry.dotCenter.x), y: CGFloat(BrandMarkGeometry.dotCenter.y))
        let growth: CGAffineTransform = CGAffineTransform(
            a: grown, b: 0, c: 0, d: grown, tx: center.x * (1 - grown), ty: center.y * (1 - grown))
        return Self.wholeDot.applying(growth.concatenating(onMark))
    }

    /// Without the dot, which comes last.
    private static let wholeRing: Path = Path(handOutline: BrandMarkGeometry.ringOutline(), scale: 1)
    private static let wholeDot: Path = Path(handOutline: [BrandMarkGeometry.dot], scale: 1)

    /// From the mark's grid to the screen.
    private var onMark: CGAffineTransform {
        let side: CGFloat = scale * CGFloat(SplashGeometry.markScale)
        return CGAffineTransform(
            a: side, b: 0, c: 0, d: side, tx: offset.x + CGFloat(SplashGeometry.markOrigin.x) * scale,
            ty: offset.y + CGFloat(SplashGeometry.markOrigin.y) * scale)
    }

    // MARK: Type

    func motto(_ state: SplashState) -> Path {
        guard state.motto > 0 else { return Path() }
        return SplashLettering.motto.path.applying(onScreen(lower: 0))
    }

    /// What the wipe shows of the motto.
    func wipe(_ state: SplashState) -> Path {
        let margin: CGFloat = CGFloat(SplashGeometry.mottoMargin)
        let text: CGRect = SplashLettering.motto.bounds
        let polygon: [HandPoint] = SplashGeometry.wipe(
            minX: Double(text.minX - margin), minY: Double(text.minY), width: Double(text.width + 2 * margin),
            height: Double(text.height + margin), progress: state.motto)
        return Path(handOutline: [polygon], scale: scale, offset: offset)
    }

    /// It rises to its place.
    func wordmark(_ state: SplashState) -> Path {
        guard state.wordmark > 0 else { return Path() }
        let lower: Double = SplashGeometry.wordmarkRise * (1 - state.wordmark)
        return SplashLettering.wordmark.path.applying(onScreen(lower: CGFloat(lower)))
    }

    /// From the canvas to the screen, `lower` canvas points further down.
    private func onScreen(lower: CGFloat) -> CGAffineTransform {
        CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: offset.x, ty: offset.y + lower * scale)
    }
}

/// One line of type as outlines on the canvas of the splash: set by Core Text (kerning and ligatures of the font), centred
/// by its typographic width, its baseline exactly where the lines meet it. Built once.
struct SplashLettering {
    let path: Path
    /// The typographic bounds, with whatever ink goes over them.
    let bounds: CGRect

    /// The motto is Sonance's fixed English line (user decision 12-16, ADR 0037 #7).
    static let motto: SplashLettering = SplashLettering(
        "Let it spin.", font: BrandFont.scriptFont(size: CGFloat(SplashGeometry.mottoSize)),
        centerX: CGFloat(SplashGeometry.centerX), baseline: CGFloat(SplashGeometry.mottoBaseline))

    static let wordmark: SplashLettering = SplashLettering(
        "Sonance",
        font: BrandFont.ctFont(
            size: CGFloat(SplashGeometry.wordmarkSize), weight: SplashGeometry.wordmarkWeight,
            opticalSize: CGFloat(SplashGeometry.wordmarkSize)),
        centerX: CGFloat(SplashGeometry.centerX), baseline: CGFloat(SplashGeometry.wordmarkBaseline),
        tracking: CGFloat(SplashGeometry.wordmarkTracking))

    /// `tracking`: added after every glyph. The font must have every letter of `text`: no other face is looked for.
    init(_ text: String, font: CTFont, centerX: CGFloat, baseline: CGFloat, tracking: CGFloat = 0) {
        let string: NSAttributedString = NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(rawValue: kCTFontAttributeName as String): font,
        ])
        let line: CTLine = CTLineCreateWithAttributedString(string as CFAttributedString)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        let measured: Double = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
        let width: CGFloat = CGFloat(measured) + tracking * CGFloat(CTLineGetGlyphCount(line))
        let left: CGFloat = centerX - width / 2

        let outline: CGMutablePath = CGMutablePath()
        var seen: Int = 0
        let runs: [CTRun] = (CTLineGetGlyphRuns(line) as? [CTRun]) ?? []
        for run: CTRun in runs {
            let count: Int = CTRunGetGlyphCount(run)
            guard count > 0 else { continue }
            var glyphs: [CGGlyph] = [CGGlyph](repeating: 0, count: count)
            var positions: [CGPoint] = [CGPoint](repeating: .zero, count: count)
            let all: CFRange = CFRange(location: 0, length: 0)
            CTRunGetGlyphs(run, all, &glyphs)
            CTRunGetPositions(run, all, &positions)
            for index: Int in 0..<count {
                // Glyphs are y-up with their origin on the baseline; the canvas is y-down.
                var transform: CGAffineTransform = CGAffineTransform(
                    a: 1, b: 0, c: 0, d: -1, tx: left + positions[index].x + tracking * CGFloat(seen),
                    ty: baseline - positions[index].y)
                seen += 1
                // Nil for a space.
                if let glyph: CGPath = CTFontCreatePathForGlyph(font, glyphs[index], &transform) {
                    outline.addPath(glyph)
                }
            }
        }
        path = Path(outline)
        let typographic: CGRect = CGRect(x: left, y: baseline - ascent, width: width, height: ascent + descent)
        let ink: CGRect = outline.isEmpty ? .null : outline.boundingBoxOfPath
        bounds = typographic.union(ink)
    }
}
