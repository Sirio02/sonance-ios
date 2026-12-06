// Tilt sheen (I-08, ADR 0024): the fixed highlight over the disc follows the device attitude as if the lamp
// stayed still in the room. Pure: the app feeds gravity samples from Core Motion (~30 Hz) and applies the pose
// as one GPU transform of the highlight layer.

/// Pose of the highlight: a rotation about the disc centre and a small shift.
public struct SheenPose: Equatable, Sendable {
    /// Clockwise rotation of the highlight, radians.
    public var rotation: Double
    /// Shift of the highlight, in disc radii, y-down (negative = toward the top of the screen).
    public var shiftY: Double

    public init(rotation: Double, shiftY: Double) {
        self.rotation = rotation
        self.shiftY = shiftY
    }

    /// Where the highlight rests (Reduce Motion, sensors off, phone flat and still).
    public static let rest = SheenPose(rotation: 0, shiftY: 0)

    /// One display frame of an exponential approach toward `target` (time constant `timeConstant` seconds):
    /// the sensor delivers ~17-30 Hz, the display 60-120 Hz, so applying samples directly moves the highlight
    /// in steps. Rotation takes the short way round. Within `epsilon` the target is returned as is (no
    /// endless tiny updates). Non-finite or non-positive `dt` leaves the pose unchanged.
    public func approaching(_ target: SheenPose, dt: Double, timeConstant: Double = 0.06,
                            epsilon: Double = 1e-4) -> SheenPose {
        guard dt.isFinite, dt > 0, timeConstant > 0 else { return self }
        let k = 1 - CoreMath.exponential(-dt / timeConstant)
        let turn = CoreMath.wrapPi(target.rotation - rotation)
        let shift = target.shiftY - shiftY
        if abs(turn) < epsilon && abs(shift) < epsilon { return target }
        return SheenPose(rotation: CoreMath.wrapPi(rotation + k * turn), shiftY: shiftY + k * shift)
    }
}

/// Gravity -> highlight pose, low-pass filtered.
///
/// - Rotation: the device's roll in the screen plane, counter-rotated so the wedge stays still in the room.
///   Faded to rest when the phone lies flat (the roll is undefined there).
/// - Shift: tilting toward or away from you slides the highlight toward an edge. Measured against a slowly
///   adapting baseline, so any comfortable holding angle is "rest".
///
/// Gravity is in the device frame of Core Motion: x right, y toward the top of the screen, z out of the
/// screen, in g. Portrait upright = (0, -1, 0).
public struct TiltSheenFilter: Sendable {
    /// Cut-off of the pose filter (smooth, still responsive), hertz.
    public var cutoff: Double = 2.0
    /// Cut-off of the pitch baseline (adapts over several seconds), hertz.
    public var baselineCutoff: Double = 0.15
    /// Pitch change (radians from the baseline) that gives the full shift.
    public var pitchRange: Double = 0.44
    /// Largest shift, in disc radii.
    public var maximumShift: Double = 0.12

    private var gravity: (x: Double, y: Double, z: Double)?
    private var baselinePitch = 0.0

    public init() {}

    /// The pose for the newest sample, `dt` seconds after the previous one. Non-finite samples are ignored
    /// (the last pose is returned); the first sample initialises the filter.
    public mutating func update(gravityX: Double, gravityY: Double, gravityZ: Double, dt: Double) -> SheenPose {
        guard gravityX.isFinite, gravityY.isFinite, gravityZ.isFinite else { return pose }
        guard let previous = gravity else {
            gravity = (gravityX, gravityY, gravityZ)
            baselinePitch = Self.pitch(y: gravityY, z: gravityZ)
            return pose
        }
        let step = dt.isFinite ? CoreMath.clamp(dt, 0, 0.25) : 0
        let a = Self.coefficient(cutoff: cutoff, dt: step)
        let filtered = (x: previous.x + a * (gravityX - previous.x),
                        y: previous.y + a * (gravityY - previous.y),
                        z: previous.z + a * (gravityZ - previous.z))
        gravity = filtered
        let b = Self.coefficient(cutoff: baselineCutoff, dt: step)
        baselinePitch += b * (Self.pitch(y: filtered.y, z: filtered.z) - baselinePitch)
        return pose
    }

    /// The pose of the current filter state (rest before the first sample).
    public var pose: SheenPose {
        guard let g = gravity else { return .rest }
        let planar = (g.x * g.x + g.y * g.y).squareRoot()
        // Roll weight: 0 when flat (planar < 0.2 g), 1 from 0.5 g.
        let weight = CoreMath.clamp((planar - 0.2) / 0.3, 0, 1)
        let roll = planar > 0 ? CoreMath.angle(y: g.x, x: -g.y) : 0
        let shift = CoreMath.clamp((Self.pitch(y: g.y, z: g.z) - baselinePitch) / pitchRange, -1, 1)
        return SheenPose(rotation: -roll * weight, shiftY: -shift * maximumShift)
    }

    /// Back to rest (the sensors stopped): the next sample starts afresh.
    public mutating func reset() {
        gravity = nil
        baselinePitch = 0
    }

    /// Screen tilt back from vertical, radians (0 upright, pi/2 flat face up).
    static func pitch(y: Double, z: Double) -> Double {
        CoreMath.angle(y: -z, x: -y)
    }

    /// One-pole low-pass coefficient for `cutoff` hertz at a step of `dt` seconds.
    static func coefficient(cutoff: Double, dt: Double) -> Double {
        guard cutoff > 0, dt > 0 else { return 0 }
        return 1 - CoreMath.exponential(-2 * Double.pi * cutoff * dt)
    }
}
