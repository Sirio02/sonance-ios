import Foundation
import Observation
import SonanceCore
import SonanceData
import UIKit

/// The playlists' door to the library (ADR 0048): every edit goes through here, and `revision` tells the open pages to
/// read again. Apart from `LibraryHost.revision`, so a listen does not reload the track lists. Logs never carry a name.
@MainActor
@Observable
final class PlaylistLibrary {
    static let shared: PlaylistLibrary = PlaylistLibrary()

    enum AddOutcome: Sendable, Equatable {
        case added
        case alreadyThere
        case failed
    }

    /// Cover files start with this, in `Covers/`.
    nonisolated static let coverPrefix: String = "playlist-"

    private(set) var revision: Int = 0

    /// A listen was stored, or the time heard of one changed (a pause, the end of the track).
    func noteListening() { revision &+= 1 }

    /// A rating or a playlist changed.
    func noteChange() { revision &+= 1 }

    // MARK: Edits

    /// Nil when it could not be created.
    func create(name: String, trackIDs: [Int64] = []) async -> PlaylistTile? {
        guard let name: String = PlaylistName.clean(name) else { return nil }
        if LibraryDemo.mode != nil {
            let demo: PlaylistDemo = PlaylistDemo.shared
            let tile: PlaylistTile = demo.tile(demo.create(name: name, trackIDs: trackIDs))
            noteChange()
            return tile
        }
        let record: PlaylistRecord? = await edit("create") { (store: LibraryStore) async throws -> PlaylistRecord in
            try await store.createPlaylist(name: name, trackIDs: trackIDs)
        }
        return record.map { (record: PlaylistRecord) -> PlaylistTile in PlaylistTile(record) }
    }

    func rename(id: Int64, name: String) async -> Bool {
        guard let name: String = PlaylistName.clean(name) else { return false }
        if LibraryDemo.mode != nil {
            return demoChange(id: id) { (entry: inout PlaylistDemo.Entry) in entry.name = name }
        }
        return await editing("rename") { (store: LibraryStore) async throws -> Void in
            try await store.renamePlaylist(id: id, name: name)
        }
    }

    /// Same tracks and cover under another name. The picture is copied: each playlist can then change its own.
    func duplicate(_ playlist: PlaylistTile, name: String) async -> Bool {
        guard let name: String = PlaylistName.clean(name) else { return false }
        if LibraryDemo.mode != nil {
            let demo: PlaylistDemo = PlaylistDemo.shared
            guard let source: PlaylistDemo.Entry = demo.entry(id: playlist.id) else { return false }
            _ = demo.create(name: name, trackIDs: source.trackIDs, coverFile: source.coverFile)
            noteChange()
            return true
        }
        guard !RestoreGate.isPending else { return false }
        var copy: String? = nil
        if let file: String = playlist.coverFile, let layout: LibraryLayout = LibraryLayout.current {
            let newFile: String = PlaylistLibrary.newCoverName(id: playlist.id)
            if await PlaylistLibrary.copyCover(file, to: newFile, layout: layout) { copy = newFile }
        }
        let coverFile: String? = copy
        return await editing("duplicate") { (store: LibraryStore) async throws -> Void in
            _ = try await store.duplicatePlaylist(id: playlist.id, name: name, coverFile: coverFile)
        }
    }

    func delete(id: Int64) async -> Bool {
        if LibraryDemo.mode != nil {
            PlaylistDemo.shared.delete(id: id)
            noteChange()
            return true
        }
        return await editing("delete") { (store: LibraryStore) async throws -> Void in
            try await store.deletePlaylist(id: id)
        }
    }

    func add(trackIDs: [Int64], to id: Int64) async -> AddOutcome {
        let added: Int?
        if LibraryDemo.mode != nil {
            added = PlaylistDemo.shared.add(trackIDs, to: id)
            noteChange()
        } else {
            added = await edit("add") { (store: LibraryStore) async throws -> Int in
                try await store.addToPlaylist(id: id, trackIDs: trackIDs)
            }
        }
        guard let count: Int = added else { return .failed }
        return count > 0 ? .added : .alreadyThere
    }

