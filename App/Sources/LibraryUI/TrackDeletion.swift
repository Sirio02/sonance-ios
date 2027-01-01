import Foundation
import Observation
import SonanceCore
import SonanceData
import SwiftUI

/// "Elimina dalla libreria" (slice 9.1, ADR 0056): asks once, with the number of tracks and the space they free, then takes
/// the tracks out of the database, the queue and the phone. There is no way back. One alert at the root of the app.
@MainActor
@Observable
final class TrackDeletion {
    static let shared: TrackDeletion = TrackDeletion()

    struct Request {
        let trackIDs: [Int64]
        let bytes: Int64
        /// The only track's title, or the album's; nil: several tracks chosen from a list.
        let name: String?
        /// Called once they are gone.
        let onDone: @MainActor () -> Void
    }

    enum Problem {
        /// A backup is reading the files, or a restore waits for the next launch.
        case busy
        case failed
    }

    var request: Request? = nil
    var problem: Problem? = nil
    @ObservationIgnored private var isWorking: Bool = false

    /// Reads what would go, then opens the question. Tracks that are no longer there are left out.
    func ask(_ trackIDs: [Int64], name: String? = nil, onDone: @escaping @MainActor () -> Void = {}) {
        guard !isWorking, request == nil, !trackIDs.isEmpty else { return }
        guard !isBlocked else {
            problem = .busy
            return
        }
        isWorking = true
        Task {
            defer { isWorking = false }
            guard let found: (ids: [Int64], bytes: Int64) = try? await TrackDeletion.measure(trackIDs) else {
                problem = .failed
                return
            }
            guard !found.ids.isEmpty else { return onDone() }
            request = Request(trackIDs: found.ids, bytes: found.bytes, name: name, onDone: onDone)
        }
    }

    func confirm(_ request: Request) {
        guard !isWorking else { return }
        // A backup may have started while the question was open.
        guard !isBlocked else {
            problem = .busy
            return
        }
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                try await TrackDeletion.delete(request.trackIDs)
                request.onDone()
                AccessibilityNotification.Announcement(String(localized: "Eliminato dalla libreria.")).post()
            } catch {
                DiagLog.log("library: delete FAILED (\((error as NSError).code))")
                problem = .failed
            }
        }
    }

    private var isBlocked: Bool { return BackupCoordinator.shared.isBusy || RestoreGate.isPending }

    private static func measure(_ trackIDs: [Int64]) async throws -> (ids: [Int64], bytes: Int64) {
        if LibraryDemo.mode != nil {
            let ids: [Int64] = LibraryDemo.rows(ids: trackIDs).map { (row: TrackRow) -> Int64 in row.id }
            return (ids: ids, bytes: Int64(ids.count) * 8_000_000)
        }
        guard let store: LibraryStore = LibraryHost.shared.store else { throw LibraryDataError.notReady }
        let space: TrackSpace = try await store.space(ofTracks: trackIDs)
        return (ids: space.trackIDs, bytes: space.bytes)
    }

    /// The database first: a file without a track is only space ("Pulisci" takes it), a track without a file is a broken row.
    private static func delete(_ trackIDs: [Int64]) async throws {
        let gone: Set<Int64> = Set(trackIDs)
        if LibraryDemo.mode != nil {
            LibraryDemo.delete(gone)
            tell(gone)
            return
        }
        guard let store: LibraryStore = LibraryHost.shared.store, let layout: LibraryLayout = LibraryLayout.current else {
            throw LibraryDataError.notReady
        }
        let started: Date = Date()
        let names: [String] = try await store.deleteTracks(ids: trackIDs)
        tell(gone)
        GrooveSource.forget(names)
        let removed: Int = await LibraryStorage.removeFiles(names, layout, unchangedSince: started) { (name: String) in
            (try? await store.hasAudioFile(named: name)) ?? true
        }
        DiagLog.log("library: deleted tracks=\(gone.count) files=\(removed)/\(names.count)")
    }

    /// What is shown or played goes at once. IDs kept elsewhere (the stored queue, work under way) find no track: an ID is
    /// never given twice (migration 17).
    private static func tell(_ gone: Set<Int64>) {
        TrackRatings.shared.forget(gone)
        LyricsLibrary.shared.forget(gone)
        LoudnessCoordinator.shared.forget(gone)
        PlayerModel.shared.tracksDeleted(gone)
        LibraryHost.shared.noteChange()
        PlaylistLibrary.shared.noteChange()
    }
}

