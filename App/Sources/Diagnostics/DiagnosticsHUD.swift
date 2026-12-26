import Observation
import QuartzCore
import SwiftUI

/// SPEC 16.1 HUD: frame time and dropped frames, memory, audio IO buffer and output latency, render-callback
/// counters. Mounted only while `DiagnosticsCenter.hudEnabled` is on; the display link runs only while shown.
/// Gesture-to-audio latency stays in the vinyl lab report (it needs the player's touch pipeline).
struct DiagnosticsHUDHost: View {
    let player: PlayerModel
    private let diagnostics = DiagnosticsCenter.shared

    var body: some View {
        if diagnostics.hudEnabled {
            DiagnosticsHUD(player: player)
                .allowsHitTesting(false)
        }
    }
}

private struct DiagnosticsHUD: View {
    let player: PlayerModel
    @State private var model = HUDModel()

    var body: some View {
        Text(model.text)
            .font(.caption2.monospaced())
            .foregroundStyle(.white)
            .padding(6)
            .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 6))
            .padding(.top, 4)
            .accessibilityLabel("HUD diagnostica")
            .accessibilityValue(model.text)
            .onAppear { model.start(player: player) }
            .onDisappear { model.stop() }
    }
}

@MainActor
@Observable
private final class HUDModel {
    private(set) var text = "HUD…"
    @ObservationIgnored private var sampler: FrameSampler?

    func start(player: PlayerModel) {
        guard sampler == nil else { return }
        let sampler = FrameSampler()
        sampler.onWindow = { [weak self, weak player] window in
            guard let self, let player else { return }
            self.text = Self.compose(window, player: player)
        }
        sampler.start()
        self.sampler = sampler
    }

    func stop() {
        sampler?.stop()
        sampler = nil
    }

    private static func compose(_ window: FrameSampler.Window, player: PlayerModel) -> String {
        let route = player.engine?.routeInfo  // not the session: it may keep the screen waiting during a play over another app
        let memory = DiagnosticsCenter.physFootprint().map { "\($0 / 1_048_576) MB" } ?? "?"
        return [
            String(format: "FPS %.0f · persi %d · max %.1f ms", window.fps, window.dropped, window.maxFrameMs),
            String(format: "MEM %@ · IO %.2f ms · outLat %.1f ms", memory,
                   (route?.ioBufferDuration ?? 0) * 1000, (route?.outputLatency ?? 0) * 1000),
            player.probes.soakSummary,
        ].joined(separator: "\n")
    }
}

/// Counts display-link frames in half-second windows. A frame counts as dropped when its interval exceeds
/// 1.5 × the expected one.
@MainActor
final class FrameSampler: NSObject {
    struct Window {
        let fps: Double
        let dropped: Int
        let maxFrameMs: Double
    }

    var onWindow: ((Window) -> Void)?
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private var windowStart: CFTimeInterval = 0
    private var frames = 0
    private var dropped = 0
    private var maxInterval: CFTimeInterval = 0

    func start() {
        guard link == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    /// Invalidating breaks the link → target retain.
    func stop() {
        link?.invalidate()
        link = nil
        last = 0
    }

    @objc private func tick(_ link: CADisplayLink) {
        let now = link.timestamp
        guard last > 0 else {
            last = now
            windowStart = now
            return
        }
        let interval = now - last
        last = now
        frames += 1
        maxInterval = max(maxInterval, interval)
        let expected = link.targetTimestamp - link.timestamp
        if expected > 0, interval > expected * 1.5 { dropped += 1 }
        let elapsed = now - windowStart
        guard elapsed >= 0.5 else { return }
        onWindow?(Window(fps: Double(frames) / elapsed, dropped: dropped, maxFrameMs: maxInterval * 1000))
        windowStart = now
        frames = 0
        dropped = 0
        maxInterval = 0
    }
}
