// Output route and IO buffer as Diagnostics sees them (spike S0.3a, SPEC 19 #1, ADR 0007): the
// hardware part of the scratch latency. Read on the main actor from `AVAudioSession` on iOS.

#if os(iOS)
import AVFoundation
#endif

/// Kind of the current output port.
public enum AudioOutputKind: String, Sendable {
    case builtInSpeaker, wired, bluetooth, airPlay, other, unknown

    /// The 30 ms total budget of SPEC 19 #1 is promised only on the built-in speaker and wired
    /// outputs (headphone jack, line out, USB audio). Bluetooth, AirPlay, HDMI, car and unknown
    /// routes add latency Sonance cannot bound (the UI states it).
    public var latencyGuaranteed: Bool {
        switch self {
        case .builtInSpeaker, .wired: return true
        case .bluetooth, .airPlay, .other, .unknown: return false
        }
    }
}

public struct AudioRouteInfo: Sendable, Equatable {
    /// What Sonance asked for; `nil` = system default.
    public var preferredIOBufferDuration: Double?
    /// Actual IO buffer, seconds.
    public var ioBufferDuration: Double
    /// Output latency of the route, seconds (hardware part of the total).
    public var outputLatency: Double
    /// Hardware sample rate.
    public var sampleRate: Double
    public var output: AudioOutputKind
    /// False for bluetooth / AirPlay / other / unknown outputs.
    public var latencyGuaranteed: Bool

    public init(
        preferredIOBufferDuration: Double? = nil, ioBufferDuration: Double = 0, outputLatency: Double = 0,
        sampleRate: Double = 48_000, output: AudioOutputKind = .unknown, latencyGuaranteed: Bool = false
    ) {
        self.preferredIOBufferDuration = preferredIOBufferDuration
        self.ioBufferDuration = ioBufferDuration
        self.outputLatency = outputLatency
        self.sampleRate = sampleRate
        self.output = output
        self.latencyGuaranteed = latencyGuaranteed
    }
}

#if os(iOS)
extension AudioOutputKind {
    init(port: AVAudioSession.Port?) {
        guard let port else {
            self = .unknown
            return
        }
        switch port {
        case .builtInSpeaker:
            self = .builtInSpeaker
        case .headphones, .lineOut, .usbAudio:
            self = .wired
        case .bluetoothA2DP, .bluetoothLE, .bluetoothHFP:
            self = .bluetooth
        case .airPlay:
            self = .airPlay
        default:
            self = .other
        }
    }
}
#endif
