import SonanceCore
import SwiftUI
import UIKit

/// The menu of one of the user's playlists: order, name, copy, cover, deletion. While the list is being edited "Fine"
/// takes its place. Nil playlist (an automatic one): nothing.
struct PlaylistPageMenu: ViewModifier {
    let playlist: PlaylistTile?
    let hasTracks: Bool
    @Binding var editMode: EditMode
    let onDeleted: @MainActor () -> Void

    private enum Naming: String, Identifiable {
        case rename
        case duplicate

        var id: String { return rawValue }
    }

    @State private var pick: PhotoPick = PhotoPick()
    @State private var naming: Naming? = nil
    @State private var confirmsDeletion: Bool = false
    @State private var failed: Bool = false

    init(
        playlist: PlaylistTile?, hasTracks: Bool, editMode: Binding<EditMode>, onDeleted: @escaping @MainActor () -> Void
    ) {
        self.playlist = playlist
        self.hasTracks = hasTracks
        _editMode = editMode
        self.onDeleted = onDeleted
    }

    func body(content: Content) -> some View {
        content
            .toolbar {
                if let playlist: PlaylistTile = playlist {
                    ToolbarItem(placement: .topBarTrailing) { item(playlist) }
                }
            }
            .sheet(item: $naming) { (naming: Naming) in
                if let playlist: PlaylistTile = playlist { nameSheet(naming, playlist) }
            }
            .modifier(PhotoPickFlow(pick: pick, shape: .square, identifier: "playlist.cover") {
                (image: UIImage, square: PhotoCrop.Square) in
                guard let playlist: PlaylistTile = playlist else { return false }
                return await PlaylistLibrary.shared.chooseCover(image, square: square, id: playlist.id)
            })
            .confirmationDialog(
                "Eliminare «\(playlist?.name ?? "")»?", isPresented: $confirmsDeletion, titleVisibility: .visible
            ) {
                Button("Elimina playlist", role: .destructive) { delete() }
                Button("Annulla", role: .cancel) {}
            } message: {
                Text("I brani restano nella libreria.")
            }
            .alert("Salvataggio non riuscito. Riprova.", isPresented: $failed) {
                Button("OK", role: .cancel) {}
            }
    }

    @ViewBuilder
    private func item(_ playlist: PlaylistTile) -> some View {
        if editMode.isEditing {
            Button("Fine") {
                withAnimation { editMode = .inactive }
            }
            .accessibilityIdentifier("playlist.edit.done")
        } else {
            menu(playlist)
        }
    }

    private func menu(_ playlist: PlaylistTile) -> some View {
        Menu {
            if hasTracks {
                Button("Riordina o togli brani", systemImage: "arrow.up.arrow.down") {
                    withAnimation { editMode = .active }
                }
                .accessibilityIdentifier("playlist.menu.edit")
            }
            Button("Rinomina", systemImage: "pencil") { naming = .rename }
                .accessibilityIdentifier("playlist.menu.rename")
            Button("Duplica", systemImage: "plus.square.on.square") { naming = .duplicate }
                .accessibilityIdentifier("playlist.menu.duplicate")
            Section("Copertina") {
                Button("Scegli dalle foto", systemImage: "photo.on.rectangle") { pick.start() }
                if playlist.coverFile != nil {
                    Button("Usa la copertina automatica", systemImage: "arrow.counterclockwise") {
                        Task { failed = !(await PlaylistLibrary.shared.useAutomaticCover(id: playlist.id)) }
                    }
                }
            }
            Section {
                Button("Elimina playlist", systemImage: "trash", role: .destructive) { confirmsDeletion = true }
                    .accessibilityIdentifier("playlist.menu.delete")
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .accessibilityLabel(Text("Opzioni della playlist"))
        .accessibilityIdentifier("playlist.menu")
    }

    private func nameSheet(_ naming: Naming, _ playlist: PlaylistTile) -> PlaylistNameSheet {
        switch naming {
        case .rename:
            return PlaylistNameSheet(title: "Rinomina playlist", initial: playlist.name) { (name: String) in
                await PlaylistLibrary.shared.rename(id: playlist.id, name: name)
            }
        case .duplicate:
            let copyName: String = String(localized: "\(playlist.name) (copia)")
            return PlaylistNameSheet(title: "Duplica playlist", initial: copyName) { (name: String) in
                await PlaylistLibrary.shared.duplicate(playlist, name: name)
            }
        }
    }

    private func delete() {
        guard let playlist: PlaylistTile = playlist else { return }
        Task {
            if await PlaylistLibrary.shared.delete(id: playlist.id) { onDeleted() } else { failed = true }
        }
    }
}
