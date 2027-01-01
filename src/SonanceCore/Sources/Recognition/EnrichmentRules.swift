// Pure rules of the enrichment of tagged tracks (ADR 0034 #5): which release of a recording gives a tagged track its
// album and cover. No Foundation; nothing here carries a file path.

/// The album data an enrichment may fill, from one release of the matched recording.
public struct EnrichmentRelease: Sendable, Equatable {
    public var title: String
    public var albumArtist: String?
    public var releaseGroupID: String?
    public var year: Int?

    public init(title: String, albumArtist: String? = nil, releaseGroupID: String? = nil, year: Int? = nil) {
        self.title = title
        self.albumArtist = albumArtist
        self.releaseGroupID = releaseGroupID
        self.year = year
    }
}

public enum EnrichmentRules {
    /// The release that fits a tagged track:
    /// - the track has an album tag: the recording's release whose folded title equals it, with a release group (the
    ///   cover key); none → nil (a cover of another album would be wrong);
    /// - no album tag: the release of the best prior (`CatalogEntry.albumTitle`, the one the scorer used).
    public static func release(for entry: CatalogEntry, tagAlbum: String?) -> EnrichmentRelease? {
        let wanted: String = NameFold.fold(tagAlbum ?? "")
        if !wanted.isEmpty {
            for release: CatalogRelease in entry.releases where NameFold.fold(release.title) == wanted {
                guard let group: String = release.releaseGroupID, !group.isEmpty else { continue }
                return EnrichmentRelease(
                    title: release.title, albumArtist: release.albumArtist, releaseGroupID: group, year: release.year)
            }
            return nil
        }
        guard let title: String = entry.albumTitle, !NameFold.fold(title).isEmpty else { return nil }
        return EnrichmentRelease(
            title: title, albumArtist: entry.albumArtist, releaseGroupID: entry.releaseGroupID, year: entry.year)
    }

    /// The name a tagged track is scored with: "artist - title", the shape `NameParser` reads best.
    public static func scoringName(title: String, artist: String) -> String {
        let cleanArtist: String = artist.trimmingSpaces
        let cleanTitle: String = title.trimmingSpaces
        if cleanArtist.isEmpty { return cleanTitle }
        return cleanArtist + " - " + cleanTitle
    }
}

private extension String {
    var trimmingSpaces: String {
        var scalars: [Unicode.Scalar] = Array(unicodeScalars)
        while let first: Unicode.Scalar = scalars.first, first == " " || first == "\t" { scalars.removeFirst() }
        while let last: Unicode.Scalar = scalars.last, last == " " || last == "\t" { scalars.removeLast() }
        var result: String = ""
        result.unicodeScalars.append(contentsOf: scalars)
        return result
    }
}
