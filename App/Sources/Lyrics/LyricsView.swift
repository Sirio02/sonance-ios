import SonanceCore
import SwiftUI
import UIKit

/// The small balloon of a track with its words on the device. Its own view: a new text re-renders this mark,
/// not the row.
struct LyricsMark: View {
    let trackID: Int64
    @Environment(\.theme) private var theme

    var body: some View {
        if LyricsLibrary.shared.hasWords(trackID) {
            TextGlyph(.lyrics, size: 15, relativeTo: .caption)
                .foregroundStyle(theme.textSecondary)
                .accessibilityElement()
                .accessibilityLabel(Text("Testo disponibile"))
        }
    }
}

/// The lyrics of the current track (I-17): timed lines that follow the music, or what there is instead. White on the
/// player's ink, or on the cover's colour in full screen.
struct LyricsPane: View {
    let player: PlayerModel
    let disc: DiscModel
    let lyrics: LyricsModel
    let immersive: Bool

    var body: some View {
        Group {
            switch lyrics.content {
            case .loading:
                ProgressView()
                    .tint(.white)
                    .accessibilityLabel(Text("Cerco il testo"))
            case .synced(let timeline):
                KaraokeLines(
                    player: player, disc: disc, lyrics: lyrics, lines: timeline.lines, immersive: immersive)
            case .plain(let text): PlainLyrics(text: text, immersive: immersive)
            case .instrumental: notice("Brano strumentale", glyph: .note, action: nil)
            case .missing: notice("Nessun testo trovato", glyph: .lyrics, action: "Cerca di nuovo")
            case .removed: notice("Testo rimosso", glyph: .lyrics, action: "Cerca di nuovo")
            case .unrecognized:
                notice("Prima va riconosciuto il brano", glyph: .question, action: nil)
            case .unavailable:
                notice("Il testo non è disponibile adesso", glyph: .offline, action: "Riprova")
            case .guest:
                notice("I testi si cercano solo per i brani della tua libreria", glyph: .lyrics, action: nil)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .top) {
            if lyrics.saysNothingBetter {
                Text("Nessun testo migliore trovato")
                    .font(.footnote.weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color(white: 0.2), in: Capsule())
                    .foregroundStyle(Color.white)
                    .allowsHitTesting(false)
            }
        }
        .accessibilityIdentifier("lyrics.pane")
        // Gone after a few seconds: VoiceOver is told when it appears.
        .onChange(of: lyrics.saysNothingBetter) { (_: Bool, says: Bool) in
            if says {
                AccessibilityNotification.Announcement(String(localized: "Nessun testo migliore trovato")).post()
            }
        }
    }

    private func notice(_ title: LocalizedStringKey, glyph: Glyph, action: LocalizedStringKey?) -> some View {
        VStack(spacing: 12) {
            TextGlyph(glyph, size: 40, relativeTo: .title)
            Text(title)
                .font(.headline)
                .multilineTextAlignment(.center)
            if let action: LocalizedStringKey = action, let row: TrackRow = player.nowPlaying {
                Button(action) {
                    Task { await lyrics.searchAgain(row) }
                }
                .buttonStyle(LibraryButtonStyle(prominent: true, fillsWidth: false))
                .accessibilityIdentifier("lyrics.search")
            }
        }
        .foregroundStyle(Color.white.opacity(0.85))
        .padding(.horizontal, 24)
    }
}

/// Untimed words: scrolled by hand.
private struct PlainLyrics: View {
    let text: String
    let immersive: Bool

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Text("Testo non sincronizzato")
                    .font(.caption)
                    .foregroundStyle(Color.white.opacity(0.7))
                Text(verbatim: text)
                    .font(immersive ? .title2.weight(.semibold) : .title3)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
        }
        .foregroundStyle(Color.white)
        .accessibilityIdentifier("lyrics.plain")
    }
}

