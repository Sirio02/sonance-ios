import SonanceCore
import SwiftUI
import UIKit

extension TrackSortChoice {
    var label: LocalizedStringKey {
        switch self {
        case .title: return "Titolo"
        case .artist: return "Artista"
        case .recent: return "Aggiunti di recente"
        }
    }
}

/// One track row: cover 44 pt, title, "artist · album", duration. Read as one VoiceOver element by the caller.
struct TrackRowView: View {
    let row: TrackRow
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 12) {
            CoverThumbnail(file: row.coverFile, points: 44)
                .overlay { PlayingCoverOverlay(trackID: row.id, file: row.coverFile, points: 44) }
            VStack(alignment: .leading, spacing: 2) {
                PlayingTitle(trackID: row.id, title: row.title, version: row.version, color: theme.textPrimary)
                Text(LibraryText.subtitle(row))
                    .font(.caption)
                    .foregroundStyle(theme.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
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

/// The track list with its A-Z index (ADR 0032 #2, #3): a `List` whose first rows are `header` (Home puts the
/// import section, the shuffle button and "Appena aggiunti" there), then the tracks, a title before each letter.
/// Tapping a row plays the list from it. Sort menu in the toolbar; the strip is hidden for "recent" and under
/// VoiceOver (a rotor of the letters replaces it), and it comes in only when the letters reach the top: it never stands
/// beside the header. "Seleziona brani" turns the rows into choices, to delete several.
struct TrackListScaffold<Header: View>: View {
    let model: TrackListModel
    let emptyDescription: LocalizedStringKey
    /// Home only: "Importa" at the trailing end of the bar, the mark and the name at the leading one.
    let importMenu: ImportMenu?
    let header: Header

    @Environment(\.theme) private var theme
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Namespace private var rotorSpace
    @State private var selection: TrackSelection = TrackSelection()
    /// The first letter is at the top of the list, or above it.
    @State private var hasReachedLetters: Bool = false
    /// The top edge of the strip in the window.
    @State private var stripTop: CGFloat = 0

    init(
        model: TrackListModel, emptyDescription: LocalizedStringKey, importMenu: ImportMenu? = nil,
        @ViewBuilder header: () -> Header
    ) {
        self.model = model
        self.emptyDescription = emptyDescription
        self.importMenu = importMenu
        self.header = header()
    }

    /// The list has an index: its rows leave the room for it from the start, so nothing moves when it comes in.
    private var hasIndex: Bool {
        return model.sort.hasIndex && model.state == .loaded && !voiceOver && model.stripTargets.count > 1
    }

    private var showsStrip: Bool {
        return hasIndex && (Header.self == EmptyView.self || hasReachedLetters)
    }

    private var sortBinding: Binding<TrackSortChoice> {
        return Binding<TrackSortChoice>(get: { model.sort }, set: { (value: TrackSortChoice) in model.sort = value })
    }

    var body: some View {
        let revision: Int = LibraryHost.shared.revision
        ScrollViewReader { (proxy: ScrollViewProxy) in
            List {
                header
                content
            }
            .libraryList(identifier: "library.tracks")
            // Beside the letters the system's bar looks like a second index that does not answer (the user, 12-31).
            .scrollIndicators(hasIndex ? .hidden : .automatic)
            .onScrollGeometryChange(
                for: Bool.self,
                of: { (geometry: ScrollGeometry) -> Bool in
                    geometry.contentOffset.y + geometry.contentInsets.top < 40
                },
                action: { (_: Bool, isAtTop: Bool) in
                    // A jump to the top may skip the frames in which the first letter comes back down.
                    if isAtTop { hasReachedLetters = false }
                })
            .accessibilityRotor("Lettere") {
                ForEach(voiceOver ? model.stripTargets : []) { (target: TrackListModel.StripTarget) in
                    AccessibilityRotorEntry(LocalizedStringResource(stringLiteral: target.letter), id: target.rowID, in: rotorSpace)
                }
            }
            .overlay {
                if hasIndex {
                    StripOverlay(letters: model.stripTargets.map { (t: TrackListModel.StripTarget) -> String in t.letter }) {
                        (index: Int) in
                        guard model.stripTargets.indices.contains(index) else { return }
                        proxy.scrollTo(LetterTitle.id(before: model.stripTargets[index].rowID), anchor: .top)
                    }
                    .onGeometryChange(
                        for: CGFloat.self,
                        of: { (geometry: GeometryProxy) -> CGFloat in geometry.frame(in: .global).minY },
                        action: { (top: CGFloat) in stripTop = top })
                    .opacity(showsStrip ? 1 : 0)
                    .allowsHitTesting(showsStrip)
                    .animation(.easeOut(duration: MotionToken.quick), value: showsStrip)
                }
            }
        }
        .toolbar {
            // While choosing, "Elimina" takes its place.
            if importMenu != nil && !selection.isActive {
                ToolbarItem(placement: .topBarLeading) { HomeWordmark() }
                    .sharedBackgroundVisibility(.hidden)
            }
            // Sorting means nothing on an empty (or not yet loaded) library.
            if model.state == .loaded {
                if selection.isActive {
                    ToolbarItem(placement: .topBarLeading) { deleteButton }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Fine") { selection.end() }
                            .accessibilityIdentifier("library.select.done")
                    }
                } else {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            selection.begin()
                        } label: {
                            Label("Seleziona brani", barGlyph: .done)
                        }
                        .accessibilityIdentifier("library.select")
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        sortMenu
                    }
                }
            }
            // Last, at the edge: the one that is there on an empty library too.
            if let importMenu, !selection.isActive {
                ToolbarItem(placement: .topBarTrailing) { importMenu }
            }
        }
        .onChange(of: model.rows.count) { selection.keep(model.rows) }
        .onChange(of: model.state) { _, state in
            if state == .empty { selection.end() }
        }
        .task(id: revision) {
            model.load(revision: revision)
        }
    }

    private var deleteButton: some View {
        Button(role: .destructive) {
            let chosen: [Int64] = Array(selection.chosen)
            let only: TrackRow? = chosen.count == 1
                ? model.rows.first(where: { (row: TrackRow) -> Bool in row.id == chosen[0] }) : nil
            TrackDeletion.shared.ask(chosen, name: only?.title) { selection.end() }
        } label: {
            Text("Elimina (\(selection.chosen.count))")
        }
        // A toolbar button takes the accent even with the destructive role: red as in the menus.
        .tint(Color.red)
        .disabled(selection.chosen.isEmpty)
        .accessibilityIdentifier("library.select.delete")
    }

    private var sortMenu: some View {
        Menu {
            Picker("Ordina per", selection: sortBinding) {
                ForEach(TrackSortChoice.allCases) { (choice: TrackSortChoice) in
                    Text(choice.label).tag(choice)
                }
            }
        } label: {
            Label("Ordina", barGlyph: .sort)
        }
        .accessibilityIdentifier("library.sort")
    }

    @ViewBuilder private var content: some View {
        switch model.state {
        case .loading:
            ProgressView()
                .tint(theme.accent)
                .frame(maxWidth: .infinity, minHeight: 80)
                .listRowSeparator(.hidden)
                .listRowBackground(theme.background)
                .accessibilityLabel(Text("Caricamento"))
        case .empty:
            EmptyNotice("La tua libreria è vuota", glyph: .library, detail: emptyDescription)
            .frame(maxWidth: .infinity)
            .listRowSeparator(.hidden)
            .listRowBackground(theme.background)
            .accessibilityIdentifier("library.empty")
        case .error:
            LibraryErrorView(retry: { model.retry() })
                .listRowSeparator(.hidden)
                .listRowBackground(theme.background)
        case .loaded:
            // No `Section`: a plain list pins the headers of its sections.
            let firstID: Int64? = model.sections.first?.id
            ForEach(model.sections) { (section: TrackListModel.ListSection) in
                ForEach(LetterTitle.titles(of: section)) { (title: LetterTitle) in
                    letterRow(title, isFirst: section.id == firstID)
                }
                ForEach(model.rows[section.range]) { (row: TrackRow) in
                    if selection.isActive {
                        SelectableTrackRow(row: row, selection: selection)
                            .accessibilityRotorEntry(id: row.id, in: rotorSpace)
                            .modifier(IndexRoom(isOn: hasIndex))
                    } else {
                        TrackButton(row: row, model: model, rotorSpace: rotorSpace)
                            .modifier(IndexRoom(isOn: hasIndex))
                    }
                }
            }
        }
    }

    /// The strip comes in when the first letter is this close to the top. A later letter says it too: a fast scroll may
    /// skip the first one.
    private func letterRow(_ title: LetterTitle, isFirst: Bool) -> some View {
        let line: CGFloat = stripTop + 60
        // Under Home's "Brani" the first letter needs no air of its own above it.
        let isUnderHeading: Bool = isFirst && Header.self != EmptyView.self
        return SectionTitle(verbatim: title.letter, minHeight: isUnderHeading ? 24 : 40)
            .onGeometryChange(
                for: Bool.self,
                of: { (geometry: GeometryProxy) -> Bool in geometry.frame(in: .global).minY < line },
                action: { (isAbove: Bool) in
                    if isAbove {
                        if !hasReachedLetters { hasReachedLetters = true }
                    } else if isFirst {
                        hasReachedLetters = false
                    }
                })
            // Said again outside the reading of the geometry: through it the row lost what `SectionTitle` asks for, and
            // showed the system's black ground with a separator (shots 58 and 282 of run 52855154831).
            .listRowInsets(EdgeInsets(
                top: 0, leading: CGFloat(PageMetrics.margin), bottom: 4, trailing: CGFloat(PageMetrics.margin)))
            .listRowSeparator(.hidden)
            .listRowBackground(theme.background)
    }
}

