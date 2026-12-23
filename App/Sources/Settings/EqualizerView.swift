import SonanceAudio
import SwiftUI

/// Names and number formats of the equalizer, shared by the screen and the Settings row.
enum EQFormat {
    static func name(_ choice: EqualizerModel.Choice) -> LocalizedStringKey {
        switch choice {
        case .preset(let preset):
            switch preset {
            case .flat: return "Piatto"
            case .bassBoost: return "Bassi"
            case .voice: return "Voce"
            case .warmVinyl: return "Vinile caldo"
            case .bright: return "Brillante"
            }
        case .custom:
            return "Personalizzato"
        }
    }

    /// A decibel number in the user's locale, up to one decimal ("3,5"), no sign.
    static func number(_ value: Float) -> String {
        Double(abs(value)).formatted(.number.precision(.fractionLength(0...1)))
    }

    /// "+3,5", "−12", "0": the figure above a band.
    static func signed(_ value: Float) -> String {
        if value > 0 { return "+" + number(value) }
        if value < 0 { return "−" + number(value) }
        return "0"
    }

    /// "−6,5 dB" for the preamp (0 shows as "0 dB").
    static func preamp(_ value: Float) -> String {
        (value < 0 ? "−" : "") + number(value) + " dB"
    }

    /// "31", "125", "1k", "16k".
    static func shortFrequency(_ hertz: Double) -> String {
        if hertz >= 1000 { return "\(Int(hertz / 1000))k" }
        return "\(Int(hertz))"
    }

    /// "1 chilohertz" for VoiceOver.
    static func spokenFrequency(_ hertz: Double) -> LocalizedStringKey {
        switch Int(hertz) {
        case 31: return "31,5 hertz"
        case 63: return "63 hertz"
        case 125: return "125 hertz"
        case 250: return "250 hertz"
        case 500: return "500 hertz"
        case 1000: return "1 chilohertz"
        case 2000: return "2 chilohertz"
        case 4000: return "4 chilohertz"
        case 8000: return "8 chilohertz"
        case 16000: return "16 chilohertz"
        default: return "\(Int(hertz)) hertz"
        }
    }

    /// "più 3 decibel" for VoiceOver.
    static func spokenDecibels(_ value: Float) -> LocalizedStringKey {
        let figure: String = number(value)
        if value > 0 { return "più \(figure) decibel" }
        if value < 0 { return "meno \(figure) decibel" }
        return "0 decibel"
    }
}

/// The equalizer (slice 5.3b, ADR 0040): switch, presets, ten vertical sliders of our own (-12 to +12 dB, 0.5 dB
/// steps), preamp and "Ripristina". Pushed from Settings (`inSheet: false`) or alone in a sheet (`inSheet: true`: it
/// brings its own NavigationStack and a "Fine" button).
struct EqualizerView: View {
    let equalizer: EqualizerModel
    let inSheet: Bool

    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(equalizer: EqualizerModel, inSheet: Bool = false) {
        self.equalizer = equalizer
        self.inSheet = inSheet
    }

    var body: some View {
        if inSheet {
            NavigationStack { screen }
        } else {
            screen
        }
    }

    private var screen: some View {
        ScrollView {
            VStack(spacing: 16) {
                switchCard
                bandsCard
                preampCard
                CardButton(title: "Ripristina equalizzatore") {
                    withAnimation(presetAnimation) { equalizer.reset() }
                }
                .accessibilityIdentifier("eq.reset")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .miniVinylClearance()
        .background(theme.background)
        .navigationTitle("Equalizzatore")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if inSheet {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fine") { dismiss() }
                }
            }
        }
    }

    // MARK: Switch and presets

    private var enabledBinding: Binding<Bool> {
        Binding<Bool>(
            get: { () -> Bool in equalizer.isEnabled },
            set: { (value: Bool) in equalizer.setEnabled(value) })
    }

    private var choiceBinding: Binding<EqualizerModel.Choice> {
        Binding<EqualizerModel.Choice>(
            get: { () -> EqualizerModel.Choice in equalizer.choice },
            set: { (value: EqualizerModel.Choice) in
                withAnimation(presetAnimation) { equalizer.select(value) }
            })
    }

    /// The thumbs glide to a preset's gains; with Reduce Motion they jump.
    private var presetAnimation: Animation? {
        if reduceMotion { return nil }
        return Animation.easeOut(duration: 0.2)
    }

    private var switchCard: some View {
        VStack(spacing: 8) {
            Toggle("Equalizzatore attivo", isOn: enabledBinding)
                .tint(theme.accent)
                .foregroundStyle(theme.textPrimary)
                .frame(minHeight: 44)
                .accessibilityIdentifier("eq.switch")
            Divider().overlay(theme.separator)
            if dynamicTypeSize.isAccessibilitySize { largePresetRow } else { presetRow }
        }
        .cardContainer()
    }

