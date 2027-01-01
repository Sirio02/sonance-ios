import Foundation
import Observation
import SonanceCore
import SonanceData
import SonanceServices

/// The lyrics kept in the library (slice 6.3, ADR 0046): which tracks have words (the mark in the lists, an observed
/// set, so a new text redraws the marks and never reloads a list), and the lookup on LRCLIB, asked only by the open
/// lyrics. Same queue as the recognizer. Logs carry counts only, never a title or a line.
@MainActor
@Observable
final class LyricsLibrary {
    static let shared: LyricsLibrary = LyricsLibrary()

    private(set) var withWords: Set<Int64> = []
    /// Grows when the user edits a track: open lyrics are checked again.
    private(set) var corrections: Int = 0
    @ObservationIgnored private var store: LibraryStore?
    @ObservationIgnored private var provider: LyricsProvider?
    /// The Diagnostics line.
    @ObservationIgnored private(set) var summary: String = "Testi: –"

    /// Called once, when the library is open.
    func configure(store: LibraryStore, queue: ProviderQueue) {
        guard LibraryDemo.mode == nil else { return }
        self.store = store
        self.provider = LyricsProvider(queue: queue)
        Task { await reload() }
    }

    /// Reads the marks again: also after a library change (a deleted track's ID may come back on another one).
    func reload() async {
        guard let store: LibraryStore = store else { return }
        if let stored: Set<Int64> = try? await store.trackIDsWithLyrics(), stored != withWords { withWords = stored }
        guard let counts: [LyricsKind: Int] = try? await store.lyricsCounts() else { return }
        summary = "Testi: \(counts[.synced] ?? 0) sincronizzati · \(counts[.plain] ?? 0) semplici"
            + " · \(counts[.instrumental] ?? 0) strumentali · \(counts[.missing] ?? 0) non trovati"
    }

    /// These tracks left the library: the marks go now, `reload` comes later.
    func forget(_ trackIDs: Set<Int64>) {
        if !withWords.isDisjoint(with: trackIDs) { withWords.subtract(trackIDs) }
    }

    func noteCorrection() { corrections &+= 1 }

    func hasWords(_ trackID: Int64) -> Bool {
        if LibraryDemo.mode != nil { return LibraryDemo.lyrics(trackID: trackID)?.kind.hasText ?? false }
        return withWords.contains(trackID)
    }

    /// What is known of this track's words; nil also when they were found for another song, before a correction.
    func stored(_ trackID: Int64) async -> TrackLyricsRecord? {
        if LibraryDemo.mode != nil { return LibraryDemo.lyrics(trackID: trackID) }
        guard let record: TrackLyricsRecord = try? await store?.lyrics(trackID: trackID) else { return nil }
        guard record.song != nil, let track: TrackRecord = try? await store?.track(id: trackID) else { return record }
        return LyricsSong.isSame(record.song, Self.song(of: track)) ? record : nil
    }

    private static func artists(of track: TrackRecord) -> [String] {
        return track.artists.filter { (artist: TrackArtist) -> Bool in artist.role != .producer }
            .sorted { (a: TrackArtist, b: TrackArtist) -> Bool in a.position < b.position }
            .map { (artist: TrackArtist) -> String in artist.name }
    }

    private static func song(of track: TrackRecord) -> String {
        return LyricsSong.key(title: track.title, version: track.version, artist: artists(of: track).first ?? "")
    }

    /// It is time to ask LRCLIB about this track (`record`: what is stored now).
    func needsLookup(_ trackID: Int64, record: TrackLyricsRecord?) async -> Bool {
        guard LibraryDemo.mode == nil, let track: TrackRecord = try? await store?.track(id: trackID) else { return false }
        return LyricsRules.needsLookup(
            kind: record?.kind, askedAt: record?.askedAt, trackChangedAt: track.updatedAt,
            now: LibraryClock.nowMilliseconds())
    }

    enum LookupResult: Sendable, Equatable {
        /// An answer was stored (a miss too).
        case stored
        /// The title is still the name of the file: names of files are never sent.
        case unrecognized
        /// Busy or offline.
        case later
    }

    /// Asks LRCLIB and stores the answer, unless it is worse than the text already here. Cancelled with the caller's task: nothing is written then.
    func lookup(_ trackID: Int64, priority: ProviderQueue.Priority) async -> LookupResult {
        guard RecognitionSettings.current().useLyrics else { return .later }
        let askedAt: Int64 = LibraryClock.nowMilliseconds()  // before the track is read: a later change asks again
        guard !RestoreGate.isPending, let store: LibraryStore = store, let provider: LyricsProvider = provider,
            let track: TrackRecord = try? await store.track(id: trackID)
        else { return .later }
        switch track.recognition {
        case .pending, .inbox: return .unrecognized
        default: break
        }
        let outcome: LyricsLookupOutcome = await provider.lookup(
            title: track.title, version: track.version, artists: Self.artists(of: track), album: track.albumTitle,
            durationMs: track.durationMs, priority: priority)
        // A restore may have started meanwhile: the database is about to be replaced.
        if Task.isCancelled || RestoreGate.isPending { return .later }
        let kind: LyricsKind
        var synced: String? = nil
        var plain: String? = nil
        var storedAt: Int64 = askedAt
        switch outcome {
        case .retryLater:
            DiagLog.log("lyrics: later")
            return .later
        case .notFound: kind = .missing
        case .instrumental: kind = .instrumental
        case .plain(let text, let isFinal):
            kind = .plain
            plain = text
            // As if asked long ago: the timed text was not looked for, so the next opening does.
            if !isFinal { storedAt = 0 }
        case .synced(let lrc, let text):
            kind = .synced
            synced = lrc
            plain = text
        }
        do {
            try await store.storeLyrics(
                trackID: trackID, kind: kind, synced: synced, plain: plain, askedAt: storedAt, song: Self.song(of: track))
            DiagLog.log("lyrics: \(kind)")
            await reload()
            return .stored
        } catch {
            DiagLog.log("lyrics: write FAILED (\((error as NSError).code))")
            return .later
        }
    }

    /// "Rimuovi testo": a wrong text goes, and is not looked for again unless the user asks.
    func remove(_ trackID: Int64) async {
        do {
            let track: TrackRecord? = try await store?.track(id: trackID)
            try await store?.storeLyrics(
                trackID: trackID, kind: .removed, synced: nil, plain: nil, askedAt: LibraryClock.nowMilliseconds(),
                song: track.map { (track: TrackRecord) -> String in Self.song(of: track) })
        } catch {
            DiagLog.log("lyrics: write FAILED (\((error as NSError).code))")
        }
        await reload()
    }

    func setOffset(_ trackID: Int64, milliseconds: Int) async {
        do {
            try await store?.setLyricsOffset(trackID: trackID, milliseconds: milliseconds)
        } catch {
            DiagLog.log("lyrics: write FAILED (\((error as NSError).code))")
        }
    }
}
