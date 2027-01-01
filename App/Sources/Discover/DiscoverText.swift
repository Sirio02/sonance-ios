import Foundation
import SonanceCore
import SwiftUI

/// The words of "Scopri". Titles and artists are data and are never looked up in the string catalog.
@MainActor
enum DiscoverText {
    static func genre(_ genre: DiscoverGenre) -> String {
        switch genre {
        case .hipHop: return String(localized: "Hip hop")
        case .jazz: return String(localized: "Jazz")
        case .funkSoul: return String(localized: "Funk e soul")
        case .reggaeDub: return String(localized: "Reggae e dub")
        case .ambient: return String(localized: "Ambient")
        case .electronic: return String(localized: "Elettronica")
        case .techno: return String(localized: "Techno")
        case .house: return String(localized: "House")
        case .rock: return String(localized: "Rock")
        case .indie: return String(localized: "Indie")
        case .punk: return String(localized: "Punk")
        case .folk: return String(localized: "Folk")
        case .loFi: return String(localized: "Lo-fi")
        case .world: return String(localized: "Musiche dal mondo")
        case .classical: return String(localized: "Classica")
        case .experimental: return String(localized: "Sperimentale")
        }
    }

    /// The genre whose shelf has this name, when the site's own words for it are others: "Jazz" is searched as it is, in
    /// titles and authors too.
    static func genre(named text: String) -> DiscoverGenre? {
        let wanted: String = NameFold.fold(text)
        guard !wanted.isEmpty else { return nil }
        return DiscoverGenre.allCases.first { (each: DiscoverGenre) -> Bool in
            NameFold.fold(genre(each)) == wanted
                && !each.subjects.contains { (subject: String) -> Bool in NameFold.fold(subject) == wanted }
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