    private var presetRow: some View {
        HStack {
            Text("Preset")
                .foregroundStyle(theme.textPrimary)
            Spacer()
            presetPicker
                .pickerStyle(.menu)
                .tint(theme.accent)
                .disabled(!equalizer.isEnabled)
                .accessibilityIdentifier("eq.preset")
        }
        .frame(minHeight: 44)
    }

    /// Accessibility sizes: the name on its own line, shrunk to fit (the system's menu label broke out of the card).
    private var largePresetRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Preset")
                .foregroundStyle(theme.textPrimary)
                .accessibilityHidden(true)
            Menu {
                presetPicker
            } label: {
                HStack(spacing: 8) {
                    Text(EQFormat.name(equalizer.choice))
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.footnote)
                        .accessibilityHidden(true)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(theme.accent)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .disabled(!equalizer.isEnabled)
            .accessibilityLabel(Text("Preset"))
            .accessibilityValue(Text(EQFormat.name(equalizer.choice)))
            .accessibilityIdentifier("eq.preset")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var presetPicker: some View {
        Picker("Preset", selection: choiceBinding) {
            ForEach(EqualizerModel.allChoices, id: \.self) { (item: EqualizerModel.Choice) in
                Text(EQFormat.name(item)).tag(item)
            }
        }
    }

    // MARK: Bands

    private var bandsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Bande")
                .font(.headline)
                .foregroundStyle(theme.textPrimary)
                .accessibilityAddTraits(.isHeader)
            bands
        }
        .cardContainer()
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var bands: some View {
        if dynamicTypeSize.isAccessibilitySize {
            ScrollView(.horizontal, showsIndicators: true) {
                columns(width: 84)
            }
        } else {
            columns(width: nil)
        }
    }

    private func columns(width: CGFloat?) -> some View {
        let shown: [Float] = equalizer.gains
        let frequencies: [Double] = EQPreset.bandFrequencies
        return HStack(alignment: .top, spacing: 0) {
            ForEach(0..<EqualizerModel.bandCount, id: \.self) { (band: Int) in
                EQBandSlider(
                    index: band,
                    value: shown[band],
                    frequency: frequencies[band],
                    enabled: equalizer.isEnabled,
                    onChange: { (next: Float) in equalizer.setGain(band: band, to: next) },
                    onCommit: { equalizer.commitEdit() })
                    .modifier(BandWidth(width: width))
            }
        }
    }

    // MARK: Preamp

    private var manualBinding: Binding<Bool> {
        Binding<Bool>(
            get: { () -> Bool in !equalizer.isAutomaticPreamp },
            set: { (value: Bool) in equalizer.setManualPreamp(value) })
    }

    private var preampLevel: Binding<Double> {
        Binding<Double>(
            get: { () -> Double in Double(equalizer.preamp) },
            set: { (value: Double) in equalizer.setPreampLevel(Float(value)) })
    }

    private var preampCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Preamplificazione")
                .font(.headline)
                .foregroundStyle(theme.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Picker("Preamplificazione", selection: manualBinding) {
                Text("Automatica").tag(false)
                Text("Manuale").tag(true)
            }
            .pickerStyle(.segmented)
            .disabled(!equalizer.isEnabled)
            .accessibilityIdentifier("eq.preamp")
            HStack {
                Text(equalizer.isAutomaticPreamp ? "Livello automatico" : "Livello")
                    .foregroundStyle(theme.textPrimary)
                Spacer()
                Text(verbatim: EQFormat.preamp(equalizer.preamp))
                    .monospacedDigit()
                    .foregroundStyle(theme.textSecondary)
            }
            if !equalizer.isAutomaticPreamp {
                Slider(
                    value: preampLevel,
                    in: -12.0...0.0,
                    step: Double(EqualizerModel.step),
                    onEditingChanged: { (editing: Bool) in
                        if !editing { equalizer.commitEdit() }
                    })
                    .tint(theme.accent)
                    .frame(minHeight: 44)
                    .disabled(!equalizer.isEnabled)
                    .accessibilityLabel(Text("Preamplificazione"))
                    .accessibilityValue(Text(verbatim: EQFormat.preamp(equalizer.preamp)))
                    .accessibilityIdentifier("eq.preamp.value")
            }
            Text(equalizer.isAutomaticPreamp
                ? "Con il livello automatico il volume scende quanto serve perché il suono non distorca."
                : "Con le bande alzate un livello troppo alto può far distorcere il suono.")
                .font(.footnote)
                .foregroundStyle(theme.textSecondary)
        }
        .cardContainer()
    }
}

