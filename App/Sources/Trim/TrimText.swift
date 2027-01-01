import Foundation
import SonanceCore

/// The words of the page "Taglia".
@MainActor
enum TrimText {
    /// "21 secondi in meno di 4:12", and the same in fewer letters. The seconds are those between the two lengths as they are
    /// shown.
    static func shorter(_ trim: TrackTrim, fileMs: Int) -> (long: String, short: String) {
        let played: Int = trim.playedMs(fileMs: fileMs)
        let whole: String = LibraryText.duration(ms: fileMs)
        let seconds: Int = fileMs / 1_000 - played / 1_000
        let long: String
        let short: String
        if seconds >= 60 {
            long = LibraryText.duration(ms: seconds * 1_000)
            short = long
        } else if seconds > 0 {
            long = String(localized: "\(seconds) secondi")
            short = String(localized: "\(seconds) s")
        } else {
            long = tenths((fileMs - played) / TrackTrim.stepMs)
            short = long
        }
        return (
            long: UnitText.glued(String(localized: "\(long) in meno di \(whole)")),
            short: UnitText.glued(String(localized: "\(short) in meno di \(whole)"))
        )
    }

    /// Whole seconds a cut takes away.
    static func seconds(cutBy trim: TrackTrim, fileMs: Int) -> Int {
        return Int((Double(fileMs - trim.playedMs(fileMs: fileMs)) / 1_000).rounded())
    }

    /// "3 minuti e 55 secondi, 9 decimi".
    static func spoken(ms: Int) -> String {
        let time: String = PlayerTime.spoken(Double(ms / 1_000))
        let rest: Int = ms / 100 % 10
        return rest == 0 ? time : time + ", " + tenths(rest)
    }

    private static func tenths(_ count: Int) -> String { String(localized: "\(count) decimi") }
}
