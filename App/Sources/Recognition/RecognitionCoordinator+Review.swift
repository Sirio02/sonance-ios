import Foundation
import SonanceCore
import SonanceData

/// The review actions of "Da rivedere" (ADR 0031 #8). Every action stores the track as `userConfirmed` in one store
/// transaction; "ricorda questa scelta" also stores a name alias, so the same file name never asks again. While a restore
/// waits for the next launch nothing is stored and the action fails: the database is about to be replaced (`RestoreGate`).
extension RecognitionCoordinator {
    /// The review list: inbox and "da verificare", newest first.
    func reviewItems(limit: Int = 200) async -> [TrackRecord] {
        guard let store: LibraryStore = libraryStore else { return [] }
        guard let page: TrackPage = try? await store.reviewTracks(after: nil, limit: limit) else { return [] }
        return page.rows
    }

    func candidates(trackID: Int64) async -> [StoredCandidate] {
        guard let store: LibraryStore = libraryStore else { return [] }
        return (try? await store.recognitionCandidates(trackID: trackID)) ?? []
    }

    /// One tap on a candidate.
    @discardableResult
    func confirm(trackID: Int64, candidate: StoredCandidate, remember: Bool) async -> Bool {
        guard !RestoreGate.isPending, let store: LibraryStore = libraryStore,
            let track: TrackRecord = try? await store.track(id: trackID)
        else { return false }
        let match: AppliedMatch = AppliedMatch(candidate, version: track.version)
        let kept: [StoredCandidate] = (try? await store.recognitionCandidates(trackID: trackID)) ?? []
        do {
            // Candidates come best first: the first one is the "one tap" of ADR 0035 #5b.
            let isTop: Bool = kept.first.map { (first: StoredCandidate) -> Bool in first == candidate } ?? true
            try await store.applyRecognition(
                trackID: trackID, state: .userConfirmed, match: match, candidates: kept,
                confirmation: isTop ? .topCandidate : .otherCandidate)
        } catch {
            return false
        }
        if remember { await rememberChoice(track: track, match: match) }
        refreshCounts()
        LibraryHost.shared.noteChange()  // a review edit shows at once, counts moved or not
        // A confirmed MusicBrainz match is as sure as an automatic accept: its album gets the cover (slice 4.5c).
        if candidate.catalogSource?.isMusicBrainz == true, let releaseGroup: String = candidate.releaseGroupMBID {
            fetchCoverForConfirmed(trackID: trackID, releaseGroup: releaseGroup)
        }
        return true
    }

