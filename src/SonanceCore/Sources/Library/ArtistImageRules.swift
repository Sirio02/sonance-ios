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

    /// - Parameters:
    ///   - answer: nil when nothing was ever asked.
    ///   - askedAt: when the question was asked, ms.
    ///   - evidenceChangedAt: when the recognized tracks of the artist last changed; nil when there are none, and
    ///     then there is nothing to ask with.
    public static func needsLookup(answer: Answer?, askedAt: Int64?, evidenceChangedAt: Int64?, now: Int64) -> Bool {
        guard let evidence: Int64 = evidenceChangedAt else { return false }
        guard let answer: Answer = answer, let askedAt: Int64 = askedAt else { return true }
        // A clock set back must not freeze the answer for good.
        if askedAt > now + dayMs { return true }
        switch answer {
        case .found(let fileExists): return !fileExists || now - askedAt >= foundLifetimeMs
        case .noImage: return now - askedAt >= missLifetimeMs
        case .unidentified: return evidence >= askedAt || now - askedAt >= missLifetimeMs
        }
    }
}
