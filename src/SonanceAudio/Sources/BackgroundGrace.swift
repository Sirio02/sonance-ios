// A few more seconds awake behind a locked screen, while nothing sounds yet. Not a `BGTaskScheduler` task, which ADR 0054
// excludes: nothing is scheduled, the app only asks not to be suspended in the middle of what it is doing.

#if os(iOS)
import UIKit
#endif

/// One `begin()`, then `end()` on every way out: more calls do nothing. On macOS (package tests) it does nothing at all.
@MainActor
final class BackgroundGrace {
    #if os(iOS)
    private var identifier: UIBackgroundTaskIdentifier = .invalid
    #endif

    init() {}

    func begin(_ name: String) {
        #if os(iOS)
        guard identifier == .invalid else { return }
        identifier = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            // The system calls it on the main thread, and the time is over when it returns.
            MainActor.assumeIsolated { self?.end() }
        }
        #endif
    }

    func end() {
        #if os(iOS)
        guard identifier != .invalid else { return }
        let ending: UIBackgroundTaskIdentifier = identifier
        identifier = .invalid
        UIApplication.shared.endBackgroundTask(ending)
        #endif
    }
}
