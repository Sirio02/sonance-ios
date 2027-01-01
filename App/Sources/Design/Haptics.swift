import UIKit

/// Every haptic of the app, by meaning (docs/DESIGN.md "Haptics"). The hand on the disc has none: the sound is the
/// feedback.
@MainActor
enum Haptics {
    private static let light: UIImpactFeedbackGenerator = UIImpactFeedbackGenerator(style: .light)
    private static let soft: UIImpactFeedbackGenerator = UIImpactFeedbackGenerator(style: .soft)
    private static let selection: UISelectionFeedbackGenerator = UISelectionFeedbackGenerator()

    /// The player opens.
    static func openPlayer() { light.impactOccurred() }

    /// A like is given or taken back.
    static func like() { soft.impactOccurred() }

    /// A sign of the sound goes on or off in the player.
    static func switched() { soft.impactOccurred() }

    /// A value or a choice changes under the finger. Kept ready for the next one: ticks come in a row.
    static func tick() {
        selection.selectionChanged()
        selection.prepare()
    }
}