/// The title before the first row of a letter: a row of its own, with an identity the A-Z index can scroll to.
private struct LetterTitle: Identifiable {
    let letter: String
    let rowID: Int64

    var id: String { return LetterTitle.id(before: rowID) }

    static func id(before rowID: Int64) -> String { return "letter.\(rowID)" }

    /// None for a list without letters.
    static func titles(of section: TrackListModel.ListSection) -> [LetterTitle] {
        return section.letter.isEmpty ? [] : [LetterTitle(letter: section.letter, rowID: section.id)]
    }
}

/// Room for the A-Z index at the trailing end of a track row, its hairline included.
private struct IndexRoom: ViewModifier {
    let isOn: Bool

    func body(content: Content) -> some View {
        content
            .alignmentGuide(.listRowSeparatorTrailing) { (d: ViewDimensions) -> CGFloat in d[.trailing] }
            .listRowInsets(.trailing, CGFloat(PageMetrics.margin + (isOn ? PageMetrics.indexWidth : 0)))
    }
}

/// A tappable track row of the full list.
private struct TrackButton: View {
    let row: TrackRow
    let model: TrackListModel
    let rotorSpace: Namespace.ID

    var body: some View {
        PlayableTrackButton(row: row, identifier: "library.track.\(row.id)", rows: { model.rows }) {
            TrackRowView(row: row)
        }
        .accessibilityRotorEntry(id: row.id, in: rotorSpace)
    }
}

