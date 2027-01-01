import CryptoKit
import Foundation
import SonanceCore
import SonanceData

/// One file of the import queue (ADR 0030 #8): probe, dedup, stage, validate, tags, move, insert, palette and cover.
/// Split from `Importer.swift`; the state lives in the actor.
extension Importer {
    // MARK: - One file

    func process(_ item: ImportItemRecord, source: any ImportSource) async throws -> ItemOutcome {
        guard let url: URL = source.fileURL(forRelativePath: item.relativePath) else {
            return ItemOutcome.failed(.unreadable)
        }
        let fileName: String = ImportPath.fileName(of: item.relativePath)
        let ext: String = ImportIO.safeExtension(ImportCandidate.fileExtension(of: fileName))

        // 1. Size, emptiness and the partial key: 2 MiB of reading at most.
        let probed: StepResult<PartialKey> = await ImportWorker.probe(url)
        let key: PartialKey
        switch probed {
        case .value(let found): key = found
        case .failed(let reason): return ItemOutcome.failed(reason)
        case .cancelled: return ItemOutcome.cancelled
        case .storage(let fault): throw ImportPipelineError.storage(fault)
        }
        // A Documents file whose size is not the one listed is still being copied (iTunes): leave it for the next scan.
        let watchesGrowth: Bool = source.kind == .documentsInbox
        if watchesGrowth && key.size != item.byteSize { return ItemOutcome.deferred }

        // 2. A partial match is confirmed by the full hash before the file counts as a duplicate.
        let candidates: [TrackRecord] = try await store.tracks(partialKey: key)
        if !candidates.isEmpty {
            let hashed: StepResult<String> = await ImportWorker.fullDigest(url)
            switch hashed {
            case .value(let digest):
                if let match: TrackRecord = candidates.first(where: { (track: TrackRecord) -> Bool in track.contentHash == digest }) {
                    // The track is known; if its audio file is gone (a backup restored without audio) the bytes are
                    // copied back in instead (ADR 0033 #4).
                    if missingAudioURL(of: match) != nil {
                        return try await relink(match, from: url)
                    }
                    return ItemOutcome.duplicate(trackID: match.id)
                }
            case .failed(let reason): return ItemOutcome.failed(reason)
            case .cancelled: return ItemOutcome.cancelled
            case .storage(let fault): throw ImportPipelineError.storage(fault)
            }
        }

        // 3. Copy to Staging, hashing in the same pass.
        let stagingURL: URL = layout.stagingDirectory.appending(path: "\(UUID().uuidString).\(ext)", directoryHint: .notDirectory)
        defer { try? FileManager.default.removeItem(at: stagingURL) }  // gone already after a successful move
        let staged: StepResult<StagedFile> = await ImportWorker.stage(from: url, to: stagingURL)
        let file: StagedFile
        switch staged {
        case .value(let copied): file = copied
        case .failed(let reason): return ItemOutcome.failed(reason)
        case .cancelled: return ItemOutcome.cancelled
        case .storage(let fault): throw ImportPipelineError.storage(fault)
        }
        if file.byteSize == 0 { return ItemOutcome.failed(.empty) }
        if watchesGrowth && file.byteSize != key.size { return ItemOutcome.deferred }
        if let existing: TrackRecord = try await store.track(contentHash: file.digest) {
            if missingAudioURL(of: existing) != nil {
                return try placeRelinked(existing, stagedAt: stagingURL, byteSize: file.byteSize)
            }
            return ItemOutcome.duplicate(trackID: existing.id)
        }

        // 4. The decoder must open it, it must not be protected, and its tail must decode.
        let validation: ValidationOutcome = await ImportWorker.validate(stagingURL)
        let facts: AudioFacts
        switch validation {
        case .valid(let found): facts = found
        case .invalid(let reason): return ItemOutcome.failed(reason)
        }

        // 5. Tags and cover.
        var tags: TagSet = await ImportWorker.readTags(stagingURL)
        let known: ImportRecordFacts? = source.recordFacts(forRelativePath: item.relativePath)
        if let known: ImportRecordFacts = known { tags = known.applied(to: tags) }
        if Task.isCancelled { return ItemOutcome.cancelled }

        // 6. Into the library under its hash. A file of that name that is already there is an earlier, interrupted
        //    import of the same bytes: it is kept.
        let manager: FileManager = FileManager.default
        let destination: URL = layout.audioURL(contentHash: file.digest, fileExtension: ext)
        var placed: Bool = false
        // A new date first: the clean-up of the files without a track (`LibraryStorage`) leaves recent ones alone.
        try? manager.setAttributes([.modificationDate: Date()], ofItemAtPath: destination.path(percentEncoded: false))
        if !manager.fileExists(atPath: destination.path(percentEncoded: false)) {
            do {
                try manager.moveItem(at: stagingURL, to: destination)
                placed = true
            } catch {
                throw ImportPipelineError.storage(StorageFault(step: "move", error))
            }
        }
        LibraryLayout.excludeFromBackup(destination)

        // 7. The track and its item, in one transaction: a crash can never leave a stored track with a queued item.
        // "Modifica per cartella" (ADR 0031 #8): the folder inside its batch, so two imports that both hold an
        // "Album/" folder stay apart. Picked and opened files have no meaningful folder.
        var sourceFolder: String? = nil
        if source.kind == .folder || source.kind == .documentsInbox {
            sourceFolder = "\(item.batchID)/" + ImportPath.folder(of: item.relativePath)
        }
        let new: NewTrack = Importer.makeTrack(
            tags: tags, facts: facts, file: file, extension: ext, fileName: fileName, partialKey: key,
            sourceFolder: sourceFolder, origin: known?.origin)
        let tagged: Bool = ImportTagText.clean(tags.albumArtist) != nil
        let record: TrackRecord
        do {
            record = try await store.importTrack(new, itemID: item.id, albumArtistTagged: tagged)
        } catch LibraryError.duplicate(let existingID) {
            if placed { try? manager.removeItem(at: destination) }
            return ItemOutcome.duplicate(trackID: existingID)
        } catch {
            if placed { try? manager.removeItem(at: destination) }
            throw error
        }
        // The file found there belonged to a track that was being deleted, and went with it: the copy just made takes its place.
        // From here on nobody deletes it, it has a track.
        if !placed && !manager.fileExists(atPath: destination.path(percentEncoded: false)) {
            do {
                try manager.moveItem(at: stagingURL, to: destination)
                LibraryLayout.excludeFromBackup(destination)
            } catch {
                DiagLog.log("import: file not put back (\((error as NSError).code))")
            }
        }

        // 8. The pressing palette of the album, once per album and batch. A failure only costs the palette (the disc
        //    falls back to the default pressing): it is counted, never thrown, and never stops the import.
        if let albumID: Int64 = record.albumID, !paletteDone.contains(albumID), let cover: TagArtwork = tags.artwork {
            if let palette: PressingPalette = await ImportWorker.palette(fromCover: cover.bytes) {
                do {
                    try await store.setPalette(albumID: albumID, palette)
                    paletteDone.insert(albumID)
                } catch {
                    paletteFailures += 1
                }
            }
        }
        // 9. The album cover file (ADR 0032 #5), once per album: only when the album has none yet. A failure only
        //    costs the thumbnail (the lists draw the blank pressing).
        if let albumID: Int64 = record.albumID, !coverDone.contains(albumID), let cover: TagArtwork = tags.artwork {
            // Done once the album has a cover; a bad image lets the album's next track try its own.
            if await saveCover(cover.bytes, albumID: albumID) { coverDone.insert(albumID) }
        }
        return ItemOutcome.imported(bytes: file.byteSize)
    }

