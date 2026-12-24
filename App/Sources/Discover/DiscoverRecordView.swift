import SonanceCore
import SonanceServices
import SwiftUI

/// The page of a record: cover, title, artist and year at once, the tracks when the archive answers, the licence and the
/// link to the item. Listening and adding come later, so the tracks are not tappable.
struct DiscoverRecordView: View {
    let summary: DiscoverSummary

    @State private var model: DiscoverRecordModel
    /// "Riprova" taps: a new one restarts the lookup at once.
    @State private var attempt: Int = 0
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
        .miniVinylClearance()
        .background(theme.background)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("discover.page")
        .navigationTitle(summary.title)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: "\(attempt).\(isWatched).\(availability == .ready)") {
            if isWatched { await model.load() }
        }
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
            ForEach(record.tracks, id: \.number) { (track: DiscoverTrack) in
                DiscoverTrackRow(track: track, recordArtist: record.summary.artist)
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
        case .off(let onlineToo):
            DiscoverOffNotice(onlineToo: onlineToo)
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
        .padding(.top, 8)
    }
}

/// Number, title, the artist when it is not the record's, and length. Not tappable.
private struct DiscoverTrackRow: View {
    let track: DiscoverTrack
    let recordArtist: String
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let isLarge: Bool = typeSize.isAccessibilitySize
        let layout: AnyLayout = isLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        layout {
            Text(verbatim: String(track.number))
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(theme.textSecondary)
                .frame(minWidth: 24, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: track.title)
                    .foregroundStyle(theme.textPrimary)
                if track.artist != recordArtist {
                    Text(verbatim: track.artist)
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
        .accessibilityElement(children: .combine)
    }
}
