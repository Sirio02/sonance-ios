import SonanceCore
import SonanceData
import SwiftUI

/// Album page: big cover, title, artist, year, "7/12 in libreria · duration", Riproduci / Casuale, numbered tracks (with
/// a header per disc when there is more than one). The album's tracks that are not in the library are listed in
/// their place, dimmed: they never play, and a tap says why (ADR 0045, SPEC 19 #7).
struct AlbumDetailView: View {
    /// As the page was opened; `current` once it is read again (another spelling of its name, a new cover).
    let opened: AlbumTile
    @State private var current: AlbumTile? = nil
    private var album: AlbumTile { return current ?? opened }

    init(album: AlbumTile) { opened = album }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme
    @Environment(\.isTabVisible) private var isTabVisible
    @Environment(\.scenePhase) private var scenePhase
    /// Somebody can be looking: with music on, the app also runs behind a locked screen.
    private var isWatched: Bool { return isTabVisible && scenePhase != .background }
    @State private var page: AlbumPage = AlbumPage(rows: [])
    @State private var loaded: Bool = false
    @State private var failed: Bool = false
    /// The catalog is being asked for the tracklist.
    @State private var searching: Bool = false
    /// The catalog did not answer: the page tries again by itself.
    @State private var waiting: Bool = false
    /// "Cerca di nuovo" taps, and the last one served.
    @State private var asked: Int = 0
    @State private var served: Int = 0
    /// The missing track whose explanation is open.
    @State private var explained: CatalogTrack? = nil
    /// Bumped by "Riprova": part of the load task's id, so a retry restarts the one structured load (no race).
    @State private var attempt: Int = 0
    @State private var pick: PhotoPick = PhotoPick()
    /// "Cerca di nuovo" while no lookup can be made.
    @State private var cannotSearch: Bool = false

