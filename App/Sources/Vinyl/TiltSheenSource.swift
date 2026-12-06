import CoreMotion
import QuartzCore
import SonanceCore
import UIKit

/// Device attitude for the tilt sheen (I-08, ADR 0024): Core Motion device motion at ~30 Hz, filtered by
/// `TiltSheenFilter` (Core). Runs only while a client wants it AND the app is active AND Reduce Motion is off
/// AND the setting is on; otherwise the sensors are stopped and the pose is `.rest`.
///
/// Clients read `pose` in their own display-link frame (no extra callbacks). The full player is the only
/// client: mini-vinyl and lock-screen artwork stay static.
@MainActor
final class TiltSheenSource {
    static let shared = TiltSheenSource()
    /// `UserDefaults` key of the Laboratori switch (default on).
    static let enabledKey = "disc.tiltSheen"

    /// Newest pose (`.rest` while stopped).
    private(set) var pose = SheenPose.rest
    /// Samples received since launch and the time the sensors have run (Diagnostics: sensor cost).
    private(set) var samples = 0
    private(set) var activeSeconds = 0.0

    private let manager = CMMotionManager()
    private var filter = TiltSheenFilter()
    private var clients: Set<ObjectIdentifier> = []
    private var appActive = UIApplication.shared.applicationState == .active
    private var running = false
    private var startedAt = 0.0
    private var lastTimestamp: Double?
    private var observers: [NSObjectProtocol] = []

    /// Sample interval: 30 Hz (ADR 0024).
    static let interval = 1.0 / 30

    private init() {
        let center = NotificationCenter.default
        let names: [Notification.Name] = [
            UIApplication.didBecomeActiveNotification, UIApplication.willResignActiveNotification,
            UIAccessibility.reduceMotionStatusDidChangeNotification, UserDefaults.didChangeNotification,
        ]
        for name in names {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let becameActive = note.name == UIApplication.didBecomeActiveNotification
                let resigned = note.name == UIApplication.willResignActiveNotification
                MainActor.assumeIsolated {
                    if becameActive { self?.appActive = true }
                    if resigned { self?.appActive = false }
                    self?.update()
                }
            })
        }
    }

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }

    /// `owner` wants (or no longer wants) the sheen to follow the device.
    func setWanted(_ wanted: Bool, by owner: AnyObject) {
        let key = ObjectIdentifier(owner)
        if wanted { clients.insert(key) } else { clients.remove(key) }
        update()
    }

    private func update() {
        let shouldRun = !clients.isEmpty && appActive && !UIAccessibility.isReduceMotionEnabled
            && Self.isEnabled && manager.isDeviceMotionAvailable
        guard shouldRun != running else { return }
        running = shouldRun
        if shouldRun {
            filter.reset()
            lastTimestamp = nil
            startedAt = CACurrentMediaTime()
            manager.deviceMotionUpdateInterval = Self.interval
            manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
                guard let motion else { return }
                let g = motion.gravity
                let timestamp = motion.timestamp
                MainActor.assumeIsolated {
                    self?.receive(x: g.x, y: g.y, z: g.z, timestamp: timestamp)
                }
            }
            DiagLog.log("tiltSheen start")
        } else {
            manager.stopDeviceMotionUpdates()
            activeSeconds += CACurrentMediaTime() - startedAt
            filter.reset()
            pose = .rest
            DiagLog.log("tiltSheen stop samples=\(samples) activeSeconds=\(Int(activeSeconds))")
        }
    }

    private func receive(x: Double, y: Double, z: Double, timestamp: Double) {
        guard running else { return }
        let dt = lastTimestamp.map { timestamp - $0 } ?? 0
        lastTimestamp = timestamp
        samples += 1
        pose = filter.update(gravityX: x, gravityY: y, gravityZ: z, dt: dt)
    }

    /// One line for the Diagnostics report: counts only.
    var summary: String {
        let seconds = activeSeconds + (running ? CACurrentMediaTime() - startedAt : 0)
        let rate = seconds > 0 ? Double(samples) / seconds : 0
        return "luce radente \(Self.isEnabled ? "on" : "off")\(running ? " (attiva)" : "")"
            + " · campioni \(samples) · \(Int(seconds)) s · \(Int(rate.rounded())) Hz"
    }
}
