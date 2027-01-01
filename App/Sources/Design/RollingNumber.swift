import SonanceCore
import SwiftUI

/// Numbers roll, they do not jump (docs/DESIGN.md "Motion"); with Reduce Motion they change at once.
private struct RollingNumber: ViewModifier {
    let value: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let transition: ContentTransition = reduceMotion ? ContentTransition.identity : ContentTransition.numericText()
        let animation: Animation? = reduceMotion
            ? nil : Animation.spring(duration: MotionToken.standard.duration, bounce: MotionToken.standard.bounce)
        content
            .contentTransition(transition)
            .animation(animation, value: value)
    }
}

extension View {
    /// On a text with a number in it. `value`: the text itself, or whatever changes with it.
    func rollsNumber(_ value: String) -> some View {
        modifier(RollingNumber(value: value))
    }
}