/// The timed lines: the one being sung is lit and stays in the middle; a tap goes there. A scroll by hand
/// stops the following for a few seconds.
private struct KaraokeLines: View {
    let player: PlayerModel
    let disc: DiscModel
    let lyrics: LyricsModel
    let lines: [LyricLine]
    let immersive: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    /// The finger moved the text: it is theirs until the pause below is over.
    @State private var browsing = false
    @State private var resumeTask: Task<Void, Never>?

    private static let resumeDelay: Double = 3

    var body: some View {
        let current: Int? = lyrics.activeIndex
        GeometryReader { geometry in
            ScrollViewReader { (proxy: ScrollViewProxy) in
                ScrollView {
                    LazyVStack(spacing: immersive ? 22 : 12) {
                        ForEach(lines.indices, id: \.self) { (index: Int) in
                            line(index, current: current)
                                .id(index)
                        }
                    }
                    .padding(.horizontal, 20)
                    // The first and the last line reach the middle too.
                    .padding(.vertical, geometry.size.height / 2)
                }
                .scrollIndicators(.hidden)
                .onScrollPhaseChange { _, phase in
                    if phase == .interacting { browse() } else if phase == .idle && browsing { resumeLater(proxy) }
                }
                .onChange(of: current) { _, index in
                    follow(index, proxy: proxy)
                }
                .onAppear { proxy.scrollTo(current ?? 0, anchor: .center) }
                .onDisappear { resumeTask?.cancel() }
            }
        }
        .mask(
            LinearGradient(
                stops: [
                    Gradient.Stop(color: .clear, location: 0), Gradient.Stop(color: .black, location: 0.12),
                    Gradient.Stop(color: .black, location: 0.88), Gradient.Stop(color: .clear, location: 1),
                ],
                startPoint: .top, endPoint: .bottom))
        .accessibilityIdentifier("lyrics.lines")
    }

