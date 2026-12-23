import SwiftUI

/// The words of the player's speed (ADR 0050 #6).
enum PlaybackSpeedText {
    /// "1,25×".
    static func short(_ speed: Double) -> String { return number(speed) + "×" }

    /// "Velocità 1,25", for VoiceOver.
    static func spoken(_ speed: Double) -> String {
        let value: String = number(speed)
        return String(localized: "Velocità \(value)")
    }

    private static func number(_ speed: Double) -> String {
        return speed.formatted(.number.precision(.fractionLength(0...2)))
    }
}

/// "Velocità" in the player's menu. Its own view: a new speed re-renders the menu only.
struct PlayerSpeedPicker: View {
    @Bindable var player: PlayerModel

    var body: some View {
        Picker(selection: $player.speed) {
            ForEach(PlaybackSpeed.choices, id: \.self) { (speed: Double) in
                Text(verbatim: PlaybackSpeedText.short(speed))
                    .accessibilityLabel(Text(verbatim: PlaybackSpeedText.spoken(speed)))
                    .tag(speed)
            }
        } label: {
            Label("Velocità", systemImage: "gauge.with.dots.needle.67percent")
        }
        .pickerStyle(.menu)
        .accessibilityIdentifier("player.menu.speed")
    }
}

/// Beside the title, across from the heart: the speed while it is not 1, and a tap takes it back to 1. At speed 1 an empty
/// place of the same size keeps the title centred.
struct PlayerSpeedBadge: View {
    let player: PlayerModel
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if player.speed != 1 {
            Button {
                player.speed = 1
            } label: {
                Text(verbatim: PlaybackSpeedText.short(player.speed))
                    .font(.system(size: 13, weight: .bold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .foregroundStyle(Color.black)
                    .padding(.horizontal, 3)
                    .frame(width: 44, height: 26)
                    .background(Color.white, in: Capsule())
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: PlaybackSpeedText.spoken(player.speed)))
            .accessibilityHint(Text("Riporta alla velocità normale"))
            .accessibilityIdentifier("player.speed")
        } else if !typeSize.isAccessibilitySize {  // the largest texts need the width more than the centre
            Color.clear
                .frame(width: 44, height: 44)
                .accessibilityHidden(true)
        }
    }
}