    /// Artist and title typed by the user (album optional).
    @discardableResult
    func edit(trackID: Int64, artist: String, title: String, album: String?, remember: Bool) async -> Bool {
        let cleanArtist: String = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanTitle: String = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !RestoreGate.isPending, !cleanArtist.isEmpty, !cleanTitle.isEmpty,
            let store: LibraryStore = libraryStore,
            let track: TrackRecord = try? await store.track(id: trackID)
        else { return false }
        let cleanAlbum: String? = album.flatMap { (text: String) -> String? in
            let trimmed: String = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        let match: AppliedMatch = AppliedMatch(
            title: cleanTitle, version: track.version, artists: [ArtistCredit(name: cleanArtist, role: .primary)],
            albumTitle: cleanAlbum)
        do {
            try await store.applyRecognition(
                trackID: trackID, state: .userConfirmed, match: match, candidates: [], confirmation: .typed)
        } catch {
            return false
        }
        if remember { await rememberChoice(track: track, match: match) }
        refreshCounts()
        LibraryHost.shared.noteChange()  // a review edit shows at once, counts moved or not
        return true
    }

    /// "Modifica dati" on any track; `opened` is what the form showed at first. An untagged file of the same name takes the
    /// same data at the next import, instead of an older choice.
    /// `catalog`: the proposal of a new lookup the form was filled with; its recording and album ids, year and cover come along
    /// while title, artist and album are still its own.
    func correct(
        trackID: Int64, _ correction: TrackCorrection, opened: TrackCorrection, catalog: StoredCandidate? = nil
    ) async -> Bool {
        guard !RestoreGate.isPending, let store: LibraryStore = libraryStore,
            let track: TrackRecord = try? await store.correctTrack(
                trackID: trackID, correction, opened: opened, catalog: catalog)
        else {
            DiagLog.log("edit: track FAILED")
            return false
        }
        var album: AlbumRecord? = nil
        if let albumID: Int64 = track.albumID { album = try? await store.album(id: albumID) }
        let match: AppliedMatch = AppliedMatch(
            title: track.title, version: track.version,
            artists: track.artists.map { (artist: TrackArtist) -> ArtistCredit in
                ArtistCredit(name: artist.name, role: artist.role)
            },
            albumTitle: track.albumTitle, albumArtist: album?.albumArtistName, recordingMBID: track.recordingMBID,
            releaseGroupMBID: track.releaseGroupMBID)
        await rememberChoice(track: track, match: match)
        if let catalog, catalog.catalogSource?.isMusicBrainz == true, let group: String = catalog.releaseGroupMBID,
            track.releaseGroupMBID == group {
            fetchCoverForConfirmed(trackID: trackID, releaseGroup: group)
        }
        DiagLog.log("edit: track saved")  // never the names: the log is shared too
        LyricsLibrary.shared.noteCorrection()
        refreshCounts()
        LibraryHost.shared.noteChange()
        return true
    }

    /// Number of other tracks "applica alla cartella" would change for `trackID` (0 when it has no folder).
    func folderSiblingCount(trackID: Int64) async -> Int {
        return await folderSiblings(of: trackID).count
    }

    /// "Applica alla cartella": the artist (and album) on every pending, inbox or "da verificare" track of the same
    /// import folder. The track being reviewed takes the typed `title` when there is one; every other track's title
    /// comes from its own file name (the part after the artist when the name starts with it, otherwise its current
    /// title). Returns the number of tracks changed.
    @discardableResult
    func applyToFolder(trackID: Int64, artist: String, title: String? = nil, album: String?) async -> Int {
        let cleanArtist: String = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !RestoreGate.isPending, !cleanArtist.isEmpty, let store: LibraryStore = libraryStore else { return 0 }
        let cleanAlbum: String? = album.flatMap { (text: String) -> String? in
            let trimmed: String = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        var siblings: [TrackRecord] = await folderSiblings(of: trackID)
        if let own: TrackRecord = try? await store.track(id: trackID) { siblings.insert(own, at: 0) }
        let parser: NameParser = NameParser()
        let artistKey: String = NameFold.fold(cleanArtist)
        var changed: Int = 0
        let typedTitle: String = (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        for track: TrackRecord in siblings {
            var title: String = track.title
            if track.id == trackID && !typedTitle.isEmpty {
                title = typedTitle
            } else if let sourceName: String = track.sourceName {
                let name: ParsedName = parser.parse(ImportTagText.baseName(ofFileName: sourceName))
                if let split: NameSplit = name.splitPairs.first(where: { (pair: NameSplit) -> Bool in
                    NameFold.fold(pair.artist) == artistKey
                }) {
                    title = split.title
                }
            }
            let match: AppliedMatch = AppliedMatch(
                title: title, version: track.version, artists: [ArtistCredit(name: cleanArtist, role: .primary)],
                albumTitle: cleanAlbum)
            if (try? await store.applyRecognition(
                trackID: track.id, state: .userConfirmed, match: match, candidates: [], confirmation: .folder)) != nil
            {
                changed += 1
            }
        }
        refreshCounts()
        LibraryHost.shared.noteChange()  // a review edit shows at once, counts moved or not
        return changed
    }

    // MARK: - Private

    private func folderSiblings(of trackID: Int64) async -> [TrackRecord] {
        guard let store: LibraryStore = libraryStore,
            let track: TrackRecord = try? await store.track(id: trackID),
            let folder: String = track.sourceFolder
        else { return [] }
        let tracks: [TrackRecord] = (try? await store.tracks(
            inSourceFolder: folder, states: [.pending, .inbox, .toVerify])) ?? []
        return tracks.filter { (other: TrackRecord) -> Bool in other.id != trackID }
    }

    /// Stores the alias of the track's cleaned file name ("ricorda questa scelta").
    private func rememberChoice(track: TrackRecord, match: AppliedMatch) async {
        guard let store: LibraryStore = libraryStore, let sourceName: String = track.sourceName else { return }
        let name: ParsedName = NameParser().parse(ImportTagText.baseName(ofFileName: sourceName))
        // Same rule as the recognizer: a name with no artist ("01 - Intro") is too generic to remember.
        guard !name.splitPairs.isEmpty else { return }
        let key: String = name.aliasKey  // the whole version bracket stays in it: two remixers, two names
        guard !key.isEmpty, let primary: ArtistCredit = match.artists.first else { return }
        let alias: NameAlias = NameAlias(
            nameKey: key, artist: primary.name,
            allArtists: match.artists.map { (credit: ArtistCredit) -> String in credit.name }, title: match.title,
            version: match.version, album: match.albumTitle, albumArtist: match.albumArtist,
            recordingMBID: match.recordingMBID, releaseGroupMBID: match.releaseGroupMBID,
            createdAt: LibraryClock.nowMilliseconds(),
            roles: match.artists.map { (credit: ArtistCredit) -> ArtistRole in credit.role })
        _ = try? await store.saveAlias(alias)
    }
}