/// Its own modifier: only this reads the deletion, not the root.
struct TrackDeletionPresenter: ViewModifier {
    @Bindable private var deletion: TrackDeletion = TrackDeletion.shared

    private var asks: Binding<Bool> {
        return Binding<Bool>(
            get: { deletion.request != nil }, set: { (shown: Bool) in if !shown { deletion.request = nil } })
    }

    private var hasProblem: Binding<Bool> {
        return Binding<Bool>(
            get: { deletion.problem != nil }, set: { (shown: Bool) in if !shown { deletion.problem = nil } })
    }

    func body(content: Content) -> some View {
        content
            .alert(Text(verbatim: title), isPresented: asks, presenting: deletion.request) {
                (request: TrackDeletion.Request) in
                Button("Elimina", role: .destructive) { deletion.confirm(request) }
                Button("Annulla", role: .cancel) {}
            } message: { (request: TrackDeletion.Request) in
                Text(verbatim: TrackDeletionText.message(request))
            }
            .alert("Eliminazione non riuscita", isPresented: hasProblem, presenting: deletion.problem) {
                (_: TrackDeletion.Problem) in
                Button("OK", role: .cancel) {}
            } message: { (problem: TrackDeletion.Problem) in
                switch problem {
                case .busy: Text("È in corso un backup o un ripristino. Riprova quando è finito.")
                case .failed: Text("I brani sono ancora nella libreria. Riprova.")
                }
            }
    }

    private var title: String {
        guard let request: TrackDeletion.Request = deletion.request else { return "" }
        return TrackDeletionText.title(request)
    }
}

@MainActor
enum TrackDeletionText {
    static func title(_ request: TrackDeletion.Request) -> String {
        if let name: String = request.name { return String(localized: "Eliminare «\(name)»?") }
        return String(localized: "Eliminare \(request.trackIDs.count) brani?")
    }

    static func message(_ request: TrackDeletion.Request) -> String {
        // The number and its unit stay on one line.
        let space: String = BackupText.bytes(request.bytes).replacingOccurrences(of: " ", with: "\u{00A0}")
        if request.trackIDs.count == 1 {
            return String(
                localized:
                    "Il file viene cancellato dall'iPhone (\(space)). Il brano sparisce anche da playlist e statistiche. Non si può annullare.")
        }
        return String(
            localized:
                "\(request.trackIDs.count) file vengono cancellati dall'iPhone (\(space)). I brani spariscono anche da playlist e statistiche. Non si può annullare.")
    }
}

/// The tracks chosen in a list, while it is choosing.
@MainActor
@Observable
final class TrackSelection {
    private(set) var isActive: Bool = false
    private(set) var chosen: Set<Int64> = []

    func begin() {
        chosen = []
        isActive = true
    }

    func end() {
        isActive = false
        chosen = []
    }

    func toggle(_ trackID: Int64) {
        if chosen.remove(trackID) == nil { chosen.insert(trackID) }
    }

    /// The list changed under the choice.
    func keep(_ rows: [TrackRow]) {
        guard !chosen.isEmpty else { return }
        let kept: Set<Int64> = chosen.intersection(rows.map { (row: TrackRow) -> Int64 in row.id })
        if kept != chosen { chosen = kept }
    }
}

/// A row of a list that is choosing: a tap takes it or leaves it, nothing plays.
struct SelectableTrackRow: View {
    let row: TrackRow
    let selection: TrackSelection
    @Environment(\.theme) private var theme

    private var isChosen: Bool { return selection.chosen.contains(row.id) }

    var body: some View {
        Button {
            selection.toggle(row.id)
        } label: {
            HStack(spacing: 12) {
                TextGlyph(isChosen ? .done : .ring, size: 26, relativeTo: .title3, isFirm: isChosen)
                    .foregroundStyle(isChosen ? theme.accent : theme.textSecondary)
                TrackRowView(row: row)
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: LibraryText.spoken(row)))
        .accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("library.select.\(row.id)")
        .listRowBackground(PlayingRowBackground(trackID: row.id))
        .listRowSeparatorTint(theme.separator)
    }
}
