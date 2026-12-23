import SonanceCore
import SwiftUI

/// Impostazioni → Avanzate → Misura del mood (slice 7.5): measures the library when asked, and shows the groups with
/// the numbers behind them. A page to judge by ear, not a feature.
struct MoodView: View {
    /// Tracks of a group shown here: the most typical ones. All of them are one tap further.
    private static let sampleLength: Int = 3

    private let measurement: MoodMeasurement = MoodMeasurement.shared
    @Environment(\.theme) private var theme

    init() {}

    var body: some View {
        let revision: Int = LibraryHost.shared.revision
        List {
            introduction
                .moodPlainRow(theme)
            if measurement.failed {
                LibraryErrorView(retry: { Task { await measurement.retry() } })
                    .moodPlainRow(theme)
            } else if measurement.isLoading {
                ProgressView()
                    .tint(theme.accent)
                    .frame(maxWidth: .infinity, minHeight: 80)
                    .moodPlainRow(theme)
            } else {
                MoodControls(measurement: measurement)
                    .moodPlainRow(theme)
                ForEach(measurement.digest.groups) { (group: MoodMeasurement.Group) in
                    groupRow(group)
                    ForEach(Array(group.tracks.prefix(MoodView.sampleLength))) { (track: MoodMeasurement.Track) in
                        MoodTrackButton(track: track, group: group)
                    }
                }
            }
        }
        .libraryList(identifier: "mood.page")
        .navigationTitle("Misura del mood")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: revision) { await measurement.load(revision: revision) }
    }

    private var introduction: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Sonance ascolta 75 secondi al centro di ogni brano e misura tre cose: quanto è forte (dB), quanto suona chiaro (kHz) e quanto va veloce (BPM). Poi divide i brani in sei gruppi.")
            Text("È una prova, per decidere se fare le playlist per mood: guarda se i gruppi hanno senso. I primi brani di ogni gruppo sono i più tipici, gli ultimi i più incerti.")
        }
        .font(.footnote)
        .foregroundStyle(theme.textSecondary)
        .padding(.vertical, 8)
    }

    /// An empty group has nothing to open.
    @ViewBuilder private func groupRow(_ group: MoodMeasurement.Group) -> some View {
        Group {
            if group.tracks.isEmpty {
                MoodGroupLabel(group: group)
                    .accessibilityElement(children: .combine)
            } else {
                NavigationLink {
                    MoodGroupView(groupID: group.id)
                } label: {
                    MoodGroupLabel(group: group)
                }
            }
        }
        .listRowBackground(theme.background)
        .listRowSeparatorTint(theme.separator)
        .accessibilityIdentifier("mood.group.\(group.id)")
    }
}

/// The button and how far it is. Its own view: the counts change at every track, the groups do not.
private struct MoodControls: View {
    let measurement: MoodMeasurement
    @Environment(\.theme) private var theme

    private var isActive: Bool { return measurement.phase != .idle }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                if isActive { measurement.stop() } else { measurement.start() }
            } label: {
                if isActive {
                    Label("Ferma", systemImage: "stop.fill")
                } else if measurement.doneCount == 0 {
                    Label("Avvia la misura", systemImage: "waveform")
                } else {
                    Label("Continua la misura", systemImage: "waveform")
                }
            }
            .buttonStyle(LibraryButtonStyle(prominent: !isActive))
            .disabled(!isActive && !measurement.canStart)
            .accessibilityIdentifier("mood.start")
            if measurement.total > 0 {
                ProgressView(value: Double(measurement.doneCount), total: Double(measurement.total)) {
                    Text("\(measurement.doneCount) di \(measurement.total) brani")
                        .foregroundStyle(theme.textPrimary)
                }
                .tint(theme.accent)
                .accessibilityIdentifier("mood.progress")
            }
            status
                .font(.footnote)
                .foregroundStyle(theme.textSecondary)
        }
        .padding(.vertical, 8)
    }

    @ViewBuilder private var status: some View {
        if measurement.phase == .paused {
            Text("In pausa: riprende da sola appena possibile.")
        } else if measurement.total == 0 {
            Text("Nella libreria non ci sono brani.")
        } else if measurement.pendingCount == 0 {
            Text("Tutti i brani sono misurati.")
        } else {
            Text("Lascia Sonance aperta: se passi a un'altra app la misura si ferma, poi riprende da dove era.")
        }
        if let seconds: Double = measurement.digest.secondsPerTrack {
            Text(verbatim: MoodText.pace(secondsPerTrack: seconds, pending: measurement.pendingCount))
        }
        if measurement.unreadableCount > 0 {
            Text("File non leggibili: \(measurement.unreadableCount)")
        }
    }
}

/// Name, what to expect, count and means of a group. One above the other: it holds at any text size.
private struct MoodGroupLabel: View {
    let group: MoodMeasurement.Group
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: MoodText.title(group.result.group))
                .font(.headline)
                .foregroundStyle(theme.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Text(verbatim: MoodText.description(group.result.group))
                .font(.subheadline)
                .foregroundStyle(theme.textSecondary)
            Text(verbatim: counts)
                .font(.footnote.monospacedDigit())
                .foregroundStyle(theme.textSecondary)
        }
        .padding(.top, 12)
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var counts: String {
        let count: String = LibraryText.trackCount(group.tracks.count)
        guard let means: String = MoodText.means(group.result) else { return count }
        return count + " · " + String(localized: "in media \(means)")
    }
}

/// A track with its three numbers; a tap plays the group from it.
private struct MoodTrackButton: View {
    let track: MoodMeasurement.Track
    let group: MoodMeasurement.Group
    @Environment(\.theme) private var theme

    var body: some View {
        PlayableTrackButton(
            row: track.row, identifier: "mood.track.\(track.id)", detail: MoodText.spoken(track.features),
            rows: { group.tracks.map { (item: MoodMeasurement.Track) -> TrackRow in item.row } }
        ) {
            VStack(alignment: .leading, spacing: 2) {
                PlayingTitle(trackID: track.id, title: track.row.title, color: theme.textPrimary)
                Text(verbatim: track.row.artist ?? String(localized: "Artista sconosciuto"))
                    .font(.subheadline)
                    .foregroundStyle(theme.textSecondary)
                    .lineLimit(2)
                Text(verbatim: MoodText.numbers(track.features))
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(theme.textSecondary)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
    }
}

/// All the tracks of a group. It reads the group again at every change: the measuring may still be going on.
private struct MoodGroupView: View {
    let groupID: Int
    private let measurement: MoodMeasurement = MoodMeasurement.shared
    @Environment(\.theme) private var theme

    init(groupID: Int) {
        self.groupID = groupID
    }

    private var group: MoodMeasurement.Group? {
        return measurement.digest.groups.first { (group: MoodMeasurement.Group) -> Bool in group.id == groupID }
    }

    var body: some View {
        List {
            if let group: MoodMeasurement.Group = group {
                MoodGroupLabel(group: group)
                    .accessibilityElement(children: .combine)
                    .moodPlainRow(theme)
                ForEach(group.tracks) { (track: MoodMeasurement.Track) in
                    MoodTrackButton(track: track, group: group)
                }
            }
        }
        .libraryList(identifier: "mood.group.page")
        .navigationTitle(Text(verbatim: MoodGroup(rawValue: groupID).map(MoodText.title) ?? ""))
        .navigationBarTitleDisplayMode(.inline)
    }
}

private extension View {
    func moodPlainRow(_ theme: ThemeColors) -> some View {
        return listRowSeparator(.hidden).listRowBackground(theme.background)
    }
}
