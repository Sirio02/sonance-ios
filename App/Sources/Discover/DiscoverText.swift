import Foundation
import SonanceCore
import SwiftUI

/// The words of "Scopri". Titles and artists are data and are never looked up in the string catalog.
@MainActor
enum DiscoverText {
    static func genre(_ genre: DiscoverGenre) -> LocalizedStringKey {
        switch genre {
        case .hipHop: return "Hip hop"
        case .jazz: return "Jazz"
        case .funkSoul: return "Funk e soul"
        case .reggaeDub: return "Reggae e dub"
        case .ambient: return "Ambient"
        case .electronic: return "Elettronica"
        case .techno: return "Techno"
        case .house: return "House"
        case .rock: return "Rock"
        case .indie: return "Indie"
        case .punk: return "Punk"
        case .folk: return "Folk"
        case .loFi: return "Lo-fi"
        case .world: return "Musiche dal mondo"
        case .classical: return "Classica"
        case .experimental: return "Sperimentale"
        }
    }

    static func problem(_ problem: DiscoverProblem) -> LocalizedStringKey {
        switch problem {
        case .nothing: return "Nessun disco trovato."
        case .busy: return "L'archivio è occupato o troppo lento."
        case .offline: return "Sei offline. Scopri torna quando c'è la rete."
        }
    }

    /// The same sentences for VoiceOver announcements.
    static func spoken(_ problem: DiscoverProblem) -> String {
        switch problem {
        case .nothing: return String(localized: "Nessun disco trovato.")
        case .busy: return String(localized: "L'archivio è occupato o troppo lento.")
        case .offline: return String(localized: "Sei offline. Scopri torna quando c'è la rete.")
        }
    }

    /// "12 brani · 48 min · 93 MB": each part only when it is known.
    static func facts(_ record: DiscoverRecord, spoken: Bool) -> String {
        var parts: [String] = [LibraryText.trackCount(record.tracks.count)]
        if let seconds: Double = record.totalSeconds, seconds > 0 {
            parts.append(LibraryText.total(ms: Int((seconds * 1000).rounded())))
        }
        if record.tracks.allSatisfy({ (track: DiscoverTrack) -> Bool in track.bytes > 0 }) {
            parts.append(record.totalBytes.formatted(.byteCount(style: .file)))
        }
        return parts.joined(separator: spoken ? ", " : " · ")
    }
}
