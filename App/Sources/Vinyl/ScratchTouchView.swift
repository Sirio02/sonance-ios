import QuartzCore
import SonanceAudio
import SonanceCore
import SwiftUI
import UIKit

/// SwiftUI host of the scratchable disc (SPEC 8 hypothesis: `UIView` touches + `CADisplayLink`).
/// The pressing reaches the disc through `DiscModel` (set by the screen), not through this view.
/// `suspended` (S0.3b: the player is collapsed or in a transition, the flying disc stands in): a
/// scratch in progress is cancelled and new touches are ignored. `linkPaused` (S0.3b: the player
/// is fully collapsed, or opening): the display link stops (no S0.3a frames counted, no work
/// while the mounted player is invisible). The link keeps running through a close, so a hand
/// `end` deferred by a full ring is still retried by `step` before it stops.
struct ScratchDiscView: UIViewRepresentable {
    let lab: VinylLab
    let model: DiscModel
    var suspended = false
    var linkPaused = false

    func makeUIView(context: Context) -> ScratchTouchView {
        ScratchTouchView(lab: lab, model: model)
    }

    func updateUIView(_ uiView: ScratchTouchView, context: Context) {
        uiView.setSuspended(suspended)
        uiView.setLinkPaused(linkPaused)
    }
}

/// The disc: touch input (coalesced, optionally predicted) -> `ScratchGestureInterpreter` ->
/// `ScratchController`; a display link flushes the controller and rotates a pre-rendered layer.
/// Nothing is redrawn per frame and implicit animations are off. Texture and audio angle come
/// from the shared `DiscModel` (the same disc as the mini-vinyl, S0.3b).
final class ScratchTouchView: UIView {
    private let lab: VinylLab
    private let model: DiscModel
    private let layers: DiscLayers
    /// The texture observer is registered after the first layout requested the player size.
    private var observingTexture = false
    /// No touches are taken while suspended (the player is collapsing).
    private var suspended = false
    private var linkPaused = false
    private var interpreter = ScratchGestureInterpreter()
    private var activeTouch: UITouch?
    /// A simulated finger (self-test) is on the disc: real touches are ignored meanwhile.
    private var simulatedTouch = false
    /// The current gesture reaches the audio (the engine took the hand when it engaged, and has not
    /// stopped since).
    private var gestureLive = false
    /// This gesture had to wake the engine (ADR 0044): its touches waited for the hardware, not for the scratch path,
    /// so they leave no latency marker.
    private var gestureWokeEngine = false
    /// The main thread waited this long for the engine at this touch: the display link's hold test does not count it,
    /// or a quick tap whose lift is still queued would be taken for a hold.
    private var wakeDelay: Double = 0
    /// Newest timestamp sent to the controller in the current gesture (keeps a forced `end` monotonic).
    private var lastSentTimestamp: Double = 0
    /// Layout that arrived during a gesture: moving the tracker's center mid-gesture would read as
    /// rotation, so it is applied when the gesture ends.
    private var pendingGeometry: (center: DiscPoint, radius: Double)?
    private var displayLink: CADisplayLink?
    /// Drawn angle, radians, clockwise (mirrored into `DiscModel.drawnAngle` every frame).
    private var displayedAngle: Double
    /// While the disc follows the finger: drawn angle = base + finger rotation.
    private var fingerBase: Double?
    /// After the finger lets go: offset to the audio angle, decaying to 0 (no visible jump).
    private var releaseOffset: Double = 0
    private var lastFrameTime: Double = 0
    /// Tilt sheen pose drawn last, eased toward the sensor pose every frame (the sensor is ~17-30 Hz).
    private var drawnSheen = SheenPose.rest
    private var lastSheenTime: Double = 0

    /// The touchable area reaches this fraction of the radius beyond the rim (the rim belongs to the
    /// record): the view is that much larger than the drawn disc.
    static let rimHitTolerance = 0.10

