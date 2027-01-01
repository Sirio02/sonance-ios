import SonanceCore
import SwiftUI
import UIKit

/// The pages Ascolti pushes by value. The statistics go on to album and artist pages (`LibraryDestination`), so the stack's
/// path holds both kinds.
enum ListensPage: Hashable {
    case statistics
    case yearRecord
    case sound
    case archive
    case information
    /// The hidden workshop: the self-test, the report and the log.
    case officina
}

/// The fourth tab, "Ascolti" (slice 10.4, ADR 0061 #11): what was heard in a period, at once, then the doors to Suono,
/// Archivio and Informazioni.
struct ListensTab: View {
    let player: PlayerModel
    let vinyl: VinylLab
    let shell: ShellModel

    @Environment(\.theme) private var theme
    /// Shared with the whole statistics page: one period, one read.
    @State private var model: StatisticsModel = StatisticsModel()
    /// Holds two kinds of value (`ListensPage`, `LibraryDestination`).
    @State private var path: NavigationPath = NavigationPath()

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                ListensOverview(model: model)
            }
            .reportsScrollToShell()
            .background(theme.background)
            .endsAboveTabBar()
            .navigationTitle("Ascolti")
            .navigationDestination(for: ListensPage.self) { (page: ListensPage) in
                switch page {
                case .statistics: StatisticsView(model: model)
                case .yearRecord: YearRecordPage(model: model)
                case .sound: SoundPage(player: player)
                case .archive: ArchivePage()
                case .information: InformationPage(openOfficina: { path.append(ListensPage.officina) })
                case .officina: OfficinaView(player: player, vinyl: vinyl, shell: shell)
                }
            }
            .libraryDestinations()
        }
        // On the stack, not on its root: a pushed page keeps being served.
        .modifier(StatisticsLoader(model: model))
    }
}

/// Reads the statistics when the tab is on screen, and again after a listen, a change of the library or a new day. Its own
/// modifier: what it watches does not redraw the tab.
private struct StatisticsLoader: ViewModifier {
    let model: StatisticsModel
    @Environment(\.isTabVisible) private var isTabVisible

    func body(content: Content) -> some View {
        let revision: String = "\(LibraryHost.shared.revision).\(PlaylistLibrary.shared.revision)"
        content
            .task(id: "\(model.period.rawValue).\(revision).\(model.attempt).\(isTabVisible)") {
                if isTabVisible { await model.load(revision: revision) }
            }
            // Midnight, another time zone, a clock set by hand: the periods move. UIKit posts it on the main thread.
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) {
                (_: Notification) in
                model.reload()
            }
    }
}

/// The content of the page, top to bottom.
private struct ListensOverview: View {
    let model: StatisticsModel

    var body: some View {
        let margin: CGFloat = CGFloat(PageMetrics.margin)
        VStack(alignment: .leading, spacing: CGFloat(Spacing.m)) {
            PeriodChips(
                selection: model.period, identifier: "listens.period", margin: margin,
                choose: { (period: ListeningPeriod) in model.period = period })
            VStack(alignment: .leading, spacing: CGFloat(Spacing.m)) {
                if model.failed {
                    LibraryErrorView(retry: { model.reload() })
                        .cardContainer()
                } else {
                    HeardCard(page: model.page)
                    if let page: StatisticsPage = model.page, !page.tracks.isEmpty {
                        TopTracksCard(tracks: page.tracks)
                    }
                }
                if let record: YearRecord = model.yearRecord {
                    YearRecordCard(record: record)
                }
                ListensTiles()
            }
            .padding(.horizontal, margin)
        }
        .padding(.vertical, CGFloat(Spacing.s))
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
