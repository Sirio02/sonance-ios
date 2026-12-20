import Foundation
import SonanceCore

/// Spike S0.3a dials, tuned by ear on the device and persisted with `@AppStorage` ("vinyl.*").

/// Persisted by raw value: existing raw values ("ms5", "ms10", "system") must never change, so
/// values stored by older builds still decode; new choices get new raw values.
enum IOBufferChoice: String, CaseIterable, Identifiable, Sendable {
    case ms2_5 = "ms2.5"
    case ms5 = "ms5"
    case ms10 = "ms10"
    case system = "system"

    var id: String { rawValue }

    /// The choice of "Taratura" (`VinylScreen`), read before the player screen exists.
    static var stored: IOBufferChoice {
        UserDefaults.standard.string(forKey: "vinyl.ioBuffer").flatMap(IOBufferChoice.init(rawValue:)) ?? .ms2_5
    }

    /// Preferred IO buffer duration in seconds; `nil` = system default.
    var seconds: Double? {
        switch self {
        case .ms2_5: 0.0025
        case .ms5: 0.005
        case .ms10: 0.010
        case .system: nil
        }
    }

    var label: String {
        switch self {
        case .ms2_5: "2,5 ms"
        case .ms5: "5 ms"
        case .ms10: "10 ms"
        case .system: "sistema"
        }
    }
}

/// What drives the drawn angle while the hand is on the record.
enum DiscFollow: String, CaseIterable, Identifiable, Sendable {
    /// The audio playhead (SPEC 7.2), also under the finger: shows the audio trail.
    case audio
    /// The accumulated finger angle while the hand is on, then back to the playhead.
    case finger

    var id: String { rawValue }

    var label: String {
        switch self {
        case .audio: "audio"
        case .finger: "dito"
        }
    }
}

/// Laboratory pressings of the disc (Strumenti di misura → Taratura, `DiscModel.setLabFixture`, kept for the 5.4
/// measurements): a code-generated fixture or no cover (classic black). The product disc follows the track.
enum PressingChoice: String, CaseIterable, Identifiable, Sendable {
    case vivid
    case monochrome
    case gradient
    case white
    case black
    case classicBlack

    var id: String { rawValue }

    var fixture: PressingFixture? {
        switch self {
        case .vivid: .vivid
        case .monochrome: .monochrome
        case .gradient: .gradient
        case .white: .white
        case .black: .black
        case .classicBlack: nil
        }
    }

    var label: String {
        switch self {
        case .vivid: "vivace"
        case .monochrome: "monocromatica"
        case .gradient: "sfumata"
        case .white: "bianca"
        case .black: "nera"
        case .classicBlack: "nero classico (senza cover)"
        }
    }

    /// Invented title and artist for the label of each fixture (no real names, public repo); no cover gives
    /// the brand label. `side` is the localized "Lato A · 33⅓" line.
    func labelText(side: String) -> DiscLabelText {
        switch self {
        case .vivid: DiscLabelText(title: "Strade di sale", artist: "Le Gru Basse", side: side)
        case .monochrome: DiscLabelText(title: "Ottobre in vetro", artist: "Mira Calce", side: side)
        case .gradient: DiscLabelText(title: "Nove lune sopra la pianura", artist: "Orchestra Pianura", side: side)
        case .white: DiscLabelText(title: "Carta da zucchero", artist: "Teo Vanni", side: side)
        case .black: DiscLabelText(title: "Faro spento", artist: "Duo Argine", side: side)
        case .classicBlack: .brand(side: side)
        }
    }
}

struct VinylDials: Equatable, Sendable {
    var handLead = -0.5
    var flickThreshold = 2.5
    var flickDeceleration = 4.0
    var releaseTime = 0.2
    var predicted = false
    var tapStrategy: TapClassifier.Strategy = .deferred
    var ioBuffer: IOBufferChoice = .ms2_5
    var discFollows: DiscFollow = .audio

    /// One line for the HUD and the Diagnostics report (the pressing has its own line, `VinylLab.setPressing`).
    var summary: String {
        "handLead \(Self.number(handLead)) · flick \(Self.number(flickThreshold))x"
            + " decel \(Self.number(flickDeceleration))/s · rilascio \(Self.number(releaseTime)) s"
            + " · previsti \(predicted ? "sì" : "no") · tap \(tapStrategy == .deferred ? "differito" : "immediato")"
            + " · IO \(ioBuffer.label) · disco segue \(discFollows.label)"
    }

    private static func number(_ value: Double) -> String {
        let text = String(value)
        return text.hasSuffix(".0") ? String(text.dropLast(2)) : text
    }
}
