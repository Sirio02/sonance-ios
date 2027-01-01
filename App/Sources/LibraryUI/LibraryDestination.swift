import SonanceCore
import SwiftUI

/// A page a library stack can push. Values, not views: the player's title and artist open them from outside the stack (ADR 0062).
enum LibraryDestination: Hashable {
    case album(AlbumTile)
    case artist(ArtistRow)
    case autoPlaylist(AutoPlaylist)
    case playlist(PlaylistTile)
    /// These words, searched on YouTube (ADR 0065).
    case videos(String)
}

extension AlbumTile: Hashable {
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

extension ArtistRow: Hashable {
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

extension PlaylistTile: Hashable {
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

extension View {
    /// The album, artist and playlist pages of a library stack: once per `NavigationStack`, on its root (`SearchScope`).
    func libraryDestinations() -> some View {
        navigationDestination(for: LibraryDestination.self) { (destination: LibraryDestination) in
            // `id`: a path replaced by another page of the same kind must not keep the first one's tracks.
            switch destination {
            case .album(let album): AlbumDetailView(album: album).id(album.id)
            case .artist(let artist): ArtistDetailView(artist: artist).id(artist.id)
            case .autoPlaylist(let list): PlaylistDetailView(source: .automatic(list)).id(list)
            case .playlist(let playlist): PlaylistDetailView(source: .manual(playlist)).id(playlist.id)
            case .videos(let words): VideoSearchPage(words: words).id(words)
            }
        }
    }
}
