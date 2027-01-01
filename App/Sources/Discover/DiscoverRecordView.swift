import SonanceCore
import SonanceServices
import SwiftUI

/// The page of a record: cover, title, artist and year at once, the tracks when the archive answers, the licence and the
/// link to the item. "Ascolta" and a tap on a track play it on the disc without adding it (slice 8.2, ADR 0052).
struct DiscoverRecordView: View {
    let summary: DiscoverSummary

    @State private var model: DiscoverRecordModel
    /// "Riprova" taps: a new one restarts the lookup at once.
    @State private var attempt: Int = 0
    /// The guests of this record, in the order of its tracks.
    @State private var trackIDs: [Int64] = []
    @State private var isShown: Bool = false
    @Environment(\.theme) private var theme
    @Environment(\.isTabVisible) private var isTabVisible
    @Environment(\.scenePhase) private var scenePhase
    private var access: DiscoverState = DiscoverState()

    init(summary: DiscoverSummary) {
        self.summary = summary
        _model = State(initialValue: DiscoverRecordModel(id: summary.id, environment: DiscoverEnvironment.app))
    }

    var body: some View {
        let availability: DiscoverAvailability = access.availability
        let isWatched: Bool = isTabVisible && scenePhase != .background
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                header
                content(availability)
            }
            .padding(16)
        }
        .reportsScrollToShell()
        .background(theme.background)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("discover.page")
        .navigationTitle(summary.title)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: "\(attempt).\(isWatched).\(availability == .ready)") {
            if isWatched { await model.load() }
        }
        .onChange(of: model.record, initial: true) { (_: DiscoverRecord?, record: DiscoverRecord?) in
            guard let record: DiscoverRecord = record else { return }
            trackIDs = GuestShelf.shared.rows(of: record).map(\.id)
            GuestShelf.shared.prepareLook(of: record)
        }
        .task(id: "\(LibraryHost.shared.revision).\(model.record != nil)") {
            if let record: DiscoverRecord = model.record { await DiscoverKeeper.shared.refresh(record) }
        }
        .onAppear { isShown = true }
        .onDisappear {
            isShown = false
            if let first: Int64 = trackIDs.first { GuestShelf.shared.endPreload(first) }
        }
        .onChange(of: preloadID, initial: true) { (before: Int64?, now: Int64?) in
            if let before: Int64 = before, before != now { GuestShelf.shared.endPreload(before) }
            if let now: Int64 = now { GuestShelf.shared.preload(now) }
        }
    }

    /// The first track is brought ahead while the page is on screen, on Wi-Fi only (the user's choice, 12-25).
    private var preloadID: Int64? {
        let connectivity: Connectivity = Connectivity.shared
        guard isShown, isTabVisible, scenePhase != .background, connectivity.isOnline, !connectivity.isMetered,
            access.availability == .ready, let record: DiscoverRecord = model.record,
            DiscoverKeeper.shared.isKnown(record), trackIDs.count == record.tracks.count,
            DiscoverKeeper.shared.libraryRows(of: record).first == .some(nil) else { return nil }
        return trackIDs.first
    }

    private var header: some View {
        VStack(spacing: 6) {
            DiscoverPicture(
                id: summary.id, coverFile: model.record?.coverFileName, points: 300, flexible: true)
                .frame(maxWidth: 300)
                .padding(.bottom, 8)
            Text(verbatim: summary.title)
                .brandFont(.playerTitle)
                .foregroundStyle(theme.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Text(verbatim: summary.artist)
                .font(.headline)
                .foregroundStyle(theme.textSecondary)
            if let year: Int = summary.year {
                Text(verbatim: String(year))
                    .font(.subheadline)
                    .foregroundStyle(theme.textSecondary)
            }
            if let record: DiscoverRecord = model.record {
                Text(verbatim: DiscoverText.facts(record, spoken: false))
                    .font(.subheadline)
                    .foregroundStyle(theme.textSecondary)
                    .accessibilityLabel(Text(verbatim: DiscoverText.facts(record, spoken: true)))
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func content(_ availability: DiscoverAvailability) -> some View {
        if let record: DiscoverRecord = model.record {
            if trackIDs.count == record.tracks.count {
                let shown: [Int64] = GuestListening.shownRows(record).map(\.id)
                GuestListenCard(record: record, trackIDs: shown)
                DiscoverKeepCard(record: record)
                ForEach(Array(record.tracks.enumerated()), id: \.offset) { (index: Int, track: DiscoverTrack) in
                    DiscoverTrackRow(track: track, trackID: shown[index], recordArtist: record.summary.artist) {
                        GuestListening.tap(record, at: index)
                    }
                }
            }
            links(record.summary.license)
        } else if model.isGone {
            // Gone from the site, or its files are not ones the app can play: the item's page says which.
            DiscoverNotice(text: "Sonance non può mostrare i brani di questo disco.", identifier: "discover.empty")
            links(summary.license)
        } else {
            pending(availability)
            links(summary.license)
        }
    }

    /// No tracks yet: why.
    @ViewBuilder
    private func pending(_ availability: DiscoverAvailability) -> some View {
        switch availability {
        case .offline:
            DiscoverNotice(text: DiscoverText.problem(.offline), identifier: "discover.offline")
        case .ready:
            if model.isWaiting {
                DiscoverNotice(
                    text: DiscoverText.problem(.busy), identifier: "discover.busy", button: "Riprova",
                    action: { attempt += 1 })
            } else {
                ProgressView()
                    .tint(theme.accent)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .accessibilityLabel(Text("Cerco l'elenco dei brani…"))
            }
        }
    }

    private func links(_ license: CreativeCommonsLicense) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Licenza")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(theme.textSecondary)
                .accessibilityAddTraits(.isHeader)
            if let url: URL = URL(string: license.url) {
                Link(destination: url) {
                    Text(verbatim: license.name)
                        .frame(minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier("discover.license")
            }
            if let url: URL = DiscoverProvider.pageURL(id: summary.id) {
                Link(destination: url) {
                    Text("Apri su Internet Archive")
                        .frame(minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier("discover.source")
            }
        }
        .foregroundStyle(theme.accent)
        .multilineTextAlignment(.leading)
        .padding(.top, 8)
    }
}

/// Number, title, the artist when it is not the record's, and length. A tap plays the record from here.
private struct DiscoverTrackRow: View {
    let track: DiscoverTrack
    let trackID: Int64
    let recordArtist: String
    let action: @MainActor () -> Void
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Button(action: action) { content }
            .buttonStyle(.plain)
            .disabled(GuestShelf.shared.isGone(trackID))
            // The light of the playing row, as in the library: to the page's edges, half of the gap above and below.
            .background {
                PlayingRowBackground(trackID: trackID)
                    .padding(.horizontal, -CGFloat(PageMetrics.margin))
                    .padding(.vertical, -8)
            }
            .accessibilityElement(children: .combine)
            .accessibilityValue(Text(verbatim: arrival))
            .accessibilityAddTraits(PlayingMark.isCurrent(trackID) ? [.isButton, .isSelected] : .isButton)
            .accessibilityIdentifier("discover.track.\(track.number)")
    }

    /// Said for the track on its way, shown only by the ring in place of its number.
    private var arrival: String {
        guard GuestListening.awaited(among: [trackID]) != nil else { return "" }
        let state: GuestState = GuestShelf.shared.state(of: trackID)
        guard case .arriving = state else { return "" }
        return GuestText.status(state) ?? ""
    }

    private var content: some View {
        let isLarge: Bool = typeSize.isAccessibilitySize
        let layout: AnyLayout = isLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        return layout {
            GuestNumber(trackID: trackID, number: track.number)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: track.title)
                    .fontWeight(PlayingMark.isCurrent(trackID) ? .semibold : .regular)
                    .foregroundStyle(PlayingMark.isCurrent(trackID) ? theme.accent : theme.textPrimary)
                if track.artist != recordArtist {
                    Text(verbatim: track.artist)
                        .font(.caption)
                        .foregroundStyle(theme.textSecondary)
                }
                if GuestShelf.shared.isGone(trackID) {
                    Text("Questo brano non è più nell'archivio.")
                        .font(.caption)
                        .foregroundStyle(theme.textSecondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let seconds: Double = track.seconds {
                Text(verbatim: LibraryText.duration(ms: Int((seconds * 1000).rounded())))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(theme.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
    }
}