    // MARK: - Relink (ADR 0033 #4)

    /// Where the audio file of `track` belongs when that file is missing on disk; nil when it is there, or when the
    /// stored hash or extension is not what the import writes (a damaged or foreign database never makes a path).
    func missingAudioURL(of track: TrackRecord) -> URL? {
        if !Hex.isLowercaseHex(track.contentHash) || track.contentHash.utf8.count != PartialKey.digestHexLength {
            return nil
        }
        if ImportIO.safeExtension(track.fileExtension) != track.fileExtension { return nil }
        let url: URL = layout.audioURL(contentHash: track.contentHash, fileExtension: track.fileExtension)
        return FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) ? nil : url
    }

    /// Copies `original` into `Staging/` (hashing as it goes) and puts it under the name of `track`. A file whose
    /// bytes are no longer those of the track (it changed since it was hashed) is rejected as unreadable.
    private func relink(_ track: TrackRecord, from original: URL) async throws -> ItemOutcome {
        let stagingURL: URL = layout.stagingDirectory.appending(
            path: "\(UUID().uuidString).\(track.fileExtension)", directoryHint: .notDirectory)
        defer { try? FileManager.default.removeItem(at: stagingURL) }  // gone already after a successful move
        let staged: StepResult<StagedFile> = await ImportWorker.stage(from: original, to: stagingURL)
        switch staged {
        case .value(let file):
            if file.digest != track.contentHash { return ItemOutcome.failed(.unreadable) }
            return try placeRelinked(track, stagedAt: stagingURL, byteSize: file.byteSize)
        case .failed(let reason): return ItemOutcome.failed(reason)
        case .cancelled: return ItemOutcome.cancelled
        case .storage(let fault): throw ImportPipelineError.storage(fault)
        }
    }

    /// Moves a staged copy whose hash is `track`'s into `Audio/` under the track's name. A file that appeared there
    /// meanwhile is kept and the staged copy is dropped.
    func placeRelinked(_ track: TrackRecord, stagedAt stagingURL: URL, byteSize: Int64) throws -> ItemOutcome {
        guard let destination: URL = missingAudioURL(of: track) else {
            return ItemOutcome.duplicate(trackID: track.id)
        }
        do {
            try FileManager.default.moveItem(at: stagingURL, to: destination)
        } catch {
            throw ImportPipelineError.storage(StorageFault(step: "move", error))
        }
        LibraryLayout.excludeFromBackup(destination)
        return ItemOutcome.relinked(trackID: track.id, bytes: byteSize)
    }

    /// True when the album has a cover afterwards (saved now or already there).
    private func saveCover(_ bytes: [UInt8], albumID: Int64) async -> Bool {
        guard let info: AlbumCoverInfo = try? await store.albumCoverInfo(albumID: albumID) else { return false }
        if info.coverFile != nil { return true }
        guard let jpeg: Data = await ImportWorker.coverJPEG(fromCover: bytes) else { return false }
        layout.prepareCoversDirectory()
        // The image's own hash in the name: an album id SQLite reuses never shows a deleted album's cached cover.
        let digest: String = SHA256.hash(data: jpeg).prefix(6).map { (byte: UInt8) -> String in
            String(format: "%02x", byte)
        }.joined()
        let fileName: String = "\(albumID)-\(digest)-e.jpg"
        let url: URL = layout.coverURL(fileName: fileName)
        do {
            try jpeg.write(to: url, options: .atomic)
            LibraryLayout.excludeFromBackup(url)
            try await store.setAlbumCover(albumID: albumID, fileName: fileName)
            return true
        } catch {
            try? FileManager.default.removeItem(at: url)
            return false
        }
    }

    /// The `NewTrack` of an imported file: `tagged` when title and artist came from tags, otherwise `pending`
    /// (slice 4.3 recognizes it) with the file name as the provisional title.
    private static func makeTrack(
        tags: TagSet,
        facts: AudioFacts,
        file: StagedFile,
        extension ext: String,
        fileName: String,
        partialKey: PartialKey,
        sourceFolder: String?,
        origin: TrackOrigin?
    ) -> NewTrack {
        var credits: [ArtistCredit] = []
        for name: String in ImportTagText.artistNames(from: tags.artist) {
            credits.append(ArtistCredit(name: name, role: .primary))
        }
        let tagTitle: String? = ImportTagText.clean(tags.title)
        var title: String = tagTitle ?? ImportTagText.baseName(ofFileName: fileName)
        if ImportTagText.clean(title) == nil { title = "Senza titolo" }
        var album: AlbumRef? = nil
        if let albumTitle: String = ImportTagText.clean(tags.album) {
            album = AlbumRef(title: albumTitle, artist: ImportTagText.clean(tags.albumArtist))
        }
        let recognition: RecognitionState = (tagTitle != nil && !credits.isEmpty) ? RecognitionState.tagged : RecognitionState.pending
        return NewTrack(
            contentHash: file.digest,
            fileExtension: ext,
            byteSize: file.byteSize,
            title: title,
            artists: credits,
            album: album,
            durationMs: facts.durationMs,
            sampleRate: facts.sampleRate,
            channels: facts.channels,
            codec: facts.codec,
            trackNumber: tags.trackNumber,
            discNumber: tags.discNumber,
            year: tags.year,
            genre: ImportTagText.clean(tags.genre),
            sourceName: fileName,
            recognition: recognition,
            recordingMBID: tags.recordingMBID,
            releaseGroupMBID: tags.releaseGroupMBID,
            isrc: tags.isrc,
            replayGain: tags.replayGain,
            itunnormGainDB: tags.iTunNormGainDB,
            partialKey: partialKey,
            sourceFolder: sourceFolder,
            origin: origin)
    }
}