    private func line(_ index: Int, current: Int?) -> some View {
        let isCurrent: Bool = index == current
        let text: String = lines[index].text
        return Button {
            browsing = false
            lyrics.jump(to: index, player: player, latency: disc.outputLatency())
        } label: {
            Group {
                if text.isEmpty {
                    TextGlyph(.note, size: immersive ? 36 : 26, relativeTo: immersive ? .title : .title3, isFirm: true)
                        .foregroundStyle(Color.white.opacity(isCurrent ? 1 : 0.6))
                } else {
                    // The whole line: the source times lines, not words (12-22, a fill by estimate missed fast songs).
                    Text(verbatim: text)
                        .foregroundStyle(Color.white.opacity(isCurrent ? 1 : 0.6))
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: isCurrent)
            .font(immersive ? .title.bold() : .title3.weight(.semibold))
            .multilineTextAlignment(.center)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(text.isEmpty ? Text("Pausa strumentale") : Text(verbatim: text))
        .accessibilityHint(Text("Porta la musica a questa riga"))
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
        .accessibilityIdentifier("lyrics.line.\(index)")
    }

    private func follow(_ index: Int?, proxy: ScrollViewProxy) {
        // VoiceOver reads at its own pace: the text must not run away from its cursor.
        guard !browsing, !voiceOver else { return }
        if reduceMotion {
            proxy.scrollTo(index ?? 0, anchor: .center)
        } else {
            withAnimation(.smooth(duration: 0.35)) { proxy.scrollTo(index ?? 0, anchor: .center) }
        }
    }

    private func browse() {
        browsing = true
        resumeTask?.cancel()
    }

    private func resumeLater(_ proxy: ScrollViewProxy) {
        resumeTask?.cancel()
        resumeTask = Task {
            try? await Task.sleep(for: .seconds(Self.resumeDelay))
            guard !Task.isCancelled else { return }
            browsing = false
            follow(lyrics.activeIndex, proxy: proxy)
        }
    }
}

/// The two buttons beside the small disc: timing and text menu on the left, full screen on the right. In the record's colour,
/// as every icon of the player (ADR 0068 #7).
struct LyricsTools: View {
    let player: PlayerModel
    let lyrics: LyricsModel
    @Environment(\.theme) private var theme

    var body: some View {
        HStack {
            LyricsMenu(player: player, lyrics: lyrics)
                .tint(theme.accent)
            Spacer()
            Button {
                withAnimation(.smooth(duration: 0.3)) { lyrics.setImmersive(true) }
            } label: {
                GlyphView(.expand)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(Text("Testo a schermo intero"))
            .accessibilityIdentifier("lyrics.immersive")
        }
        .buttonStyle(.plain)
        .foregroundStyle(theme.accent)
        .padding(.horizontal, 24)
    }
}

private struct LyricsMenu: View {
    let player: PlayerModel
    let lyrics: LyricsModel

    /// The track whose words can be looked for: a guest has none (`LyricsContent.guest`).
    private var searchable: TrackRow? {
        return player.nowPlaying.flatMap { (row: TrackRow) -> TrackRow? in row.isGuest ? nil : row }
    }

    var body: some View {
        let isEmpty: Bool = lyrics.timeline == nil && searchable == nil
        Menu {
            if lyrics.timeline != nil {
                Section("Tempo del testo: \(offsetText)") {
                    Button("Anticipa di 0,1 secondi", menuGlyph: .minus) { lyrics.nudge(by: -LyricsModel.offsetStep) }
                        .accessibilityIdentifier("lyrics.earlier")
                    Button("Ritarda di 0,1 secondi", menuGlyph: .add) { lyrics.nudge(by: LyricsModel.offsetStep) }
                        .accessibilityIdentifier("lyrics.later")
                    if lyrics.offsetMs != 0 {
                        Button("Azzera", menuGlyph: .restore) { lyrics.resetOffset() }
                    }
                }
                .menuActionDismissBehavior(.disabled)  // several steps in a row
            }
            if let row: TrackRow = searchable {
                Section("Testi da LRCLIB") {
                    Button("Cerca di nuovo", menuGlyph: .refresh) {
                        Task { await lyrics.searchAgain(row) }
                    }
                    if LyricsLibrary.shared.hasWords(row.id) {
                        Button("Rimuovi testo", menuGlyph: .trash, role: .destructive) {
                            Task { await lyrics.remove(row) }
                        }
                    }
                }
            }
        } label: {
            GlyphView(.adjust)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .disabled(isEmpty)
        .opacity(isEmpty ? 0.4 : 1)
        .accessibilityLabel(Text("Opzioni del testo"))
        .accessibilityIdentifier("lyrics.menu")
    }

    private var offsetText: String {
        let seconds: Double = Double(lyrics.offsetMs) / 1000
        let number: String = seconds.formatted(
            .number.precision(.fractionLength(1)).sign(strategy: .always(includingZero: false)))
        return number + " s"
    }
}

/// "Full immersion": only the words, on the cover's colour. A tap beside a line shows the controls for a few seconds;
/// with VoiceOver they are always there.
struct ImmersiveLyrics: View {
    let player: PlayerModel
    let disc: DiscModel
    let lyrics: LyricsModel

    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.theme) private var theme
    @State private var controls = true
    /// Restarts the countdown that hides the controls.
    @State private var touches: Int = 0

    /// `-lyrics.demoControlsSeconds 120`: a UI test on a slow Simulator finds the controls still there.
    private static let controlsSeconds: Double = {
        let demo: Double = UserDefaults.standard.double(forKey: "lyrics.demoControlsSeconds")
        return demo > 0 ? demo : 4
    }()

    var body: some View {
        let shown: Bool = controls || voiceOver
        ZStack {
            background
                .contentShape(Rectangle())
                .onTapGesture { toggleControls() }
            LyricsPane(player: player, disc: disc, lyrics: lyrics, immersive: true)
                .simultaneousGesture(TapGesture().onEnded { showControls() })
                .padding(.vertical, 56)
            VStack {
                HStack {
                    Spacer()
                    button(.collapse, "Esci dallo schermo intero", id: "lyrics.exit") {
                        withAnimation(.smooth(duration: 0.3)) { lyrics.setImmersive(false) }
                    }
                }
                Spacer()
                HStack(spacing: 32) {
                    button(.previous, "Brano precedente", id: "lyrics.previous") { player.previous() }
                    button(player.wantsSound ? .pause : .play, player.wantsSound ? "Pausa" : "Play", id: "lyrics.playPause") {
                        player.toggle()
                    }
                    button(.next, "Brano successivo", id: "lyrics.next") { player.next() }
                }
            }
            .padding(.horizontal, 16)
            .opacity(shown ? 1 : 0)
            .allowsHitTesting(shown)
            .accessibilityHidden(!shown)
        }
        .task(id: touches) {
            try? await Task.sleep(for: .seconds(Self.controlsSeconds))
            if !Task.isCancelled { withAnimation(.easeOut(duration: 0.3)) { controls = false } }
        }
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { lyrics.setImmersive(false) }
    }

    /// The cover's colour, dark enough for white words (contrast above 7:1 at its lightest point).
    private var background: some View {
        let color: OKLCH? = player.nowPlaying?.palette?.disc
        let top: OKLCH = OKLCH(l: 0.30, c: min(color?.c ?? 0, 0.09), h: color?.h ?? 0)
        let bottom: OKLCH = OKLCH(l: 0.13, c: min(color?.c ?? 0, 0.04), h: color?.h ?? 0)
        return LinearGradient(
            colors: [Color(top), Color(bottom)], startPoint: .top, endPoint: .bottom
        )
        .ignoresSafeArea()
    }

    private func showControls() {
        touches &+= 1
        withAnimation(.easeOut(duration: 0.2)) { controls = true }
    }

    private func toggleControls() {
        if controls {
            withAnimation(.easeOut(duration: 0.2)) { controls = false }
        } else {
            showControls()
        }
    }

    private func button(
        _ glyph: Glyph, _ label: LocalizedStringKey, id: String, action: @escaping @MainActor () -> Void
    ) -> some View {
        Button {
            showControls()
            action()
        } label: {
            // In the record's colour as every icon of the player (ADR 0068 #7). The accent is lifted to 4.5:1 on the app's
            // surface, and the veil makes the cover's colour behind it at least as dark.
            GlyphView(glyph, size: 28)
                .foregroundStyle(theme.accent)
                .frame(width: 52, height: 52)
                .background(Color.black.opacity(0.35), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
        .accessibilityIdentifier(id)
    }
}

/// The lyrics' work while the player is on screen: reads the text of each new track, follows the music, keeps the screen
/// on. Its own empty view: a track change does not re-evaluate the player.
struct LyricsDriver: View {
    let player: PlayerModel
    let disc: DiscModel
    let lyrics: LyricsModel
    let active: Bool
    /// Background audio keeps the app running behind a locked screen: nobody reads there.
    @Environment(\.scenePhase) private var scenePhase

    private struct Key: Hashable {
        let trackID: Int64?
        let runs: Bool
        let recheck: Int
        let corrections: Int
    }

    /// Grows when the library changes under "Prima va riconosciuto il brano": the track may be recognized now.
    @State private var recheck: Int = 0

    var body: some View {
        let runs: Bool = active && lyrics.isOpen && scenePhase != .background
        let row: TrackRow? = player.nowPlaying
        let timed: Bool = runs && lyrics.timeline != nil
        Color.clear
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
            .task(id: Key(
                trackID: row?.id, runs: runs, recheck: recheck, corrections: LyricsLibrary.shared.corrections)) {
                guard runs else { return }
                let next: TrackRow? = player.queue.upNext.first.flatMap { (entry: QueueEntry) -> TrackRow? in
                    player.row(for: entry)
                }
                await lyrics.show(row, next: next)
            }
            .onChange(of: LibraryHost.shared.revision) {
                if runs && lyrics.content == .unrecognized { recheck += 1 }
            }
            .task(id: timed) {
                if timed { await lyrics.follow(player: player, disc: disc) }
            }
            .onChange(of: timed && player.isPlaying, initial: true) { _, on in lyrics.setKeepsAwake(on) }
            .onDisappear { lyrics.setKeepsAwake(false) }
    }
}
