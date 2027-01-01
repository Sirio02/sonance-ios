import SonanceCore
import SwiftUI

// The sound in the player (slice 10.6f, ADR 0068): equalizer, crossfade, even volume and "Analogico" as four signs behind
// one door at the right end of the top bar. They are rarely moved, so they stay in: a tap on the door lets them out in its
// place, a touch anywhere else or a few seconds let them back in.

enum PlayerSound {
    /// The name of the player's own coordinate space.
    static let space: String = "player.sound.space"

    /// Seconds without a touch before the signs go back in. A UI test may ask for another wait.
    static var stay: Double {
        let asked: Double = UserDefaults.standard.double(forKey: "player.soundStay")
        return asked.isFinite && asked > 0 ? asked : 6
    }

    static func motion(reduced: Bool) -> Animation {
        reduced
            ? .easeInOut(duration: MotionToken.reducedCrossFade)
            : .spring(duration: MotionToken.standard.duration, bounce: MotionToken.standard.bounce)
    }
}

/// Where the four signs are, in the player's space: the layer that closes them leaves that place to the touch.
struct SoundSignsFrameKey: PreferenceKey {
    static let defaultValue: CGRect = .zero

    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next: CGRect = nextValue()
        if !next.isEmpty { value = next }
    }
}

/// The right end of the player's top bar: "Suono", lit as the other pills of the player while one of the four is on, and in its
/// place the four signs once it is tapped. Each sign goes on and
/// off at a tap, as the heart does. They go back in by themselves after a while without a touch (not under VoiceOver, which
/// has "Chiudi" among the actions of each sign).
struct PlayerSoundCorner: View {
    let player: PlayerModel
    let lab: VinylLab
    let discModel: DiscModel
    @Binding var isOpen: Bool
    @AppStorage(SoundSection.crossfadeKey) private var crossfade: Double = 0
    @AppStorage(LoudnessCoordinator.key) private var evenVolume: Bool = false
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    /// Taps on a sign since the door opened: each one starts the wait again.
    @State private var touches: Int = 0
    /// The signs are out and take the touch. Not at once: the nearest stands where the door was, and a second tap on the door
    /// must not switch it.
    @State private var isReady: Bool = false

    /// What the wait depends on.
    private struct Wait: Equatable {
        let isOpen: Bool
        let touches: Int
    }

    /// The signs side by side, and the step between two of them as they come out of the door.
    private static let target: CGFloat = 44
    private static let step: Double = 0.035
    /// Seconds from the tap on the door to signs that take the touch.
    private static let settle: Double = 0.3

    /// A measurement runs (the 60 s test, the self-test): a stray finger must not change the sound that is measured.
    private var isHeld: Bool { lab.isTestRunning || player.isSelfTesting }

    /// The door opens as the title band answers a tap: not with a hand on the disc, nor right after it lifted (SPEC 19 #1).
    /// Out, the signs put a layer over the disc: a stray touch here would cost the next stroke.
    private func doorCounts() -> Bool {
        return !isHeld && !discModel.isHandNear
    }

