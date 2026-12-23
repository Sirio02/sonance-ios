import UIKit

/// The one place that keeps the screen on: each reason comes and goes by itself, and the screen may lock again only
/// when none is left (the end of the lyrics must not let a backup be cut).
@MainActor
final class KeepAwake {
    enum Reason: Hashable {
        case backup
        case selfTest
        case lyrics
        /// The mood trial (slice 7.5): it stops when the screen locks.
        case mood
    }

    static let shared: KeepAwake = KeepAwake { (on: Bool) in UIApplication.shared.isIdleTimerDisabled = on }

    private var reasons: Set<Reason> = []
    private let apply: @MainActor (Bool) -> Void

    init(apply: @escaping @MainActor (Bool) -> Void) {
        self.apply = apply
    }

    func set(_ on: Bool, for reason: Reason) {
        let before: Bool = !reasons.isEmpty
        if on { reasons.insert(reason) } else { reasons.remove(reason) }
        if before != !reasons.isEmpty { apply(!reasons.isEmpty) }
    }
}
