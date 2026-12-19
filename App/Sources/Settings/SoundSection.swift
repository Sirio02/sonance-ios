import SwiftUI

/// "Suono" (slice 5.3b, ADR 0040): the crossfade length and the way into the equalizer. The crossfade is stored under
/// `crossfadeKey` (seconds, 0 = off); the player reads it when it creates the engine and when it changes.
struct SoundSection: View {
    static let crossfadeKey: String = "sound.crossfadeSeconds"

    static let maximumCrossfade: Double = 12

    /// The stored length, seconds (0 = off), within range.
    static func storedCrossfade(_ defaults: UserDefaults = .standard) -> Double {
        let value: Double = defaults.double(forKey: crossfadeKey)
        return value.isFinite ? min(max(value, 0), maximumCrossfade).rounded() : 0
    }

    let equalizer: EqualizerModel
    /// The length changed: the engine must know.
    let onCrossfadeChange: () -> Void
    @AppStorage(SoundSection.crossfadeKey) private var crossfade: Double = 0
    @Environment(\.theme) private var theme

    init(equalizer: EqualizerModel, onCrossfadeChange: @escaping () -> Void = {}) {
        self.equalizer = equalizer
        self.onCrossfadeChange = onCrossfadeChange
    }

    private var seconds: Int { Int(min(max(crossfade, 0), 12).rounded()) }

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Dissolvenza")
                    Spacer()
                    if seconds == 0 {
                        Text("Spenta")
                            .foregroundStyle(theme.textSecondary)
                    } else {
                        Text("\(seconds) s")
                            .monospacedDigit()
                            .foregroundStyle(theme.textSecondary)
                    }
                }
                Slider(value: $crossfade, in: 0.0...12.0, step: 1.0)
                    .tint(theme.accent)
                    .frame(minHeight: 44)
                    .accessibilityLabel(Text("Dissolvenza"))
                    .accessibilityValue(valueSpoken)
                    .accessibilityIdentifier("sound.crossfade")
            }
            NavigationLink {
                EqualizerView(equalizer: equalizer)
            } label: {
                HStack {
                    Text("Equalizzatore")
                    Spacer()
                    stateText
                        .foregroundStyle(theme.textSecondary)
                }
            }
            .accessibilityIdentifier("sound.equalizer")
        } header: {
            Text("Suono")
                .secondaryText()
        } footer: {
            Text("Vale a ogni cambio automatico di brano, anche in un album. Un cambio a mano non sfuma.")
                .secondaryText()
        }
        .onChange(of: crossfade) { onCrossfadeChange() }
    }

    private var valueSpoken: Text {
        if seconds == 0 { return Text("Spenta") }
        return Text("\(seconds) secondi")
    }

    @ViewBuilder private var stateText: some View {
        if equalizer.isEnabled {
            Text(EQFormat.name(equalizer.choice))
        } else {
            Text("Spento")
        }
    }
}