    var body: some View {
        ZStack(alignment: .trailing) {
            signs
            if !isOpen {
                door
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.6)))
            }
        }
        .task(id: Wait(isOpen: isOpen, touches: touches)) {
            guard isOpen else { return }
            if !isReady {
                try? await Task.sleep(for: .seconds(Self.settle))
                guard !Task.isCancelled else { return }
                isReady = true
            }
            guard !voiceOver else { return }
            try? await Task.sleep(for: .seconds(PlayerSound.stay))
            guard !Task.isCancelled else { return }
            set(false)
        }
        .onChange(of: isOpen) { isReady = false }
    }

    private func set(_ open: Bool) {
        withAnimation(PlayerSound.motion(reduced: reduceMotion)) { isOpen = open }
    }

    /// The names of what is on, in the order of the signs.
    private var namesOn: [String] {
        var names: [String] = []
        if player.equalizer.isEnabled { names.append(String(localized: "Equalizzatore")) }
        if crossfade > 0 { names.append(String(localized: "Dissolvenza")) }
        if evenVolume { names.append(String(localized: "Volume uniforme")) }
        if player.analog.isEnabled { names.append(String(localized: "Analogico")) }
        return names
    }

    private var door: some View {
        let names: [String] = namesOn
        let isLit: Bool = !names.isEmpty
        let list: String = names.joined(separator: ", ")
        let value: String = isLit ? String(localized: "attivo: \(list)") : String(localized: "spento")
        return Button {
            guard doorCounts() else { return }
            set(true)
        } label: {
            GlyphView(.sound, size: 24)
                .foregroundStyle(isLit ? theme.onAccent : theme.accent)
                .frame(width: Self.target, height: Self.target)
                .background(isLit ? theme.accent : Color.clear, in: HandCircle(variant: 1, points: Self.target))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Suono"))
        .accessibilityValue(Text(verbatim: value))
        .accessibilityIdentifier("player.sound")
    }

    /// In the tree only while they are out: nothing of them is left for VoiceOver (or a UI test) behind the door. Hiding
    /// them from accessibility was not enough (run 53080880970).
    private var signs: some View {
        HStack(spacing: 0) {
            if isOpen {
                sign(.equalizer, "Equalizzatore", isOn: player.equalizer.isEnabled, id: "equalizer", place: 3) {
                    player.equalizer.setEnabled(!player.equalizer.isEnabled)
                }
                sign(.crossfade, "Dissolvenza", isOn: crossfade > 0, id: "crossfade", place: 2) {
                    crossfade = SoundSection.toggledCrossfade()
                    player.applyCrossfade()
                }
                sign(.evenVolume, "Volume uniforme", isOn: evenVolume, id: "evenVolume", place: 1) {
                    evenVolume.toggle()
                    player.applyEvenVolume()
                }
                sign(.analog, "Analogico", isOn: player.analog.isEnabled, id: "analog", place: 0) {
                    player.analog.setEnabled(!player.analog.isEnabled)
                }
            }
        }
        .background {
            GeometryReader { (proxy: GeometryProxy) in
                Color.clear
                    .preference(key: SoundSignsFrameKey.self, value: proxy.frame(in: .named(PlayerSound.space)))
            }
        }
        .allowsHitTesting(isReady)
    }

    /// How a sign comes out of the door and goes back in: the nearest comes out first and goes in last.
    private func passage(_ place: Int) -> AnyTransition {
        guard !reduceMotion else { return .opacity }
        let move: AnyTransition = AnyTransition.opacity
            .combined(with: .scale(scale: 0.6))
            .combined(with: .offset(x: 8 + Self.target * 0.5 * CGFloat(place)))
        let motion: Animation = PlayerSound.motion(reduced: false)
        return .asymmetric(
            insertion: move.animation(motion.delay(Self.step * Double(place))),
            removal: move.animation(motion.delay(Self.step * Double(3 - place))))
    }

    /// `place`: how many signs stand between this one and the door.
    private func sign(
        _ glyph: Glyph, _ label: LocalizedStringKey, isOn: Bool, id: String, place: Int, toggle: @escaping () -> Void
    ) -> some View {
        Button {
            guard !isHeld else { return }
            Haptics.switched()
            toggle()
            touches += 1
        } label: {
            SoundSignMark(glyph: glyph, isOn: isOn, size: 22)
                .frame(width: Self.target, height: Self.target)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
        .accessibilityValue(isOn ? Text("attivo") : Text("spento"))
        .accessibilityAction(named: Text("Chiudi")) { set(false) }
        .accessibilityIdentifier("player.sound.\(id)")
        .transition(passage(place))
    }
}

/// Over the whole player while the signs are out, their own place left free: a touch lets them back in and goes no further,
/// neither to the disc nor to a button. Not under VoiceOver: there the signs stay out, and a double tap on the disc or on the
/// output pill is a touch that must arrive.
struct PlayerSoundScrim: View {
    let isOpen: Bool
    let hole: CGRect
    let close: @MainActor () -> Void
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    var body: some View {
        if isOpen && !voiceOver {
            Color.clear
                .contentShape(ScrimShape(hole: hole), eoFill: true)
                .gesture(DragGesture(minimumDistance: 0).onChanged { (_: DragGesture.Value) in close() })
                .accessibilityHidden(true)
        }
    }

    private struct ScrimShape: Shape {
        let hole: CGRect

        func path(in rect: CGRect) -> Path {
            var path: Path = Path(rect)
            path.addRect(hole)
            return path
        }
    }
}

/// One sign of the sound (docs/DESIGN.md "Motion"). Off: the line, faint. On: the same line with a firmer hand in the
/// record's colour, which grows with `emphasis` while one ring leaves it, as for the heart. Taken back: it just fades.
/// Reduce Motion: a cross-fade both ways.
struct SoundSignMark: View {
    let glyph: Glyph
    let isOn: Bool
    let size: CGFloat
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Times it went on while on screen: each one draws its own ring.
    @State private var rings: Int = 0

    var body: some View {
        ZStack {
            GlyphShape(glyph: glyph)
                .fill(Color.white.opacity(0.5))
                .opacity(isOn ? 0 : 1)
            GlyphShape(glyph: glyph, isFirm: true)
                .fill(theme.accent)
                .scaleEffect(isOn || reduceMotion ? 1 : 0.6)
                .animation(growth, value: isOn)
                .opacity(isOn ? 1 : 0)
        }
        .frame(width: size, height: size)
        .animation(fade, value: isOn)
        .background {
            if rings > 0 {
                PenRing(color: theme.accent, side: size * 1.3)
                    .id(rings)
            }
        }
        .onChange(of: isOn) { (_: Bool, nowOn: Bool) in
            if nowOn && !reduceMotion { rings += 1 }
        }
        .accessibilityHidden(true)
    }

    private var growth: Animation {
        guard isOn else { return .easeOut(duration: MotionToken.quick) }
        return .spring(duration: MotionToken.emphasis.duration, bounce: MotionToken.emphasis.bounce)
    }

    private var fade: Animation {
        reduceMotion ? .easeInOut(duration: MotionToken.reducedCrossFade) : .easeOut(duration: MotionToken.quick)
    }
}

/// An icon of the player in the colour of the record on the disc (ADR 0068 #7). Its own view: the screen does not read the
/// theme.
struct PlayerAccentGlyph: View {
    let glyph: Glyph
    let size: CGFloat
    @Environment(\.theme) private var theme

    var body: some View {
        GlyphView(glyph, size: size)
            .foregroundStyle(theme.accent)
    }
}
