import SonanceCore
import SonanceData
import SwiftUI
import UIKit

/// What the catalogues propose for a track: cover, title, artists, album and year, how well it fits, and "Usa questa".
struct ProposalRow: View {
    let candidate: StoredCandidate
    /// Of the file, to compare; nil when unknown.
    let durationMs: Int?
    let isDisabled: Bool
    let use: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: CGFloat(Spacing.m)) {
                ProposalCover(releaseGroup: candidate.releaseGroupMBID)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: candidate.title)
                        .font(.headline)
                        .foregroundStyle(theme.textPrimary)
                    Text(verbatim: artists)
                        .font(.subheadline)
                        .foregroundStyle(theme.textPrimary)
                    if let line: String = albumLine {
                        Text(verbatim: line)
                            .font(.subheadline)
                            .foregroundStyle(theme.textSecondary)
                    }
                    HStack(spacing: 8) {
                        Text(verbatim: ReviewText.percentText(candidate.score))
                        if let delta: Int = durationDelta {
                            Text(verbatim: "·").accessibilityHidden(true)
                            Text(verbatim: durationText(delta))
                        }
                    }
                    .font(.footnote)
                    .foregroundStyle(theme.textSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: spoken))

            CardButton(title: "Usa questa", action: use)
                .disabled(isDisabled)
                .accessibilityLabel(Text("Usa questa: \(candidate.title), \(candidate.artist)"))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
    }

    /// As the track would show them.
    private var artists: String {
        return CreditLine.artists(AppliedMatch(candidate).artists) ?? candidate.artist
    }

    /// Not from iTunes: only its title and artist may be shown (docs/DATA_SOURCES.md).
    private var albumLine: String? {
        guard candidate.catalogSource?.isMusicBrainz == true else { return nil }
        var parts: [String] = []
        if let album: String = candidate.album, !album.isEmpty { parts.append(album) }
        if let year: Int = candidate.year { parts.append(String(year)) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Whole seconds between the candidate length and the track duration, when both are known.
    private var durationDelta: Int? {
        guard let own: Int = durationMs, let other: Int = candidate.lengthMs else { return nil }
        return Int((Double(abs(own - other)) / 1000).rounded())
    }

    private func durationText(_ delta: Int) -> String {
        if delta <= 1 { return String(localized: "stessa durata") }
        return String(localized: "durata diversa di \(delta) s")
    }

    private var spoken: String {
        var parts: [String] = [candidate.title, artists]
        if let line: String = albumLine { parts.append(line) }
        parts.append(String(localized: "corrispondenza") + " " + ReviewText.percentText(candidate.score))
        if let delta: Int = durationDelta { parts.append(durationText(delta)) }
        return parts.joined(separator: ", ")
    }
}

/// The cover of a proposal, in the same frame as those of the library; the blank record until it is here, or without one.
private struct ProposalCover: View {
    private static let points: CGFloat = 56
    let releaseGroup: String?
    @Environment(\.displayScale) private var displayScale
    @State private var image: UIImage? = nil

    var body: some View {
        CoverThumbnail(file: nil, points: Self.points)
            .overlay {
                if let image: UIImage = image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: Self.points, height: Self.points)
                        .clipShape(HandSquare(key: releaseGroup, points: Self.points))
                }
            }
            .accessibilityHidden(true)
            .task(id: releaseGroup) {
                image = nil
                guard let releaseGroup, !releaseGroup.isEmpty,
                    let lookup: TrackLookup = RecognitionCoordinator.shared.lookup,
                    let data: Data = await lookup.cover(releaseGroup: releaseGroup), !Task.isCancelled
                else { return }
                let side: CGFloat = Self.points * displayScale
                let small: UIImage? = await UIImage(data: data)?.byPreparingThumbnail(ofSize: CGSize(width: side, height: side))
                if !Task.isCancelled { image = small }
            }
    }
}

extension UIApplication {
    /// Whatever field is being typed in: the proposals need the room.
    func closeKeyboard() {
        sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}

/// How the lookup of a form is going, under its button. The proposals themselves are rows of the page.
struct LookupStatus: View {
    let phase: TrackLookupModel.Phase
    @Environment(\.theme) private var theme

    var body: some View {
        switch phase {
        case .idle, .found:
            EmptyView()
        case .searching:
            HStack(spacing: CGFloat(Spacing.s)) {
                ProgressView()
                    .tint(theme.accent)
                Text("Cerco nei cataloghi…")
                    .font(.subheadline)
                    .foregroundStyle(theme.textSecondary)
            }
            .frame(minHeight: 44)
            .accessibilityElement(children: .combine)
        case .nothing:
            MailboxNotice(text: String(localized: "Niente con queste parole. Prova a cambiare titolo o artista."), glyph: .search)
                .accessibilityIdentifier("lookup.nothing")
        case .later:
            MailboxNotice(
                text: Connectivity.shared.isOnline
                    ? String(localized: "I cataloghi non rispondono. Riprova tra poco.")
                    : String(localized: "Sei offline: la ricerca ha bisogno della rete."),
                glyph: Connectivity.shared.isOnline ? .warning : .offline)
                .accessibilityIdentifier("lookup.later")
        }
    }
}