    /// Diameter of the drawn disc in a touch square of side `side` (the landing size of a disc
    /// that flies into this view).
    static func drawnDiscDiameter(forSide side: CGFloat) -> CGFloat {
        side / CGFloat(1 + rimHitTolerance)
    }

    init(lab: VinylLab, model: DiscModel) {
        self.lab = lab
        self.model = model
        layers = DiscLayers()
        displayedAngle = model.drawnAngle
        super.init(frame: .zero)
        isMultipleTouchEnabled = false  // single finger: extra fingers are not delivered
        backgroundColor = .clear
        // Disc and fixed reflection (does not rotate, SPEC 7.2).
        layers.install(in: layer)
        layers.setAngle(displayedAngle)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    /// Suspending cancels a gesture in progress through the same path as a teardown (velocity 0,
    /// no latency marker, never a tap), so the hand leaves the audio at once, and flushes the
    /// controller (a deferred `end` is retried now, and by `step` while the link still runs).
    /// Suspend and resume both drop the finger / release state, and resuming draws the current
    /// audio angle at once (the disc becomes visible in this same update: no stale angle, no spin
    /// back to the audio).
    func setSuspended(_ value: Bool) {
        guard value != suspended else { return }
        suspended = value
        if value {
            cancelActiveGesture()
            lab.engine?.controller.flush()
        }
        fingerBase = nil
        releaseOffset = 0
        if !value {
            lab.simulatedTouchTarget = self
            lastFrameTime = 0
            let now = CACurrentMediaTime()
            updateAngle(engine: lab.engine, at: now, now: now)
        }
    }

    func setLinkPaused(_ value: Bool) {
        guard value != linkPaused else { return }
        linkPaused = value
        lab.frameSequenceBroken()
        if value {
            lab.engine?.controller.flush()
            // The sensors stop with the link: the next open starts at rest, like the disc flying in.
            drawnSheen = .rest
            lastSheenTime = 0
            layers.setSheen(.rest)
            model.drawnSheen = .rest
        }
        displayLink?.isPaused = value
        updateSheenWanted()
    }

    /// The tilt sheen (I-08) follows the device only while this, the full player's disc, is in a
    /// window with its link running (`TiltSheenSource` also stops for background and Reduce Motion).
    private func updateSheenWanted() {
        TiltSheenSource.shared.setWanted(window != nil && !linkPaused, by: self)
    }

    // MARK: Layout and artwork

    /// Drawn disc diameter: the view's square minus the rim hit margin on each side.
    private var discDiameter: CGFloat {
        Self.drawnDiscDiameter(forSide: min(bounds.width, bounds.height))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let diameter = discDiameter
        guard diameter > 0 else { return }
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        layers.layout(center: center, diameter: diameter)
        let trackerCenter = DiscPoint(x: Double(center.x), y: Double(center.y))
        let trackerRadius = Double(diameter / 2)
        if interpreter.isActive {
            pendingGeometry = (center: trackerCenter, radius: trackerRadius)
        } else {
            interpreter.tracker.center = trackerCenter
            interpreter.tracker.radius = trackerRadius
        }
        requestArtwork(diameter: diameter)
    }

    /// Applies what was deferred during the gesture (call after the interpreter went inactive).
    private func gestureFinished() {
        guard !interpreter.isActive else { return }
        if let geometry = pendingGeometry {
            pendingGeometry = nil
            interpreter.tracker.center = geometry.center
            interpreter.tracker.radius = geometry.radius
        }
        lab.engine?.handUp()  // a record that plays goes on; a paused one comes to rest
        // A render requested during the gesture starts now (if no other surface holds one).
        model.setGestureActive(false, for: self)
    }

    /// The player-sized texture: `DiscModel` renders it off the main thread (deferred while a
    /// gesture is active) and only a larger size than the current one renders again.
    private func requestArtwork(diameter: CGFloat) {
        let scale = max(traitCollection.displayScale, 1)
        model.requestTexture(pixels: Int((diameter * scale).rounded()))
        guard !observingTexture else { return }
        observingTexture = true
        model.addTextureObserver(self) { [weak self] (image: CGImage, animated: Bool) in
            self?.layers.setImage(image, animated: animated)
        }
    }

    // MARK: Display link

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            startDisplayLink()
        } else {
            stopDisplayLink()
        }
        updateSheenWanted()
    }

    private func startDisplayLink() {
        guard displayLink == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(step(_:)))
        // 120 Hz is requested but "not verified" (ADR 0007): the test iPhone is 60 Hz.
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.isPaused = linkPaused
        link.add(to: .main, forMode: .common)
        displayLink = link
        lastFrameTime = 0
    }

    /// Also breaks the retain cycle (the link retains its target).
    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
        cancelActiveGesture()
    }

    /// Closes a gesture in progress (teardown, suspension). Not a touch batch: no latency marker.
    private func cancelActiveGesture() {
        guard interpreter.isActive else { return }
        execute(interpreter.touchCancelled(timestamp: CACurrentMediaTime()))
        activeTouch = nil
        simulatedTouch = false
        gestureFinished()
    }

    @objc private func step(_ link: CADisplayLink) {
        if UIApplication.shared.applicationState == .active {
            lab.recordFrame(
                timestamp: link.timestamp, targetTimestamp: link.targetTimestamp,
                scratching: interpreter.isActive || releaseOffset != 0)
        } else {
            lab.frameSequenceBroken()  // Control Center, the app switcher, a call
        }
        let now = CACurrentMediaTime()
        let engine = lab.engine
        abandonGestureIfEngineStopped(engine)
        engine?.controller.flush()  // retries a deferred `end` if the ring was full
        // A held-still grab engaged here is not a touch batch: no latency marker.
        execute(interpreter.tick(now: interpreter.isActive ? now - wakeDelay : now))
        updateAngle(engine: engine, at: link.targetTimestamp, now: now)
        let sheenStep = lastSheenTime > 0 ? min(max(now - lastSheenTime, 0), 0.1) : 0
        lastSheenTime = now
        drawnSheen = drawnSheen.approaching(TiltSheenSource.shared.pose, dt: sheenStep)
        layers.setSheen(drawnSheen)  // no-op when unchanged
        model.drawnSheen = drawnSheen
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
            let audio = reduceMotion ? nil : model.audioAngle(engine: engine, at: target)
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
        model.drawnAngle = displayedAngle
        layers.setAngle(displayedAngle)
    }

    private static func wrap(_ angle: Double) -> Double {
        DiscModel.wrap(angle)
    }

    // MARK: Touches

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        // The rim margin is part of the record; the spindle dead zone is handled by the tracker.
        interpreter.tracker.contains(DiscPoint(x: Double(point.x), y: Double(point.y)), tolerance: Self.rimHitTolerance)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard !suspended, activeTouch == nil, !simulatedTouch, let touch = touches.first else { return }
        let handlerTime = CACurrentMediaTime()
        activeTouch = touch
        // `touchDown` below always makes the interpreter active: no texture render until it ends.
        model.setGestureActive(true, for: self)
        gestureLive = false
        interpreter.classifier.strategy = lab.dials.tapStrategy
        interpreter.predictionEnabled = lab.dials.predicted
        let sample = Self.sample(touch, in: self)
        lab.touchStatistics.beginGesture()
        lab.touchStatistics.recordBatch(handlerTime: handlerTime, sampleTimestamps: [sample.timestamp])
        wakeForHand()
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
        guard sent, !gestureWokeEngine, let engine = lab.engine else { return }
        engine.controller.markTouchBatch(timestamp: newestRealTimestamp)
    }

    private static func sample(_ touch: UITouch, in view: UIView) -> TouchSample {
        let location = touch.location(in: view)
        return TouchSample(x: Double(location.x), y: Double(location.y), timestamp: touch.timestamp)
    }

    /// The record is paused: the engine starts now, at the touch, so it is ready when the hand takes hold (a tap
    /// finds it running too). Refused while another app plays: then the disc does not answer, as before ADR 0044.
    private func wakeForHand() {
        gestureWokeEngine = false
        wakeDelay = 0
        guard let engine = lab.engine, !engine.isPlaying, lab.acceptsHand else { return }
        let running = engine.isEngineRunning
        let began = CACurrentMediaTime()
        let awake = engine.handDown()
        guard !running else { return }
        wakeDelay = CACurrentMediaTime() - began
        gestureWokeEngine = awake
        let milliseconds = Int(((CACurrentMediaTime() - began) * 1_000).rounded())
        DiagLog.log("vinyl: hand on a paused record, engine \(awake ? "awake in \(milliseconds) ms" : "not started")")
        lab.handWoke(seconds: awake ? CACurrentMediaTime() - began : nil)
    }

    /// Executes the interpreter's outputs. A gesture reaches the audio only if the engine takes the
    /// hand when it engages (a stopped engine does not render, its ring would fill with stale
    /// commands); begin / move / end of one gesture are therefore always sent together or not at all.
    /// If the engine stops mid-gesture the gesture is closed at once (see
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
                gestureLive = engine?.handEngaged() ?? false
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
        guard !engine.takesHand else { return }
        gestureLive = false
        let timestamp = max(lastSentTimestamp, interpreter.tracker.lastTimestamp)
        engine.controller.end(angularVelocity: 0, timestamp: timestamp)
        DiagLog.log("vinyl: motor stopped mid-gesture, hand released")
    }
}

