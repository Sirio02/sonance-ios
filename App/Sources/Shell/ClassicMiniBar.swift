import SonanceCore
import SwiftUI

/// "Barra classica" (slice 5.2, SPEC 7.6): the collapsed player as a bar above the tab bar, for people who use
/// VoiceOver or Switch Control (the floating disc is hidden in this style). Cover, title, artist, previous /
/// play-pause / next (5.2b, user request after the device test of IPA #46); a tap
/// anywhere else opens the player, which flies out of the cover's square (`ShellModel.setClassicBarArtwork`).
/// One VoiceOver element with the same actions as the mini-vinyl.
struct ClassicMiniBar: View {
    let shell: ShellModel
    @Environment(\.theme) private var theme
    @State private var showSleep = false

    private static let coverSide: CGFloat = 44

    private var row: TrackRow? { shell.player.nowPlaying }

    /// "Mini-player: titolo, artista", or "Mini-player" with an empty queue (same wording as the mini-vinyl).
    private var barLabel: Text {
        guard let row: TrackRow = row else { return Text("Mini-player: niente in riproduzione") }
        if let artist: String = row.artist {
            return Text("Mini-player: \(row.title), \(artist)")
        }
        return Text("Mini-player: \(row.title)")
    }

    var body: some View {
        bar
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(barLabel)
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("classicBar")
            .accessibilityAction { shell.openPlayer() }
            .accessibilityAction(named: Text("Apri player")) { shell.openPlayer() }
            .accessibilityAction(named: Text("Play o pausa")) { shell.togglePlayback() }
            .accessibilityAction(named: Text("Brano precedente")) { shell.player.previous() }
            .accessibilityAction(named: Text("Brano successivo")) { shell.player.next() }
            .accessibilityAction(named: Text("Timer di spegnimento")) { showSleep = true }
            .modifier(RatingAccessibility(trackID: shell.player.libraryTrackID, allowsDislike: false))
            .sheet(isPresented: $showSleep) { SleepTimerSheet(player: shell.player) }
            .onDisappear { shell.setClassicBarArtwork(nil) }
    }

    private var bar: some View {
        HStack(spacing: 12) {
            CoverThumbnail(file: row?.coverFile, points: Self.coverSide)
                .onGeometryChange(for: CGRect.self) { (proxy: GeometryProxy) -> CGRect in
                    proxy.frame(in: .global)
                } action: { (frame: CGRect) in
                    shell.setClassicBarArtwork(frame)
                }
            texts
            Spacer(minLength: 4)
            HStack(spacing: 0) {
                transportButton(symbol: "backward.fill", identifier: "classicBar.previous") { shell.player.previous() }
                playButton
                transportButton(symbol: "forward.fill", identifier: "classicBar.next") { shell.player.next() }
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, 4)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, minHeight: 56)
        .background(theme.surface)
        .contentShape(Rectangle())
        .onTapGesture { shell.openPlayer() }
        .overlay(alignment: .top) {
            Rectangle()
                .fill(theme.separator)
                .frame(height: 1 / 3)
        }
        // Capped like the tab bar so the bar never eats the screen at accessibility sizes.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private var texts: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let row: TrackRow = row {
                Text(row.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.textPrimary)
                    .lineLimit(1)
                if let artist: String = row.artist {
                    Text(artist)
                        .font(.caption)
                        .foregroundStyle(theme.textSecondary)
                        .lineLimit(1)
                }
            } else {
                Text("Niente in riproduzione")
                    .font(.subheadline)
                    .foregroundStyle(theme.textSecondary)
                    .lineLimit(2)
            }
        }
    }

    /// Previous / next: 44 pt targets, disabled with an empty queue. Inside the bar's single VoiceOver element,
    /// which already has the "Brano precedente" / "Brano successivo" actions.
    private func transportButton(
        symbol: String, identifier: String, action: @escaping @MainActor () -> Void
    ) -> some View {
        Button {
            action()
        } label: {
            Image(systemName: symbol)
                .font(.body)
                .foregroundStyle(theme.textPrimary)
                .frame(width: 44, height: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(row == nil)
        .accessibilityIdentifier(identifier)
    }

    private var playButton: some View {
        Button {
            shell.togglePlayback()
        } label: {
            Image(systemName: shell.player.wantsSound ? "pause.fill" : "play.fill")
                .font(.title3)
                .foregroundStyle(theme.accent)
                .frame(width: 48, height: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(row == nil)
        .accessibilityIdentifier("classicBar.play")
    }
}