/// The strip at the trailing edge, as tall as the room between the bars. On a short list the letters shrink (the drag maps
/// a fraction of the height, any height works).
private struct StripOverlay: View {
    let letters: [String]
    let onSelect: (Int) -> Void

    var body: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            AlphaStrip(letters: letters, onSelect: onSelect)
                .padding(.top, 8)
                .padding(.bottom, 16)
        }
    }
}

/// The A-Z strip at the trailing edge: tap or drag to jump; a haptic tick at every letter change.
private struct AlphaStrip: View {
    let letters: [String]
    let onSelect: (Int) -> Void
    @Environment(\.theme) private var theme
    @State private var current: Int? = nil

    var body: some View {
        GeometryReader { (proxy: GeometryProxy) in
            VStack(spacing: 0) {
                ForEach(letters.indices, id: \.self) { (index: Int) in
                    Text(letters[index])
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(theme.accent)
                        .minimumScaleFactor(0.6)  // a short strip shrinks its letters
                        .frame(maxHeight: .infinity)
                }
            }
            .frame(width: CGFloat(PageMetrics.indexWidth), height: proxy.size.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { (value: DragGesture.Value) in
                        let height: CGFloat = max(proxy.size.height, 1)
                        let index: Int = AlphaIndex.stripIndex(
                            fraction: Double(value.location.y / height), count: letters.count)
                        if index != current {
                            current = index
                            Haptics.tick()
                            onSelect(index)
                        }
                    }
                    .onEnded { (_: DragGesture.Value) in current = nil }
            )
        }
        .frame(width: CGFloat(PageMetrics.indexWidth))
        .dynamicTypeSize(...DynamicTypeSize.large)
        .accessibilityHidden(true)
        .accessibilityIdentifier("library.index")
    }
}
