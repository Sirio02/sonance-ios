import QuartzCore
import SonanceAudio
import SonanceCore
import SwiftUI
import UIKit

/// SwiftUI host of the scratchable disc (SPEC 8 hypothesis: `UIView` touches + `CADisplayLink`).
struct ScratchDiscView: UIViewRepresentable {
    let lab: VinylLab
    let pressing: PressingChoice

    func makeUIView(context: Context) -> ScratchTouchView {
        ScratchTouchView(lab: lab)
    }

    func updateUIView(_ uiView: ScratchTouchView, context: Context) {
        uiView.setPressing(pressing)
    }
}

/// The disc: touch input (coalesced, optionally predicted) -> `ScratchGestureInterpreter` ->
/// `ScratchController`; a display link flushes the controller and rotates a pre-rendered layer.
/// Nothing is redrawn per frame and implicit animations are off.
final class ScratchTouchView: UIView {
    private let lab: VinylLab
    private let discLayer = CALayer()
    private let highlightLayer = CAGradientLayer()
    private let highlightMask = CAShapeLayer()
    private var interpreter = ScratchGestureInterpreter()
    private var activeTouch: UITouch?
    /// The current gesture reaches the audio (the motor was on when the hand engaged, and it has
    /// stayed on since).
    private var gestureLive = false
    /// Newest timestamp sent to the controller in the current gesture (keeps a forced `end` monotonic).
    private var lastSentTimestamp: Double = 0
    /// Layout that arrived during a gesture: moving the tracker's center mid-gesture would read as
    /// rotation, so it is applied when the gesture ends.
    private var pendingGeometry: (center: DiscPoint, radius: Double)?
    /// An artwork re-render was requested during a gesture (done when the gesture ends).
    private var artworkDeferred = false
    private var displayLink: CADisplayLink?
    private var pressing: PressingChoice = .vivid
    /// Key (pressing + pixels) of the newest requested texture.
    private var requestedKey = ""
    /// Incremented per request: a background result whose generation is not the newest is stale.
    private var renderGeneration = 0
    /// Drawn angle, radians, clockwise.
    private var displayedAngle: Double = 0
    /// While the disc follows the finger: drawn angle = base + finger rotation.
    private var fingerBase: Double?
    /// After the finger lets go: offset to the audio angle, decaying to 0 (no visible jump).
    private var releaseOffset: Double = 0
    private var lastFrameTime: Double = 0

    private static let twoPi = Double.pi * 2
    /// The touchable area reaches this fraction of the radius beyond the rim (the rim belongs to the
    /// record): the view is that much larger than the drawn disc.
    static let rimHitTolerance = 0.10

