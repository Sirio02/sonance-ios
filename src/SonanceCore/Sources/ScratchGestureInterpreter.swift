// Touch events -> ScratchController calls (spike S0.3a). Pure, no Foundation: the UIKit view only
// forwards samples and executes the outputs, so the whole gesture logic is tested on Linux.

/// What the touch view must do, in order.
public enum DiscGestureOutput: Sendable, Equatable {
    /// `ScratchController.begin(angle:timestamp:)`
    case begin(angle: Double, timestamp: Double)
    /// `ScratchController.move(deltaAngle:timestamp:)`
    case move(deltaAngle: Double, timestamp: Double)
    /// `ScratchController.end(angularVelocity:timestamp:)`
    case end(angularVelocity: Double, timestamp: Double)
    /// Toggle play/pause (after any `end` of the same lift).
    case tap
}

/// Composes `DiscTouchTracker` and `TapClassifier` into the command stream of one touch.
///
/// Timestamps are always real `UITouch.timestamp` values (or the display-link time for a hold
/// that engages without a touch event), never in the future: the platter's velocity estimate and
/// the latency measurement depend on them.
///
/// Deferred engagement: `begin` and one `move` carrying the rotation since the first contact are
/// sent together with the timestamp of the sample that crossed the threshold, so the audio mapping
/// starts from the first contact angle without a jump.
///
/// Predicted touches (`predictionEnabled`): the extra rotation of the latest predicted touch is
/// folded into the last real move of a batch, with that move's real timestamp, and retracted from
/// the first move of the next batch (or from the lift / cancel). The sum of all deltas sent always
/// equals the real rotation.
public struct ScratchGestureInterpreter: Sendable {
    public var tracker: DiscTouchTracker
    public var classifier: TapClassifier
    public var predictionEnabled: Bool

    /// A touch is being followed (from touch-down to lift or cancel).
    public private(set) var isActive = false
    private var rotationAtEngage: Double = 0

    public init(
        tracker: DiscTouchTracker = DiscTouchTracker(),
        classifier: TapClassifier = TapClassifier(),
        predictionEnabled: Bool = false
    ) {
        self.tracker = tracker
        self.classifier = classifier
        self.predictionEnabled = predictionEnabled
    }

    /// The hand is on the record.
    public var isEngaged: Bool { classifier.phase == .engaged }

    /// Finger rotation since the record was grabbed, prediction included (for drawing the disc in
    /// "follows the finger" mode). 0 when not engaged.
    public var visualRotation: Double {
        guard isEngaged else { return 0 }
        return tracker.rotation - rotationAtEngage + tracker.predictedRotation
    }

    public mutating func touchDown(_ sample: TouchSample) -> [DiscGestureOutput] {
        isActive = true
        tracker.begin(sample)
        var output: [DiscGestureOutput] = []
        if let timestamp = classifier.down(at: sample.point, timestamp: sample.timestamp) {
            engage(at: timestamp, into: &output)
        }
        return output
    }

    /// One delivered batch of coalesced samples (in order) and the latest predicted sample, if any.
    public mutating func touchMoved(_ batch: [TouchSample], predicted: TouchSample?) -> [DiscGestureOutput] {
        guard isActive else { return [] }
        var output: [DiscGestureOutput] = []
        var retract = tracker.takePrediction()
        var lastMoveIndex: Int?
        for sample in batch {
            let delta = tracker.add(sample)
            if isEngaged {
                // Every real sample reaches the classifier, whatever the phase: in `.immediate` the
                // tap test needs the largest excursion, not only the lift point (an out-and-back
                // baby scratch must not toggle play/pause). Engaged, `moved` never engages again.
                _ = classifier.moved(to: sample.point, timestamp: sample.timestamp)
                output.append(.move(deltaAngle: delta - retract, timestamp: sample.timestamp))
                retract = 0
                lastMoveIndex = output.count - 1
            } else if let timestamp = classifier.moved(to: sample.point, timestamp: sample.timestamp) {
                engage(at: timestamp, into: &output)
                if case .move = output[output.count - 1] { lastMoveIndex = output.count - 1 }
            }
        }
        if retract != 0 {
            // Empty batch after a prediction: give the rotation back on its own.
            output.append(.move(deltaAngle: -retract, timestamp: tracker.lastTimestamp))
            lastMoveIndex = output.count - 1
        }
        if predictionEnabled, isEngaged, let predicted, let index = lastMoveIndex,
           case let .move(delta, timestamp) = output[index] {
            let extra = tracker.foldPrediction(predicted)
            if extra != 0 { output[index] = .move(deltaAngle: delta + extra, timestamp: timestamp) }
        }
        return output
    }

    /// Display-link tick; `now` in the touch clock. A deferred touch held still engages here.
    public mutating func tick(now: Double) -> [DiscGestureOutput] {
        guard isActive, let timestamp = classifier.tick(now: now) else { return [] }
        var output: [DiscGestureOutput] = []
        engage(at: timestamp, into: &output)
        return output
    }

    /// Lift with the final sample (the ended touch's position and timestamp).
    public mutating func touchUp(_ sample: TouchSample) -> [DiscGestureOutput] {
        guard isActive else { return [] }
        var output: [DiscGestureOutput] = []
        let retract = tracker.takePrediction()
        let delta = tracker.add(sample)
        if isEngaged {
            let correction = delta - retract
            if correction != 0 { output.append(.move(deltaAngle: correction, timestamp: sample.timestamp)) }
        } else if let timestamp = classifier.moved(to: sample.point, timestamp: sample.timestamp) {
            engage(at: timestamp, into: &output)
        }
        let release = classifier.up(at: sample.point, timestamp: sample.timestamp)
        if release.wasEngaged {
            output.append(.end(
                angularVelocity: tracker.releaseVelocity(at: sample.timestamp), timestamp: sample.timestamp))
        }
        if release.isTap { output.append(.tap) }
        tracker.end()
        isActive = false
        return output
    }

    /// The system cancelled the touch: the hand lifts with velocity 0, never a tap.
    public mutating func touchCancelled(timestamp: Double) -> [DiscGestureOutput] {
        guard isActive else { return [] }
        var output: [DiscGestureOutput] = []
        let retract = tracker.takePrediction()
        let time = max(timestamp, tracker.lastTimestamp)
        if classifier.cancel() {
            if retract != 0 { output.append(.move(deltaAngle: -retract, timestamp: time)) }
            output.append(.end(angularVelocity: 0, timestamp: time))
        }
        tracker.end()
        isActive = false
        return output
    }

    private mutating func engage(at timestamp: Double, into output: inout [DiscGestureOutput]) {
        rotationAtEngage = tracker.rotation
        output.append(.begin(angle: tracker.startAngle, timestamp: timestamp))
        if tracker.rotation != 0 {
            output.append(.move(deltaAngle: tracker.rotation, timestamp: timestamp))
        }
    }
}