    var body: some View {
        let revision: Int = LibraryHost.shared.revision
        List {
            header
            PlayButtonsRow(rows: page.tracks, identifier: "album")
                .listRowBackground(theme.background)
            catalogNotice
            if failed {
                LibraryErrorView(retry: { attempt += 1 })
                    .listRowSeparator(.hidden)
                    .listRowBackground(theme.background)
            }
            ForEach(page.sections) { (section: AlbumSection) in
                switch section.kind {
                case .disc(let number):
                    if page.showsDiscHeaders { SectionTitle(text: "Disco \(number)") }
                case .others:
                    SectionTitle(text: "Altri brani")
                }
                ForEach(section.entries) { (entry: AlbumEntry) in
                    row(entry)
                }
            }
            ForEach(page.origins) { (origin: OriginCredit) in
                OriginCreditView(origin: origin, identifier: "album.origin")
                    .listRowSeparator(.hidden)
                    .listRowBackground(theme.background)
            }
            if page.counter != nil {
                Text("Elenco dei brani: MusicBrainz")
                    .font(.caption)
                    .foregroundStyle(theme.textSecondary)
                    .listRowSeparator(.hidden)
                    .listRowBackground(theme.background)
            }
        }
        .libraryList(identifier: "album.detail")
        .navigationTitle(album.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    PlaylistPicker.shared.open(page.tracks.map { (row: TrackRow) -> Int64 in row.id })
                } label: {
                    GlyphImages.bar(.addToList)
                }
                .disabled(page.tracks.isEmpty)
                .accessibilityLabel(Text("Aggiungi a playlist"))
                .accessibilityIdentifier("album.playlist")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Scegli la copertina", menuGlyph: .picture) { pick.start() }
                        .accessibilityIdentifier("album.menu.cover")
                    // `load` closes the page once nothing is left.
                    Button("Elimina album", menuGlyph: .trash, role: .destructive) {
                        TrackDeletion.shared.ask(
                            page.tracks.map { (row: TrackRow) -> Int64 in row.id }, name: album.title)
                    }
                    .accessibilityIdentifier("album.menu.delete")
                } label: {
                    GlyphImages.bar(.more)
                }
                .disabled(page.tracks.isEmpty)
                .accessibilityLabel(Text("Opzioni dell'album"))
                .accessibilityIdentifier("album.menu")
            }
        }
        .modifier(PhotoPickFlow(pick: pick, shape: .square, identifier: "album.cover") {
            (image: UIImage, square: PhotoCrop.Square) in
            await AlbumCatalog.shared.chooseCover(image, square: square, albumID: album.id)
        })
        .alert("Adesso non posso cercare. Riprova più tardi.", isPresented: $cannotSearch) {
            Button("OK", role: .cancel) {}
        }
        .task(id: "\(revision).\(attempt)") { await load() }
        // Its own task: a library change reloads the page without cutting the request short.
        .task(id: "\(page.needsLookup).\(asked).\(isWatched)") { await lookUp() }
        .alert(
            Text(verbatim: explained?.title ?? ""),
            isPresented: Binding(
                get: { explained != nil }, set: { (shown: Bool) in if !shown { explained = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Questo brano fa parte dell'album, ma non è nella tua libreria. Per ascoltarlo, importa il file dalla Home.")
        }
    }

    /// Why the album's other tracks are not listed: no answer yet, or none to be had.
    @ViewBuilder
    private var catalogNotice: some View {
        if waiting && page.counter == nil {
            notice(Text("L'elenco completo non è disponibile adesso. Riprovo appena possibile."))
        } else if page.notInCatalog && !searching {
            VStack(spacing: 0) {
                notice(Text("Elenco completo non trovato su MusicBrainz."))
                Button("Cerca di nuovo") {
                    if AlbumCatalog.shared.isAvailable { asked += 1 } else { cannotSearch = true }
                }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(theme.accent)
                    .buttonStyle(.plain)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                    .accessibilityIdentifier("album.search")
            }
            .listRowSeparator(.hidden)
            .listRowBackground(theme.background)
        }
    }

    private func notice(_ text: Text) -> some View {
        text
            .font(.footnote)
            .foregroundStyle(theme.textSecondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .listRowSeparator(.hidden)
            .listRowBackground(theme.background)
    }

    @ViewBuilder
    private func row(_ entry: AlbumEntry) -> some View {
        switch entry {
        case .owned(let track, let number):
            AlbumTrackButton(row: track, number: number, albumArtist: album.artist, tracks: page.tracks)
        case .missing(let track):
            MissingTrackButton(track: track, albumArtist: album.artist) { explained = track }
        }
    }

    private var header: some View {
        VStack(spacing: 8) {
            CoverThumbnail(file: album.coverFile, palette: album.palette, points: 300, flexible: true)
                .frame(maxWidth: 300)
                .padding(.bottom, 8)
            Text(album.title)
                .brandFont(.playerTitle)
                .foregroundStyle(theme.textPrimary)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            if let artist: String = album.artist {
                Text(artist)
                    .font(.headline)
                    .foregroundStyle(theme.textSecondary)
                    .multilineTextAlignment(.center)
            }
            Text(verbatim: summary(spoken: false))
                .font(.subheadline)
                .foregroundStyle(theme.textSecondary)
                .multilineTextAlignment(.center)
                .accessibilityLabel(Text(verbatim: summary(spoken: true)))
            if searching {
                Text("Cerco l'elenco dei brani…")
                    .font(.caption)
                    .foregroundStyle(theme.textSecondary)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("album.header")
        .listRowSeparator(.hidden)
        .listRowBackground(theme.background)
    }

    /// "1998 · 7/12 in libreria · 38 min", or "1998 · 10 brani · 38 min" without a tracklist. The time is that of the
    /// tracks in the library.
    private func summary(spoken: Bool) -> String {
        var parts: [String] = []
        if let year: Int = album.year { parts.append(String(year)) }
        if let counter: AlbumPage.Counter = page.counter {
            parts.append(
                spoken
                    ? String(localized: "\(counter.owned) brani su \(counter.total) in libreria")
                    : String(localized: "\(counter.owned)/\(counter.total) in libreria"))
        } else {
            parts.append(LibraryText.trackCount(loaded ? page.tracks.count : album.trackCount))
        }
        let totalMs: Int = page.tracks.reduce(0) { (sum: Int, row: TrackRow) -> Int in sum + (row.durationMs ?? 0) }
        if loaded && totalMs > 0 { parts.append(LibraryText.total(ms: totalMs)) }
        return parts.joined(separator: spoken ? ", " : " · ")
    }

    private func load() async {
        do {
            let read: AlbumPage = try await LibraryData.albumPage(albumID: album.id)
            // The last track moved to another album ("Modifica dati", recognition): nothing is left to show here.
            let tile: AlbumTile? = try await LibraryData.album(id: album.id)
            if Task.isCancelled { return }
            if tile == nil && read.tracks.isEmpty {
                dismiss()
                return
            }
            current = tile
            page = read
            failed = false
            loaded = true
        } catch LibraryDataError.notReady {
            return
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }

    private func lookUp() async {
        guard isWatched, page.needsLookup || asked != served, AlbumCatalog.shared.isAvailable else { return }
        let request: Int = asked
        defer {
            searching = false
            waiting = false
        }
        let answer: PageAnswer = await PageLookup.run(waiting: { (on: Bool) in waiting = on }) {
            searching = true
            defer { searching = false }
            return await AlbumCatalog.shared.refresh(albumID: album.id)
        }
        // Cut short by a change of tab: the request is still to be served.
        if !Task.isCancelled { served = request }
        if answer == .stored { await load() }
    }
}

/// The number, title and artist of an album row, owned or missing.
private struct AlbumRowText: View {
    /// Nil for a track that is not in the library.
    let trackID: Int64?
    let number: Int?
    let title: String
    var version: String? = nil
    let artist: String?
    let titleColor: Color
    @Environment(\.theme) private var theme

    var body: some View {
        // The hairline starts at the title in every row: the number, wide or narrow, says the same place (12 = the spacing).
        PlayingNumber(trackID: trackID, number: number)
            .alignmentGuide(.listRowSeparatorLeading) { (d: ViewDimensions) -> CGFloat in d[.trailing] + 12 }
        VStack(alignment: .leading, spacing: 2) {
            PlayingTitle(trackID: trackID, title: title, version: version, color: titleColor)
                .italic(trackID == nil)
            if let artist: String = artist {
                Text(artist)
                    .font(.caption)
                    .foregroundStyle(theme.textSecondary)
                    .lineLimit(1)
            }
        }
        .alignmentGuide(.listRowSeparatorLeading) { (d: ViewDimensions) -> CGFloat in d[.leading] }
        Spacer(minLength: 4)
    }
}

/// A numbered track of an album page; a tap plays the album from it.
private struct AlbumTrackButton: View {
    let row: TrackRow
    let number: Int?
    let albumArtist: String?
    let tracks: [TrackRow]
    @Environment(\.theme) private var theme

    var body: some View {
        PlayableTrackButton(row: row, identifier: "album.track.\(row.id)", rows: { tracks }) {
            HStack(spacing: 12) {
                AlbumRowText(
                    trackID: row.id, number: number, title: row.title, version: row.version,
                    artist: row.artist == albumArtist ? nil : row.artist,
                    titleColor: theme.textPrimary)
                LyricsMark(trackID: row.id)
                LikedMark(trackID: row.id)
                if row.needsReview {
                    TextGlyph(.question, size: 15, relativeTo: .caption)
                        .foregroundStyle(theme.accent)
                }
                if let ms: Int = row.durationMs {
                    Text(LibraryText.duration(ms: ms))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(theme.textSecondary)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
    }
}

/// A track of the album that is not in the library: quiet and in italics, with a dashed "Manca" label, so it is
/// told from an owned one without relying on the colour. Not playable; a tap explains why.
private struct MissingTrackButton: View {
    let track: CatalogTrack
    let albumArtist: String?
    let explain: @MainActor () -> Void
    @Environment(\.theme) private var theme

    /// The title, and the artist where the row shows one.
    private var spoken: String {
        if track.artist == albumArtist { return track.title }
        return [track.title, track.artist].compactMap { (part: String?) -> String? in part }.joined(separator: ", ")
    }

    var body: some View {
        Button(action: explain) {
            HStack(spacing: 12) {
                AlbumRowText(
                    trackID: nil, number: track.number, title: track.title, artist: track.artist == albumArtist ? nil : track.artist,
                    titleColor: theme.textSecondary)
                Text("Manca")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(theme.textSecondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .overlay(
                        Capsule().strokeBorder(theme.textSecondary, style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
                    .fixedSize()
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(theme.background)
        .listRowSeparatorTint(theme.separator)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: spoken))
        .accessibilityValue(Text("non in libreria"))
        .accessibilityHint(Text("Spiega perché non si può ascoltare"))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("album.missing.\(track.disc).\(track.number)")
    }
}

/// Artist page: photo (or monogram; the user's own wins, `ArtistPhotoMenu`) with its credits, the albums in a horizontal strip, then the tracks. The photo is
/// looked for while the page is open (`ArtistCatalog`, ADR 0045).
struct ArtistDetailView: View {
    static let trackLimit: Int = 500

    /// As the page was opened; `current` once it is read again (another spelling, another count).
    let opened: ArtistRow
    @State private var current: ArtistRow? = nil
    private var artist: ArtistRow { return current ?? opened }

    init(artist: ArtistRow) { opened = artist }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme
    @Environment(\.isTabVisible) private var isTabVisible
    @Environment(\.scenePhase) private var scenePhase
    /// Somebody can be looking: with music on, the app also runs behind a locked screen.
    private var isWatched: Bool { return isTabVisible && scenePhase != .background }
    @State private var albums: [AlbumTile] = []
    @State private var tracks: [TrackRow] = []
    @State private var photo: ArtistPhoto? = nil
    @State private var photoChoice: ArtistPhotoChoice? = nil
    /// Bumped when the automatic photo is wanted again.
    @State private var photoRequest: Int = 0
    @State private var failed: Bool = false
    /// Bumped by "Riprova": part of the load task's id, so a retry restarts the one structured load (no race).
    @State private var attempt: Int = 0

    var body: some View {
        let revision: Int = LibraryHost.shared.revision
        List {
            VStack(spacing: 8) {
                ArtistAvatar(name: artist.name, file: photo?.fileName, size: photo == nil ? 88 : 160)
                    .padding(.top, photo == nil ? 0 : 12)
                Text(artist.name)
                    .brandFont(.playerTitle)
                    .foregroundStyle(theme.textPrimary)
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                TrackCountText(count: artist.trackCount)
                    .font(.subheadline)
                    .foregroundStyle(theme.textSecondary)
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("artist.header")
            .listRowSeparator(.hidden)
            .listRowBackground(ArtistBackdrop(file: photo?.fileName))
            if let photo: ArtistPhoto = photo, !photo.isOwn {
                ArtistPhotoCredit(photo: photo)
                    .listRowSeparator(.hidden)
                    .listRowBackground(theme.background)
            }

            PlayButtonsRow(rows: tracks, identifier: "artist")
                .listRowBackground(theme.background)
            if failed {
                LibraryErrorView(retry: { attempt += 1 })
                    .listRowSeparator(.hidden)
                    .listRowBackground(theme.background)
            }
            if !albums.isEmpty {
                Section {
                    SectionTitle(text: "Album")
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 14) {
                            ForEach(albums) { (album: AlbumTile) in
                                NavigationLink(value: LibraryDestination.album(album)) {
                                    StripCard(
                                        file: album.coverFile, palette: album.palette, title: album.title,
                                        subtitle: album.year.map { (year: Int) -> String in String(year) }, size: 120)
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("artist.album.\(album.id)")
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
                    .listRowBackground(theme.background)
                }
            }
            if !tracks.isEmpty {
                SectionTitle(text: "Brani")
                ForEach(tracks) { (row: TrackRow) in
                    PlayableTrackButton(row: row, identifier: "artist.track.\(row.id)", rows: { tracks }) {
                        TrackRowView(row: row)
                    }
                }
            }
        }
        .libraryList(identifier: "artist.detail")
        .navigationTitle(artist.name)
        .navigationBarTitleDisplayMode(.inline)
        .modifier(ArtistPhotoMenu(
            artistID: artist.id, hasPhoto: photo != nil, choice: photoChoice, onAutomatic: { photoRequest += 1 }))
        .task(id: "\(revision).\(attempt)") { await load() }
        // Its own task: a library change reloads the page without cutting the request short.
        .task(id: "\(artist.id).\(photoRequest).\(isWatched)") {
            guard isWatched else { return }
            _ = await PageLookup.run { await ArtistCatalog.shared.refresh(artistID: artist.id) }
        }
    }

    private func load() async {
        do {
            let loadedAlbums: [AlbumTile] = try await LibraryData.albums(artistID: artist.id)
            let loadedTracks: [TrackRow] = try await LibraryData.tracks(
                artistID: artist.id, limit: ArtistDetailView.trackLimit)
            // Its last track went to another artist: nothing is left to show here.
            let row: ArtistRow? = try await LibraryData.artist(id: artist.id)
            if Task.isCancelled { return }
            if row == nil && loadedTracks.isEmpty && loadedAlbums.isEmpty {
                dismiss()
                return
            }
            current = row
            photoChoice = try await LibraryData.artistPhotoChoice(artistID: artist.id)
            photo = try await LibraryData.artistPhoto(artistID: artist.id)
            albums = loadedAlbums
            tracks = loadedTracks
            failed = false
        } catch LibraryDataError.notReady {
            return
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }
}

/// The photo again, blurred behind the header and fading into the page before the name: the text keeps the contrast of
/// the theme. The plain background without a photo.
private struct ArtistBackdrop: View {
    let file: String?
    @Environment(\.theme) private var theme
    @State private var image: UIImage? = nil

    var body: some View {
        theme.background
            .overlay {
                if let image: UIImage = image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .blur(radius: 24, opaque: true)
                }
            }
            // Over the row and not over the picture, which is taller than the row: at both edges nothing is left of the
            // photo, so no line shows where the row begins or ends.
            .overlay {
                LinearGradient(
                    stops: [
                        Gradient.Stop(color: theme.background, location: 0),
                        Gradient.Stop(color: theme.background.opacity(0.5), location: 0.25),
                        Gradient.Stop(color: theme.background.opacity(0.92), location: 0.65),
                        Gradient.Stop(color: theme.background, location: 1),
                    ],
                    startPoint: .top, endPoint: .bottom)
            }
            .clipped()
            .accessibilityHidden(true)
            .task(id: file) {
                guard let file: String = file else {
                    image = nil
                    return
                }
                let loaded: UIImage? = await CoverLoader.thumbnail(file: file, pixels: 64)
                if !Task.isCancelled { image = loaded }
            }
    }
}

/// "Foto: author · licence · Wikimedia Commons": what the licences ask for, with the link to the photo's page.
private struct ArtistPhotoCredit: View {
    let photo: ArtistPhoto
    @Environment(\.theme) private var theme

    var body: some View {
        if let page: URL = photo.page {
            Link(destination: page) {
                text.underline()
                    .font(.caption)
                    .foregroundStyle(theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityHint(Text("Apre la pagina della foto"))
            .accessibilityIdentifier("artist.photo.credit")
        } else {
            text
                .font(.caption)
                .foregroundStyle(theme.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        }
    }

    private var text: Text {
        let parts: [String] = [photo.author, photo.license, "Wikimedia Commons"].compactMap { (part: String?) -> String? in part }
        return Text("Foto: \(parts.joined(separator: " · "))")
    }
}