    init(lab: VinylLab) {
        self.lab = lab
        super.init(frame: .zero)
        isMultipleTouchEnabled = false  // single finger: extra fingers are not delivered
        backgroundColor = .clear
        discLayer.contentsGravity = .resizeAspect
        discLayer.minificationFilter = .trilinear
        discLayer.magnificationFilter = .linear
        layer.addSublayer(discLayer)

        // Fixed reflection: does not rotate (SPEC 7.2).
        highlightLayer.type = .conic
        highlightLayer.startPoint = CGPoint(x: 0.5, y: 0.5)
        highlightLayer.endPoint = CGPoint(x: 0.5, y: 0)
        let clear = UIColor(white: 1, alpha: 0).cgColor
        highlightLayer.colors = [
            clear, UIColor(white: 1, alpha: 0.11).cgColor, clear, clear,
            UIColor(white: 1, alpha: 0.07).cgColor, clear, clear,
        ]
        highlightLayer.locations = [0, 0.09, 0.2, 0.5, 0.6, 0.71, 1]
        highlightLayer.mask = highlightMask
        layer.addSublayer(highlightLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    func setPressing(_ choice: PressingChoice) {
        guard choice != pressing else { return }
        pressing = choice
        renderArtworkIfNeeded()
    }

    // MARK: Layout and artwork

    /// Drawn disc diameter: the view's square minus the rim hit margin on each side.
    private var discDiameter: CGFloat {
        min(bounds.width, bounds.height) / CGFloat(1 + Self.rimHitTolerance)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let diameter = discDiameter
        guard diameter > 0 else { return }
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let square = CGRect(x: center.x - diameter / 2, y: center.y - diameter / 2, width: diameter, height: diameter)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        discLayer.bounds = CGRect(x: 0, y: 0, width: diameter, height: diameter)
        discLayer.position = center
        highlightLayer.frame = square
        highlightMask.frame = highlightLayer.bounds
        highlightMask.path = UIBezierPath(ovalIn: highlightLayer.bounds).cgPath
        CATransaction.commit()
        let trackerCenter = DiscPoint(x: Double(center.x), y: Double(center.y))
        let trackerRadius = Double(diameter / 2)
        if interpreter.isActive {
            pendingGeometry = (center: trackerCenter, radius: trackerRadius)
        } else {
            interpreter.tracker.center = trackerCenter
            interpreter.tracker.radius = trackerRadius
        }
        renderArtworkIfNeeded()
    }

    /// Applies what was deferred during the gesture (call after the interpreter went inactive).
    private func gestureFinished() {
        guard !interpreter.isActive else { return }
        if let geometry = pendingGeometry {
            pendingGeometry = nil
            interpreter.tracker.center = geometry.center
            interpreter.tracker.radius = geometry.radius
        }
        if artworkDeferred {
            artworkDeferred = false
            renderArtworkIfNeeded()
        }
    }

    /// Palette and texture are computed off the main thread (SPEC 7.2) and applied on the main
    /// actor; the previous texture stays until the new one is ready, and a result superseded by a
    /// newer request (pressing or size changed again) is dropped.
    private func renderArtworkIfNeeded() {
        // The render keeps a CPU core busy for tens of ms: not started in the middle of a gesture.
        guard !interpreter.isActive else {
            artworkDeferred = true
            return
        }
        let diameter = discDiameter
        guard diameter > 0 else { return }
        let scale = max(traitCollection.displayScale, 1)
        let pixels = min(1_024, max(256, Int((diameter * scale).rounded())))
        let choice = pressing
        let key = "\(choice.rawValue)-\(pixels)"
        guard key != requestedKey else { return }
        requestedKey = key
        renderGeneration &+= 1
        let generation = renderGeneration
        let fixture: PressingFixture? = choice.fixture
        Task { [weak self] in
            let rendered: RenderedArtwork = await Task.detached(priority: .userInitiated) {
                DiscArtwork.render(fixture: fixture, pixels: pixels)
            }.value
            guard let self, generation == self.renderGeneration else { return }  // stale: dropped
            self.applyArtwork(rendered, choice: choice, pixels: pixels)
        }
    }

    /// Main actor: only swaps the layer contents (the measured "apply" time).
    private func applyArtwork(_ rendered: RenderedArtwork, choice: PressingChoice, pixels: Int) {
        let started = CACurrentMediaTime()
        if let image = rendered.image {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            discLayer.contents = image
            CATransaction.commit()
        }
        let applyMilliseconds = (CACurrentMediaTime() - started) * 1_000
        lab.setPressing(
            rendered.palette, choice: choice, pixels: pixels, renderMilliseconds: rendered.milliseconds,
            applyMilliseconds: applyMilliseconds, imageMissing: rendered.image == nil)
    }

    // MARK: Display link

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            startDisplayLink()
        } else {
            stopDisplayLink()
        }
    }

