// Thin wrappers over the C math library (libm) for SonanceCore. No Foundation: only the platform's
// C module, which provides the same functions on Apple platforms, Linux and Windows.

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(ucrt)
import ucrt
#endif

/// Elementary functions used by the touch tracker and the palette extractor.
enum CoreMath {
    static let twoPi: Double = 6.283185307179586

    /// `atan2(y, x)` in radians, `(-pi, pi]`.
    static func angle(y: Double, x: Double) -> Double { atan2(y, x) }

    static func cubeRoot(_ x: Double) -> Double { cbrt(x) }

    static func power(_ x: Double, _ y: Double) -> Double { pow(x, y) }

    /// Base-10 logarithm (ReplayGain / iTunNORM conversions).
    static func decimalLogarithm(_ x: Double) -> Double { log10(x) }

    static func sine(_ x: Double) -> Double { sin(x) }

    static func cosine(_ x: Double) -> Double { cos(x) }

    /// `e^x` (one-pole filter coefficients).
    static func exponential(_ x: Double) -> Double { exp(x) }

    /// Wraps an angle in radians into `(-pi, pi]`. Non-finite input gives 0.
    static func wrapPi(_ x: Double) -> Double {
        guard x.isFinite else { return 0 }
        var d = x.truncatingRemainder(dividingBy: twoPi)
        if d > Double.pi {
            d -= twoPi
        } else if d <= -Double.pi {
            d += twoPi
        }
        return d
    }

    /// Wraps an angle in radians into `[0, 2 pi)`.
    static func wrapPositive(_ x: Double) -> Double {
        guard x.isFinite else { return 0 }
        var d = x.truncatingRemainder(dividingBy: twoPi)
        if d < 0 { d += twoPi }
        if d >= twoPi { d = 0 }
        return d
    }

    static func clamp(_ x: Double, _ low: Double, _ high: Double) -> Double {
        min(max(x, low), high)
    }
}