    func remove(trackIDs: [Int64], from id: Int64) async -> Bool {
        if LibraryDemo.mode != nil {
            return demoChange(id: id) { (entry: inout PlaylistDemo.Entry) in
                entry.trackIDs.removeAll { (track: Int64) -> Bool in trackIDs.contains(track) }
            }
        }
        return await editing("remove") { (store: LibraryStore) async throws -> Void in
            try await store.removeFromPlaylist(id: id, trackIDs: trackIDs)
        }
    }

    /// `trackIDs`: the whole playlist in its new order.
    func reorder(id: Int64, trackIDs: [Int64]) async -> Bool {
        if LibraryDemo.mode != nil {
            return demoChange(id: id) { (entry: inout PlaylistDemo.Entry) in entry.trackIDs = trackIDs }
        }
        return await editing("reorder") { (store: LibraryStore) async throws -> Void in
            try await store.reorderPlaylist(id: id, trackIDs: trackIDs)
        }
    }

    /// Saves the framed picture as the cover. The file it replaces goes at a later launch (a backup may be copying it).
    func chooseCover(_ image: UIImage, square: PhotoCrop.Square, id: Int64) async -> Bool {
        if LibraryDemo.mode != nil {
            return demoChange(id: id) { (entry: inout PlaylistDemo.Entry) in
                entry.coverFile = DemoCover.fileName(.vivid)
            }
        }
        guard let layout: LibraryLayout = LibraryLayout.current, !RestoreGate.isPending else { return false }
        let fileName: String = PlaylistLibrary.newCoverName(id: id)
        guard await ArtistPhotoFile.write(image, square: square, fileName: fileName, layout: layout) else {
            DiagLog.log("playlist: cover not written")
            return false
        }
        return await setCover(fileName, id: id)
    }

    func useAutomaticCover(id: Int64) async -> Bool {
        if LibraryDemo.mode != nil {
            return demoChange(id: id) { (entry: inout PlaylistDemo.Entry) in entry.coverFile = nil }
        }
        return await setCover(nil, id: id)
    }

    // MARK: Parts

    private func setCover(_ fileName: String?, id: Int64) async -> Bool {
        return await editing("cover") { (store: LibraryStore) async throws -> Void in
            try await store.setPlaylistCover(id: id, fileName: fileName)
        }
    }

    private func demoChange(id: Int64, _ change: (inout PlaylistDemo.Entry) -> Void) -> Bool {
        let done: Bool = PlaylistDemo.shared.change(id: id, change)
        noteChange()
        return done
    }

    private func editing(_ what: String, _ action: @MainActor (LibraryStore) async throws -> Void) async -> Bool {
        let done: Bool? = await edit(what) { (store: LibraryStore) async throws -> Bool in
            try await action(store)
            return true
        }
        return done ?? false
    }

    /// Nil when the library is not open, a restore waits for the next launch, or the write failed.
    private func edit<Value: Sendable>(
        _ what: String, _ action: @MainActor (LibraryStore) async throws -> Value
    ) async -> Value? {
        guard let store: LibraryStore = LibraryHost.shared.store, !RestoreGate.isPending else { return nil }
        do {
            let value: Value = try await action(store)
            DiagLog.log("playlist: \(what) stored")
            noteChange()
            return value
        } catch {
            DiagLog.log("playlist: \(what) FAILED (\((error as NSError).code))")
            return nil
        }
    }

    nonisolated static func newCoverName(id: Int64) -> String {
        return "\(coverPrefix)\(id)-\(LibraryClock.nowMilliseconds()).jpg"
    }

    @concurrent nonisolated private static func copyCover(
        _ file: String, to name: String, layout: LibraryLayout
    ) async -> Bool {
        let manager: FileManager = FileManager.default
        let target: URL = layout.coverURL(fileName: name)
        do {
            try manager.copyItem(at: layout.coverURL(fileName: file), to: target)
            // A copy keeps the old date, and the launch clean-up spares only new files.
            try manager.setAttributes([.modificationDate: Date()], ofItemAtPath: target.path(percentEncoded: false))
            return true
        } catch {
            DiagLog.log("playlist: cover not copied (\((error as NSError).code))")
            return false
        }
    }
}
