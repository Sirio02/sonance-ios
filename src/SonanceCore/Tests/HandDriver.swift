import SonanceCore

let testSampleRate: Double = 48_000

/// Signed shortest distance between two angles in degrees, in `[-180, 180]`.
func angularDistanceDegrees(_ a: Double, _ b: Double) -> Double {
    var d: Double = (a - b).truncatingRemainder(dividingBy: 360.0)
    if d > 180.0 { d -= 360.0 }
    if d < -180.0 { d += 360.0 }
    return d
}

/// Simulates a finger on the disc the way a touch screen reports it: positions sampled at
/// `touchRate`, each delivered `delay` seconds after its timestamp. The caller has already called
/// `handBegin(timestamp: baseTime)`.
///
/// - Parameters:
///   - touchSeconds: how long the finger keeps producing touch samples.
///   - totalSeconds: how long the model runs (>= touchSeconds: the finger then rests, silently).
///   - hand: hand angle in turns as a function of the time since the grab.
///   - observe: called before every frame is stepped.
func driveHand(
    _ model: inout PlatterModel,
    touchSeconds: Double,
    totalSeconds: Double,
    touchRate: Double = 60,
    delay: Double = 0.010,
    baseTime: Double = 1_000,
    sampleRate: Double = testSampleRate,
    hand: (Double) -> Double,
    observe: (PlatterModel) -> Void = { _ in }
) {
    var arrivals: [Int] = []
    var deltas: [Double] = []
    var stamps: [Double] = []
    var previous = hand(0)
    var k = 1
    while Double(k) / touchRate <= touchSeconds + 1e-9 {
        let t = Double(k) / touchRate
        let current = hand(t)
        arrivals.append(Int((t + delay) * sampleRate))
        deltas.append(current - previous)
        stamps.append(baseTime + t)
        previous = current
        k += 1
    }
    var next = 0
    let frames = Int(totalSeconds * sampleRate)
    for n in 0..<frames {
        while next < arrivals.count && arrivals[next] <= n {
            model.handMove(deltaTurns: deltas[next], timestamp: stamps[next])
            next += 1
        }
        observe(model)
        model.stepFrame()
    }
}

/// Steps until `condition` holds and returns the number of frames stepped (or `limit`).
func stepUntil(_ model: inout PlatterModel, limit: Int, _ condition: (PlatterModel) -> Bool) -> Int {
    var n = 0
    while n < limit && !condition(model) {
        model.stepFrame()
        n += 1
    }
    return n
}
