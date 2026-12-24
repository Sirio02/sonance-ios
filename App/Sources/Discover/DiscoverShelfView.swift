import SonanceCore
import SwiftUI

/// The shelf of a genre: a grid of records drawn at random, "Altri dischi" at its end, pull to draw a new one.
struct DiscoverShelfView: View {
    let genre: DiscoverGenre

    @State private var model: DiscoverShelfModel
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize
    private var access: DiscoverState = DiscoverState()

    init(genre: DiscoverGenre) {
        self.genre = genre
        _model = State(initialValue: DiscoverShelfModel(genre: genre, environment: DiscoverEnvironment.app))
    }

    var body: some View {
        let availability: DiscoverAvailability = access.availability
        Group {
            switch availability {
            case .off(let onlineToo):
                DiscoverOffView(onlineToo: onlineToo)
            case .ready, .offline:
                shelf(isOffline: availability == .offline)
            }
        }
        .background(theme.background)
        .navigationTitle(DiscoverText.genre(genre))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: availability == .ready) { model.appear() }
        .onDisappear { model.disappear() }
    }

    private func shelf(isOffline: Bool) -> some View {
        let columns: [GridItem] = Array(
            repeating: GridItem(.flexible(), spacing: 16, alignment: .top), count: typeSize.isAccessibilitySize ? 1 : 2)
        return ScrollView {
            VStack(spacing: 20) {
                LazyVGrid(columns: columns, spacing: 20) {
                    ForEach(model.records) { (record: DiscoverSummary) in
                        NavigationLink(value: DiscoverDestination.record(record)) {
                            DiscoverTile(record: record)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("discover.record.\(record.id)")
                    }
                }
                footer(isOffline: isOffline)
            }
            .padding(16)
        }
        .miniVinylClearance()
        .refreshable { await model.refresh() }
    }

    @ViewBuilder
    private func footer(isOffline: Bool) -> some View {
        if model.isLoading {
            ProgressView()
                .tint(theme.accent)
                .frame(maxWidth: .infinity, minHeight: 48)
                .accessibilityLabel(Text("Cerco nell'archivio"))
        } else if isOffline {
            DiscoverNotice(text: DiscoverText.problem(.offline), identifier: "discover.offline")
        } else if let problem: DiscoverProblem = model.problem {
            DiscoverNotice(
                text: DiscoverText.problem(problem),
                identifier: problem == .nothing ? "discover.empty" : "discover.busy", button: "Riprova",
                action: { model.retry() })
        } else if !model.records.isEmpty {
            Button("Altri dischi") { model.more() }
                .buttonStyle(LibraryButtonStyle(prominent: false))
                .accessibilityIdentifier("discover.more")
        }
    }
}

/// A cover with its title and artist, one VoiceOver element.
private struct DiscoverTile: View {
    let record: DiscoverSummary
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            DiscoverPicture(id: record.id, points: 180, flexible: true)
            Text(verbatim: record.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(theme.textPrimary)
            Text(verbatim: record.artist)
                .font(.subheadline)
                .foregroundStyle(theme.textSecondary)
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
