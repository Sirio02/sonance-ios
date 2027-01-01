import Foundation

/// When an artist's photo is looked for (slice 6.2, ADR 0045). Pure.
public enum ArtistImageRules {
    static let dayMs: Int64 = 86_400_000
    static let foundLifetimeMs: Int64 = 90 * dayMs
    static let missLifetimeMs: Int64 = 30 * dayMs

    /// The last answer about an artist.
    public enum Answer: Sendable, Equatable {
        /// `fileExists`: the photo is still on the device (a restored backup brings the row, not the file).
        case found(fileExists: Bool)
        case noImage
        /// No recognized track or album named the artist.
        case unidentified
    }

    private static let articles: Set<String> = ["the", "i", "gli", "le", "il", "la", "lo"]

    /// The same artist under another spelling (case, accents, "&" for "and", "Beatles" for "The Beatles"): the user's photo
    /// follows the name. Never a longer name or one letter apart: that may be somebody else ("Giorgio" and "Giorgia").
    public static func isSpelling(_ name: String, of other: String) -> Bool {
        let words: [String] = nameWords(name)
        return !words.isEmpty && words == nameWords(other)
    }

    private static func nameWords(_ name: String) -> [String] {
        let words: [String] = GuestBracket.matchKey(name).split(separator: " ").map { (word: Substring) -> String in String(word) }
        guard words.count > 1, let first: String = words.first, articles.contains(first) else { return words }
        return Array(words.dropFirst())
    }

    public enum Need: Sendable, Equatable {
        case nothing
        /// The tracks changed: is it still the same artist? (a corrected match must not leave a namesake's photo)
        case identity
        case everything
    }

    /// - Parameters:
    ///   - answer: nil when nothing was ever asked.
    ///   - askedAt: when the photo was asked for, ms.
    ///   - identifiedAt: when the artist was last identified, ms.
    ///   - evidenceChangedAt: when the recognized tracks of the artist last changed; nil when there are none, and
    ///     then there is nothing to ask with.
    public static func need(
        answer: Answer?, askedAt: Int64?, identifiedAt: Int64?, evidenceChangedAt: Int64?, now: Int64
    ) -> Need {
        guard let evidence: Int64 = evidenceChangedAt else { return .nothing }
        guard let answer: Answer = answer, let askedAt: Int64 = askedAt else { return .everything }
        // A clock set back must not freeze the answer for good.
        if askedAt > now + dayMs { return .everything }
        let changed: Bool = evidence >= (identifiedAt ?? askedAt)
        switch answer {
        case .found(let fileExists):
            if !fileExists || now - askedAt >= foundLifetimeMs { return .everything }
        case .noImage:
            if now - askedAt >= missLifetimeMs { return .everything }
        case .unidentified:
            return changed || now - askedAt >= missLifetimeMs ? .everything : .nothing
        }
        return changed ? .identity : .nothing
    }
}
