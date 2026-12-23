import Foundation
import SonanceCore

/// The words of the mood trial.
enum MoodText {
    static func title(_ group: MoodGroup) -> String {
        switch group {
        case .calm: return String(localized: "Calma")
        case .night: return String(localized: "Notte")
        case .slow: return String(localized: "Lente")
        case .moving: return String(localized: "In movimento")
        case .energy: return String(localized: "Energia")
        case .power: return String(localized: "Potenza")
        }
    }

    /// What should be heard in it: the question the person answers.
    static func description(_ group: MoodGroup) -> String {
        switch group {
        case .calm: return String(localized: "Piano e luminose: voce e chitarra, acustica.")
        case .night: return String(localized: "Piano e scure: per la sera tardi.")
        case .slow: return String(localized: "A mezza forza, lente o senza un ritmo regolare.")
        case .moving: return String(localized: "A mezza forza, ma svelte: per camminare.")
        case .energy: return String(localized: "Forti e brillanti: per ballare o correre.")
        case .power: return String(localized: "Forti e scure: bassi e suono pieno.")
        }
    }

    // MARK: Numbers

    private static func whole(_ value: Double) -> String {
        return value.formatted(.number.precision(.fractionLength(0)))
    }

    private static func tenths(_ value: Double) -> String {
        return value.formatted(.number.precision(.fractionLength(1)))
    }

    /// "-12 dB · 2,1 kHz · 120 BPM"
    static func numbers(energyDB: Double, brightnessHz: Double, tempo: Double?) -> String {
        let beat: String = tempo.map { (bpm: Double) -> String in whole(bpm) + " BPM" }
            ?? String(localized: "nessun tempo")
        return whole(energyDB) + " dB · " + tenths(brightnessHz / 1_000) + " kHz · " + beat
    }

    static func numbers(_ features: MoodFeatures) -> String {
        return numbers(energyDB: features.energyDB, brightnessHz: features.brightnessHz, tempo: features.tempo)
    }

    /// The same for VoiceOver.
    static func spoken(_ features: MoodFeatures) -> String {
        let level: String = whole(features.energyDB)
        let brightness: String = tenths(features.brightnessHz / 1_000)
        let sound: String = String(localized: "energia \(level) decibel, luminosità \(brightness) chilohertz")
        guard let bpm: Double = features.tempo else { return sound + ", " + String(localized: "nessun tempo") }
        let beat: String = whole(bpm)
        return sound + ", " + String(localized: "\(beat) battiti al minuto")
    }

    /// The means of a group; nil when it is empty.
    static func means(_ result: MoodGroupResult) -> String? {
        guard let energy: Double = result.energyDB, let brightness: Double = result.brightnessHz else { return nil }
        return numbers(energyDB: energy, brightnessHz: brightness, tempo: result.tempo)
    }

    /// "Circa 0,6 s a brano · ancora 12 min"
    static func pace(secondsPerTrack: Double, pending: Int) -> String {
        let each: String = String(localized: "Circa \(tenths(secondsPerTrack)) s a brano")
        if pending == 0 { return each }
        let minutes: Int = max(1, Int((secondsPerTrack * Double(pending) / 60).rounded(.up)))
        return each + " · " + String(localized: "ancora \(minutes) min")
    }

    // MARK: Report

    /// Two lines for the Diagnostics report: Italian like the rest of it, counts and means, no titles.
    static func report(_ digest: MoodMeasurement.Digest, total: Int, unreadable: Int) -> String {
        let pace: String = digest.secondsPerTrack.map { (seconds: Double) -> String in
            " · " + seconds.formatted(.number.precision(.fractionLength(2))) + " s a brano"
        } ?? ""
        let groups: [String] = digest.groups.map { (group: MoodMeasurement.Group) -> String in
            let means: String = MoodText.means(group.result).map { (text: String) -> String in " (" + text + ")" } ?? ""
            return title(group.result.group) + " \(group.tracks.count)" + means
        }
        return "Misura del mood: \(digest.measured) di \(total) · senza tempo \(digest.withoutTempo)"
            + " · non leggibili \(unreadable)" + pace + "\n  " + groups.joined(separator: " | ")
    }
}
