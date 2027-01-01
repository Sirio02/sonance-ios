import Foundation
import SonanceServices

/// The words of the search on YouTube.
enum VideoSearchWords {
    static func left(_ count: Int) -> String {
        return count == 1
            ? String(localized: "1 ricerca rimasta oggi") : String(localized: "\(count) ricerche rimaste oggi")
    }

    /// "oggi alle 09:00" or "domani alle 09:00": the searches come back during the morning.
    static func comeBack(_ next: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        let time: String = next.formatted(
            Date.FormatStyle(date: .omitted, time: .shortened, locale: Locale(identifier: "it_IT"), calendar: calendar,
                             timeZone: calendar.timeZone))
        return calendar.isDate(next, inSameDayAs: now)
            ? String(localized: "oggi alle \(time)") : String(localized: "domani alle \(time)")
    }

    static func problem(_ failure: VideoSearchError) -> String {
        switch failure {
        case .offline:
            return String(localized: "Non c'è connessione. Questa ricerca non è stata contata.")
        case .busy, .cancelled:
            return String(localized: "YouTube non risponde. Riprova tra poco.")
        case .dayIsOver:
            return String(localized: "Le ricerche di oggi sono finite.")
        case .wrongKey:
            return String(localized: "Google non riconosce più la tua chiave.")
        case .notAllowed:
            return String(localized: "Google rifiuta la chiave: nel suo progetto deve essere attiva «YouTube Data API v3».")
        case .badAnswer:
            return String(localized: "Risposta non leggibile. Se la rete chiede un accesso, aprila prima in Safari.")
        }
    }

    /// "Cielo del Nord · 3:58".
    static func detail(_ hit: VideoHit) -> String {
        let length: String?
        switch hit.length {
        case .seconds(let seconds):
            let style: Duration.TimeFormatStyle.Pattern = seconds >= 3_600 ? .hourMinuteSecond : .minuteSecond
            length = Duration.seconds(seconds).formatted(.time(pattern: style))
        case .live: length = String(localized: "in diretta")
        case .none: length = nil
        }
        return [hit.channel, length ?? ""].filter { (part: String) -> Bool in !part.isEmpty }.joined(separator: " · ")
    }
}