    private func startDisplayLink() {
        guard displayLink == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(step(_:)))
        // 120 Hz is requested but "not verified" (ADR 0007): the test iPhone is 60 Hz.
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        displayLink = link
        lastFrameTime = 0
    }

    /// Also breaks the retain cycle (the link retains its target).
    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
        if interpreter.isActive {
            // Not a touch batch: no latency marker.
            execute(interpreter.touchCancelled(timestamp: CACurrentMediaTime()))
            activeTouch = nil
            gestureFinished()
        }
    }

    @objc private func step(_ link: CADisplayLink) {
        lab.recordFrame(timestamp: link.timestamp, targetTimestamp: link.targetTimestamp)
        let now = CACurrentMediaTime()
        let engine = lab.engine
        abandonGestureIfEngineStopped(engine)
        engine?.controller.flush()  // retries a deferred `end` if the ring was full
        // A held-still grab engaged here is not a touch batch: no latency marker.
        execute(interpreter.tick(now: now))
        updateAngle(engine: engine, at: link.targetTimestamp, now: now)
    }

    /// Angle of the audio playhead heard at `time` (host clock, seconds): the published platter
    /// state extrapolated with its rate, minus the output latency (what reaches the ear).
    private func audioAngle(engine: PlaybackEngine?, at time: Double) -> Double? {
        guard let engine else { return nil }
        let state = engine.platterState
        guard state.generation > 0 else { return nil }
        let sampleRate = engine.currentTrack?.sampleRate ?? engine.sampleRate
        guard sampleRate > 0 else { return nil }
        // Clamped: a stopped engine leaves a stale host time; the disc must not run away.
        let elapsed = min(max(time - state.hostTime - lab.outputLatency(now: time), -0.05), 0.25)
        let frames = state.platter.playhead + state.platter.rate * elapsed * sampleRate
        let degrees = PlatterMath.angleDegrees(playheadSeconds: frames / sampleRate, rpm: PlatterMath.rpm33)
        return degrees * Double.pi / 180
    }

    private func updateAngle(engine: PlaybackEngine?, at target: Double, now: Double) {
        let frameDelta = lastFrameTime > 0 ? min(max(now - lastFrameTime, 0), 0.1) : 0
        lastFrameTime = now
        let reduceMotion = UIAccessibility.isReduceMotionEnabled
        let followFinger = lab.dials.discFollows == .finger || reduceMotion
        var angle = displayedAngle
        if interpreter.isEngaged && followFinger {
            let base = fingerBase ?? (displayedAngle - interpreter.visualRotation)
            fingerBase = base
            angle = base + interpreter.visualRotation
        } else {
            let audio = reduceMotion ? nil : audioAngle(engine: engine, at: target)
            if fingerBase != nil {
                fingerBase = nil
                if let audio { releaseOffset = Self.wrap(displayedAngle - audio) }
            }
            // Reduce Motion: no autonomous rotation; the disc only follows the finger.
            if let audio {
                releaseOffset *= exp(-frameDelta / 0.08)
                if abs(releaseOffset) < 1e-4 { releaseOffset = 0 }
                angle = audio + releaseOffset
            }
        }
        displayedAngle = Self.wrap(angle)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        discLayer.setAffineTransform(CGAffineTransform(rotationAngle: CGFloat(displayedAngle)))
        CATransaction.commit()
    }

    private static func wrap(_ angle: Double) -> Double {
        guard angle.isFinite else { return 0 }
        var value = angle.truncatingRemainder(dividingBy: twoPi)
        if value > Double.pi { value -= twoPi } else if value <= -Double.pi { value += twoPi }
        return value
    }

    // MARK: Touches

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        // The rim margin is part of the record; the spindle dead zone is handled by the tracker.
        interpreter.tracker.contains(DiscPoint(x: Double(point.x), y: Double(point.y)), tolerance: Self.rimHitTolerance)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard activeTouch == nil, let touch = touches.first else { return }
        let handlerTime = CACurrentMediaTime()
        activeTouch = touch
        gestureLive = false
        interpreter.classifier.strategy = lab.dials.tapStrategy
        interpreter.predictionEnabled = lab.dials.predicted
        let sample = Self.sample(touch, in: self)
        lab.touchStatistics.beginGesture()
        lab.touchStatistics.recordBatch(handlerTime: handlerTime, sampleTimestamps: [sample.timestamp])
        let sent = execute(interpreter.touchDown(sample))
        markTouchBatch(sent: sent, newestRealTimestamp: sample.timestamp)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = activeTouch, touches.contains(touch) else { return }
        let handlerTime = CACurrentMediaTime()
        let coalesced = event?.coalescedTouches(for: touch) ?? []
        let batch = (coalesced.isEmpty ? [touch] : coalesced).map { Self.sample($0, in: self) }
        lab.touchStatistics.recordBatch(handlerTime: handlerTime, sampleTimestamps: batch.map(\.timestamp))
        var predicted: TouchSample?
        if interpreter.predictionEnabled, let latest = event?.predictedTouches(for: touch)?.last {
            predicted = Self.sample(latest, in: self)
        }
        let sent = execute(interpreter.touchMoved(batch, predicted: predicted))
        // The newest real (coalesced) sample, never the predicted one.
        let newest = batch.map(\.timestamp).max() ?? touch.timestamp
        markTouchBatch(sent: sent, newestRealTimestamp: newest)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = activeTouch, touches.contains(touch) else { return }
        let lift = Self.sample(touch, in: self)
        // Coalesced samples before the lift go through as a last batch, the lift itself last.
        let earlier = (event?.coalescedTouches(for: touch) ?? [])
            .map { Self.sample($0, in: self) }
            .filter { $0.timestamp < lift.timestamp }
        var sent = false
        if !earlier.isEmpty {
            lab.touchStatistics.recordBatch(handlerTime: CACurrentMediaTime(), sampleTimestamps: earlier.map(\.timestamp))
            sent = execute(interpreter.touchMoved(earlier, predicted: nil))
        }
        let sentLift = execute(interpreter.touchUp(lift))
        // One marker for the whole handling: the lift is its newest real sample.
        markTouchBatch(sent: sent || sentLift, newestRealTimestamp: lift.timestamp)
        activeTouch = nil
        gestureFinished()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = activeTouch, touches.contains(touch) else { return }
        // The interpreter ends at max(cancel timestamp, last sample): mark the same real time.
        let newest = max(touch.timestamp, interpreter.tracker.lastTimestamp)
        let sent = execute(interpreter.touchCancelled(timestamp: touch.timestamp))
        markTouchBatch(sent: sent, newestRealTimestamp: newest)
        activeTouch = nil
        gestureFinished()
    }

    /// Latency marker (ADR 0007): once per touch handling that sent at least one hand command,
    /// with the timestamp of its newest real touch. Never for display-link or teardown commands.
    private func markTouchBatch(sent: Bool, newestRealTimestamp: Double) {
        guard sent, let engine = lab.engine else { return }
        engine.controller.markTouchBatch(timestamp: newestRealTimestamp)
    }

    private static func sample(_ touch: UITouch, in view: UIView) -> TouchSample {
        let location = touch.location(in: view)
        return TouchSample(x: Double(location.x), y: Double(location.y), timestamp: touch.timestamp)
    }

    /// Executes the interpreter's outputs. A gesture reaches the audio only if the motor was on
    /// when the hand engaged (a paused engine does not render, its ring would fill with stale
    /// commands); begin / move / end of one gesture are therefore always sent together or not at all.
    /// If the motor stops mid-gesture the gesture is closed at once (see
    /// `abandonGestureIfEngineStopped`). Returns whether a hand command reached the controller.
    @discardableResult
    private func execute(_ outputs: [DiscGestureOutput]) -> Bool {
        guard !outputs.isEmpty else { return false }
        let engine = lab.engine
        abandonGestureIfEngineStopped(engine)
        var sent = false
        for output in outputs {
            switch output {
            case let .begin(angle, timestamp):
                gestureLive = engine?.isPlaying ?? false
                lab.handGrabbed(sent: gestureLive)
                fingerBase = nil
                if gestureLive, let engine {
                    engine.controller.begin(angle: angle, timestamp: timestamp)
                    lastSentTimestamp = timestamp
                    sent = true
                }
            case let .move(delta, timestamp):
                if gestureLive, let engine {
                    engine.controller.move(deltaAngle: delta, timestamp: timestamp)
                    lastSentTimestamp = max(lastSentTimestamp, timestamp)
                    sent = true
                }
            case let .end(velocity, timestamp):
                if gestureLive, let engine {
                    engine.controller.end(angularVelocity: velocity, timestamp: timestamp)
                    sent = true
                }
                gestureLive = false
            case .tap:
                lab.discTapped()
            }
        }
        return sent
    }

    /// The motor stopped (pause, interruption, route change) while the hand was on a live record:
    /// a stopped engine does not drain the ring, so the rest of the gesture would pile up and be
    /// applied seconds later. Close it once with velocity 0 (no latency marker) and ignore the
    /// rest of that gesture (`gestureLive` only becomes true again at the next `begin`).
    private func abandonGestureIfEngineStopped(_ engine: PlaybackEngine?) {
        guard gestureLive else { return }
        guard let engine else {
            gestureLive = false
            return
        }
        guard !engine.isPlaying else { return }
        gestureLive = false
        let timestamp = max(lastSentTimestamp, interpreter.tracker.lastTimestamp)
        engine.controller.end(angularVelocity: 0, timestamp: timestamp)
        DiagLog.log("vinyl: motor stopped mid-gesture, hand released")
    }
}
