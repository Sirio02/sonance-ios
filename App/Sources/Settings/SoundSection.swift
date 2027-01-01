import SonanceCore
import SwiftUI

/// The content of Ascolti → Suono (slice 5.3b, ADR 0040): the crossfade length, the even volume, the way into the
/// equalizer and "Analogico" (ADR 0067), each with its own note. The crossfade is stored under `crossfadeKey` (seconds,
/// 0 = off); the player reads it when it creates the engine and when it changes.
struct SoundSection: View {
    static let crossfadeKey: String = "sound.crossfadeSeconds"

    static let maximumCrossfade: Double = 12

    /// The stored length, seconds (0 = off), within range.
    static func storedCrossfade(_ defaults: UserDefaults = .standard) -> Double {
        let value: Double = defaults.double(forKey: crossfadeKey)
        return value.isFinite ? min(max(value, 0), maximumCrossfade).rounded() : 0
    }

    /// The length the player's sign goes back to (ADR 0068). A memory, not a setting: not in the backups.
    static let lastCrossfadeKey: String = "sound.crossfadeLast"
    static let firstCrossfade: Double = 4

    /// What a tap on the player's sign stores: nothing, or the length used last (4 s the first time). Going off, the
    /// length is remembered.
    static func toggledCrossfade(_ defaults: UserDefaults = .standard) -> Double {
        let now: Double = storedCrossfade(defaults)
        if now > 0 {
            rememberCrossfade(now, defaults)
            return 0
        }
        let last: Double = defaults.double(forKey: lastCrossfadeKey)
        return last.isFinite && last >= 1 ? min(last.rounded(), maximumCrossfade) : firstCrossfade
    }

    /// A length the slider stood on, before a move and after it: never the steps it only crossed on its way to "Spenta".
    static func rememberCrossfade(_ seconds: Double, _ defaults: UserDefaults = .standard) {
        guard seconds.isFinite, seconds >= 1 else { return }
        defaults.set(min(seconds.rounded(), maximumCrossfade), forKey: lastCrossfadeKey)
    }

    let equalizer: EqualizerModel
    let analog: AnalogModel
    /// The length changed: the engine must know.
    let onCrossfadeChange: () -> Void
    /// The even volume went on or off: the track on the disc changes its volume.
    let onEvenVolumeChange: () -> Void
    @AppStorage(SoundSection.crossfadeKey) private var crossfade: Double = 0
    @AppStorage(LoudnessCoordinator.key) private var evenVolume: Bool = false
    @Environment(\.theme) private var theme
    /// A finger is on the slider: its own path remembers the length.
    @State private var isDragging: Bool = false

    init(
        equalizer: EqualizerModel, analog: AnalogModel, onCrossfadeChange: @escaping () -> Void = {},
        onEvenVolumeChange: @escaping () -> Void = {}
    ) {
        self.equalizer = equalizer
        self.analog = analog
        self.onCrossfadeChange = onCrossfadeChange
        self.onEvenVolumeChange = onEvenVolumeChange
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
                Slider(value: $crossfade, in: 0.0...12.0, step: 1.0, onEditingChanged: { (editing: Bool) in
                    isDragging = editing
                    SoundSection.rememberCrossfade(crossfade)
                })
                    .tint(theme.accent)
                    .frame(minHeight: 44)
                    .accessibilityLabel(Text("Dissolvenza"))
                    .accessibilityValue(valueSpoken)
                    .accessibilityIdentifier("sound.crossfade")
            }
        } footer: {
            Text("Vale a ogni cambio automatico di brano, anche in un album. Un cambio a mano non sfuma.")
                .secondaryText()
        }
        .onChange(of: crossfade) { (before: Double, after: Double) in
            // VoiceOver's increment and decrement move the value without an editing: a step from or to a length keeps it.
            if !isDragging {
                SoundSection.rememberCrossfade(before)
                SoundSection.rememberCrossfade(after)
            }
            onCrossfadeChange()
        }
        Section {
            Toggle("Volume uniforme", isOn: $evenVolume)
                .tint(theme.accent)
                .accessibilityIdentifier("sound.evenVolume")
            if evenVolume { EvenVolumeStatus() }
        } footer: {
            Text("Tutti i brani suonano allo stesso volume. Sonance li misura un po' alla volta, mentre l'app è aperta.")
                .secondaryText()
        }
        .onChange(of: evenVolume) { onEvenVolumeChange() }
        Section {
            NavigationLink {
                EqualizerView(equalizer: equalizer)
            } label: {
                DisclosureRow {
                    HStack {
                        Text("Equalizzatore")
                        Spacer()
                        stateText
                            .foregroundStyle(theme.textSecondary)
                    }
                }
            }
            .houseDisclosure()
            .accessibilityIdentifier("sound.equalizer")
        }
        Section {
            Toggle("Analogico", isOn: analogBinding)
                .tint(theme.accent)
                .accessibilityIdentifier("sound.analog")
        } footer: {
            Text("La musica suona come da un giradischi: timbro caldo, fruscio e qualche scoppiettio. Non sta acceso insieme all'equalizzatore: accendere uno spegne l'altro.")
                .secondaryText()
        }
    }

    private var analogBinding: Binding<Bool> {
        Binding<Bool>(
            get: { () -> Bool in analog.isEnabled }, set: { (on: Bool) in analog.setEnabled(on) })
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

/// How many tracks are still to be measured. Its own view: the count changes while the measuring goes on.
private struct EvenVolumeStatus: View {
    private let coordinator: LoudnessCoordinator = LoudnessCoordinator.shared

    var body: some View {
        // Nil until the first count, a moment after the switch.
        if let pending: Int = coordinator.pending {
            Group {
                if pending == 0 {
                    Text("Tutti i brani sono misurati.")
                } else if pending == 1 {
                    Text("Ancora un brano da misurare.")
                } else {
                    Text("\(pending) brani ancora da misurare.")
                }
            }
            .font(.footnote)
            .secondaryText()
            .accessibilityIdentifier("sound.evenVolume.status")
        }
    }
}
