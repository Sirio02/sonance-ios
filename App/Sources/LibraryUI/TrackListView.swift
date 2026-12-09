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
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title)
                    .font(.body)
                    .foregroundStyle(theme.textPrimary)
                    .lineLimit(2)
                Text(LibraryText.subtitle(row))
                    .font(.caption)
                    .foregroundStyle(theme.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if row.needsReview {
                Image(systemName: "questionmark.circle")
                    .font(.caption)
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
/// import section, the shuffle button and "Appena aggiunti" there), then the tracks in sections by letter.
/// Tapping a row plays the list from it. Sort menu in the toolbar; the strip is hidden for "recent" and under
/// VoiceOver (a rotor of the letters replaces it).
struct TrackListScaffold<Header: View>: View {
    let model: TrackListModel
    let emptyDescription: LocalizedStringKey
    let header: Header

    @Environment(\.theme) private var theme
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Namespace private var rotorSpace

    init(model: TrackListModel, emptyDescription: LocalizedStringKey, @ViewBuilder header: () -> Header) {
        self.model = model
        self.emptyDescription = emptyDescription
        self.header = header()
    }

    private var showsStrip: Bool {
        return model.sort.hasIndex && model.state == .loaded && !voiceOver && model.stripTargets.count > 1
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
            .listStyle(.plain)
            .contentMargins(.bottom, ShellModel.scrollClearance, for: .scrollContent)
            .contentMargins(.trailing, showsStrip ? 22 : 0, for: .scrollContent)
            .scrollContentBackground(.hidden)
            .background(theme.background)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("library.tracks")
            .accessibilityRotor("Lettere") {
                ForEach(voiceOver ? model.stripTargets : []) { (target: TrackListModel.StripTarget) in
                    AccessibilityRotorEntry(LocalizedStringResource(stringLiteral: target.letter), id: target.rowID, in: rotorSpace)
                }
            }
            .overlay(alignment: .trailing) {
                if showsStrip {
                    AlphaStrip(letters: model.stripTargets.map { (t: TrackListModel.StripTarget) -> String in t.letter }) {
                        (index: Int) in
                        guard model.stripTargets.indices.contains(index) else { return }
                        proxy.scrollTo(model.stripTargets[index].rowID, anchor: .top)
                    }
                    .padding(.vertical, 8)
                    .padding(.bottom, 16)
                }
            }
        }
        .toolbar {
            // Sorting means nothing on an empty (or not yet loaded) library.
            if model.state == .loaded {
                ToolbarItem(placement: .topBarTrailing) {
                    sortMenu
                }
            }
        }
        .task(id: revision) {
            model.load(revision: revision)
        }
    }

    private var sortMenu: some View {
        Menu {
            Picker("Ordina per", selection: sortBinding) {
                ForEach(TrackSortChoice.allCases) { (choice: TrackSortChoice) in
                    Text(choice.label).tag(choice)
                }
            }
        } label: {
            Label("Ordina", systemImage: "arrow.up.arrow.down")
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
            ContentUnavailableView(
                "La tua libreria è vuota", systemImage: "music.note.list", description: Text(emptyDescription)
            )
            .frame(maxWidth: .infinity)
            .listRowSeparator(.hidden)
            .listRowBackground(theme.background)
            .accessibilityIdentifier("library.empty")
        case .error:
            VStack(spacing: 12) {
                Text("Non riesco a leggere la libreria")
                    .font(.headline)
                    .foregroundStyle(theme.textPrimary)
                Button {
                    model.retry()
                } label: {
                    Text("Riprova")
                }
                .buttonStyle(LibraryButtonStyle(prominent: false))
                .accessibilityIdentifier("library.retry")
            }
            .frame(maxWidth: .infinity)
            .listRowSeparator(.hidden)
            .listRowBackground(theme.background)
        case .loaded:
            ForEach(model.sections) { (section: TrackListModel.ListSection) in
                Section {
                    ForEach(model.rows[section.range]) { (row: TrackRow) in
                        TrackButton(row: row, model: model, rotorSpace: rotorSpace)
                    }
                } header: {
                    if !section.letter.isEmpty {
                        Text(section.letter)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(theme.textSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(theme.background)
                            .accessibilityAddTraits(.isHeader)
                    }
                }
            }
        }
    }
}

/// A tappable track row of the full list.
private struct TrackButton: View {
    let row: TrackRow
    let model: TrackListModel
    let rotorSpace: Namespace.ID
    @Environment(\.theme) private var theme

    var body: some View {
        Button {
            let rows: [TrackRow] = model.rows
            if let index: Int = rows.firstIndex(where: { (candidate: TrackRow) -> Bool in candidate.id == row.id }) {
                LibraryPlayback.shared.play(rows, startAt: index)
            }
        } label: {
            TrackRowView(row: row)
        }
        .buttonStyle(.plain)
        .listRowBackground(theme.background)
        .listRowSeparatorTint(theme.separator)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(LibraryText.spoken(row))
        .accessibilityAddTraits(.isButton)
        .accessibilityRotorEntry(id: row.id, in: rotorSpace)
        .accessibilityIdentifier("library.track.\(row.id)")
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
                        .frame(maxHeight: .infinity)
                }
            }
            .frame(width: 22, height: proxy.size.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { (value: DragGesture.Value) in
                        let height: CGFloat = max(proxy.size.height, 1)
                        let index: Int = AlphaIndex.stripIndex(
                            fraction: Double(value.location.y / height), count: letters.count)
                        if index != current {
                            current = index
                            onSelect(index)
                        }
                    }
                    .onEnded { (_: DragGesture.Value) in current = nil }
            )
        }
        .frame(width: 22)
        .dynamicTypeSize(...DynamicTypeSize.large)
        // A tick on every letter change, not when the finger lifts (current back to nil).
        .sensoryFeedback(.selection, trigger: current) { (_: Int?, new: Int?) -> Bool in new != nil }
        .accessibilityHidden(true)
        .accessibilityIdentifier("library.index")
    }
}