/// A fixed column width (accessibility sizes, scrolling sideways) or an equal share of the row.
private struct BandWidth: ViewModifier {
    let width: CGFloat?

    @ViewBuilder func body(content: Content) -> some View {
        if let width {
            content.frame(width: width)
        } else {
            content.frame(maxWidth: .infinity)
        }
    }
}

/// One vertical band slider. Only its thumb takes the finger (an area taller than the drawn circle): the rest of the
/// column scrolls the page, which would otherwise move a band by mistake. The value moves relative to where it was
/// when the finger went down, so a tap changes nothing. For VoiceOver the whole column is one adjustable
/// element, one decibel per swipe.
private struct EQBandSlider: View {
    let index: Int
    let value: Float
    let frequency: Double
    let enabled: Bool
    let onChange: (Float) -> Void
    let onCommit: () -> Void

    @Environment(\.theme) private var theme
    @State private var dragStart: Float?
    /// Back to false when the drag ends and also when the system cancels it (a call, Control Center).
    @GestureState private var dragging: Bool = false
    @State private var haptic: Int = 0

    private static let trackHeight: CGFloat = 200
    private static let thumbSize: CGFloat = 26
    private static let range: Float = 24
    /// Widest touch area: in the sideways-scrolling layout the gaps between the columns stay free to scroll.
    private static let touchWidth: CGFloat = 56
    private static let touchHeight: CGFloat = 64

    private var travel: CGFloat { Self.trackHeight - Self.thumbSize }

    /// Vertical centre of the thumb for the current value (top = +12 dB).
    private var thumbCenter: CGFloat {
        let fraction: CGFloat = CGFloat((value - EqualizerModel.gainRange.lowerBound) / Self.range)
        return Self.thumbSize / 2 + (1 - fraction) * travel
    }

    var body: some View {
        VStack(spacing: 6) {
            Text(verbatim: EQFormat.signed(value))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(theme.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(minHeight: 16)
            track
            Text(verbatim: EQFormat.shortFrequency(frequency))
                .font(.caption2)
                .foregroundStyle(theme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(minHeight: 16)
        }
        .opacity(enabled ? 1 : 0.45)
        .sensoryFeedback(.selection, trigger: haptic)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(EQFormat.spokenFrequency(frequency)))
        .accessibilityValue(Text(EQFormat.spokenDecibels(value)))
        .accessibilityAdjustableAction { (direction: AccessibilityAdjustmentDirection) in
            guard enabled else { return }
            switch direction {
            case .increment: onChange(value + 1)
            case .decrement: onChange(value - 1)
            @unknown default: break
            }
            onCommit()
        }
        .accessibilityIdentifier("eq.band.\(index)")
    }

    private var track: some View {
        let center: CGFloat = thumbCenter
        let middle: CGFloat = Self.trackHeight / 2
        return ZStack(alignment: .top) {
            Capsule()
                .fill(theme.separator)
                .frame(width: 4, height: Self.trackHeight)
            Rectangle()
                .fill(theme.textSecondary)
                .frame(maxWidth: .infinity)
                .frame(height: 1)
                .offset(y: middle - 0.5)
            Capsule()
                .fill(theme.accent)
                .frame(width: 4, height: max(abs(center - middle), 1))
                .offset(y: min(center, middle))
            Circle()
                .fill(theme.accent)
                .overlay(Circle().strokeBorder(theme.background, lineWidth: 2))
                .frame(width: Self.thumbSize, height: Self.thumbSize)
                .frame(maxWidth: .infinity)
                .frame(height: Self.touchHeight)
                .contentShape(Rectangle())
                .gesture(drag, including: enabled ? GestureMask.all : GestureMask.subviews)
                .offset(y: center - Self.touchHeight / 2)
        }
        .frame(height: Self.trackHeight, alignment: .top)
        .frame(maxWidth: Self.touchWidth)
        .onChange(of: dragging) { (_: Bool, isDown: Bool) in
            guard !isDown, dragStart != nil else { return }
            dragStart = nil
            onCommit()
        }
    }

    private var drag: some Gesture {
        // Global: the thumb moves under the finger, and a local translation would move with it.
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .updating($dragging) { (_: DragGesture.Value, down: inout Bool, _: inout Transaction) in down = true }
            .onChanged { (gesture: DragGesture.Value) in
                if dragStart == nil { dragStart = value }
                let start: Float = dragStart ?? value
                let moved: Float = Float(-gesture.translation.height / travel) * Self.range
                let next: Float = EqualizerModel.clampedGain(start + moved)
                if next != value {
                    haptic &+= 1
                    onChange(next)
                }
            }
    }
}