/// The self-test's finger (slice 5.4): the same path as a real touch from the interpreter on. UIKit's delivery is not
/// part of it, so it leaves no latency marker and no touch statistics (only a real finger measures those).
@MainActor
protocol SimulatedTouchTarget: AnyObject {
    /// Puts the finger down at `angle` (radians, clockwise) on the grooves; false if the disc takes no touches now.
    func simulatedTouchDown(angle: Double, timestamp: Double) -> Bool
    func simulatedTouchMoved(_ batch: [(angle: Double, timestamp: Double)])
    func simulatedTouchUp(angle: Double, timestamp: Double)
    func simulatedTouchCancelled()
}

extension ScratchTouchView: SimulatedTouchTarget {
    func simulatedTouchDown(angle: Double, timestamp: Double) -> Bool {
        guard !suspended, activeTouch == nil, !simulatedTouch, interpreter.tracker.radius > 0 else { return false }
        simulatedTouch = true
        model.setGestureActive(true, for: self)
        gestureLive = false
        interpreter.classifier.strategy = lab.dials.tapStrategy
        interpreter.predictionEnabled = false
        wakeForHand()
        execute(interpreter.touchDown(simulatedSample(angle: angle, timestamp: timestamp)))
        return true
    }

    func simulatedTouchMoved(_ batch: [(angle: Double, timestamp: Double)]) {
        guard simulatedTouch else { return }
        let samples: [TouchSample] = batch.map { (point: (angle: Double, timestamp: Double)) -> TouchSample in
            simulatedSample(angle: point.angle, timestamp: point.timestamp)
        }
        execute(interpreter.touchMoved(samples, predicted: nil))
    }

    func simulatedTouchUp(angle: Double, timestamp: Double) {
        guard simulatedTouch else { return }
        execute(interpreter.touchUp(simulatedSample(angle: angle, timestamp: timestamp)))
        simulatedTouch = false
        gestureFinished()
    }

    func simulatedTouchCancelled() {
        guard simulatedTouch else { return }
        cancelActiveGesture()
    }

    /// A point at 70% of the radius.
    private func simulatedSample(angle: Double, timestamp: Double) -> TouchSample {
        let center: DiscPoint = interpreter.tracker.center
        let radius: Double = interpreter.tracker.radius * 0.7
        return TouchSample(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle), timestamp: timestamp)
    }
}
