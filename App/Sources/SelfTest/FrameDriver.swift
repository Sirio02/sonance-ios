import QuartzCore
import UIKit

/// Runs a closure once per display frame for a while (the self-test's finger and scrolling, slice 5.4).
@MainActor
final class FrameDriver: NSObject {
    private var link: CADisplayLink?
    private var body: ((_ elapsed: Double, _ now: Double) -> Void)?
    private var continuation: CheckedContinuation<Void, Never>?
    private var startedAt: Double?
    private var duration: Double = 0

    /// Calls `body` every frame (elapsed seconds from 0 to `seconds`, host time) and returns at the end, or at `stop`.
    func run(seconds: Double, _ body: @escaping (_ elapsed: Double, _ now: Double) -> Void) async {
        stop()
        duration = seconds
        startedAt = nil
        self.body = body
        let created = CADisplayLink(target: self, selector: #selector(step(_:)))
        link = created
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            self.continuation = continuation
            created.add(to: .main, forMode: .common)
        }
    }

    /// Ends the running drive at once (idempotent).
    func stop() {
        link?.invalidate()
        link = nil
        body = nil
        let waiting: CheckedContinuation<Void, Never>? = continuation
        continuation = nil
        waiting?.resume()
    }

    @objc private func step(_ link: CADisplayLink) {
        let now: Double = CACurrentMediaTime()
        let start: Double = startedAt ?? now
        startedAt = start
        let elapsed: Double = min(now - start, duration)
        body?(elapsed, now)
        if elapsed >= duration { stop() }
    }
}
