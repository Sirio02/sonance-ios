import Foundation
import Observation
import QuartzCore
import SonanceCore
import SonanceData

/// What the lyrics area shows for the current track.
enum LyricsContent: Equatable, Sendable {
    case loading
    case synced(LyricsTimeline)
    case plain(String)
    case instrumental
    case missing
    /// Taken away by the user.
    case removed
    /// The title is still the file's name: it is not sent to anybody.
    case unrecognized
    /// LRCLIB is busy or there is no network.
    case unavailable
    /// A track of "Scopri": no text is looked for or kept.
    case guest
}

/// The player's lyrics (slice 6.3-6.4, ADR 0046, I-17): open or not, full screen or not, the text of the current track
/// and the line being sung. The line follows the music as heard (`DiscModel.heardSeconds`); it is checked 30 times a
/// second while the text is on screen and the music plays, and never otherwise.
@MainActor
@Observable
final class LyricsModel {
    static let shared: LyricsModel = LyricsModel()

    /// The lyrics are open: small disc on top, no scratch (the user's choice).
    private(set) var isOpen = false
    /// Only the text, on the whole screen.
    private(set) var isImmersive = false
    private(set) var content: LyricsContent = .loading
    private(set) var trackID: Int64?
    private(set) var offsetMs: Int = 0
    /// The line on screen; nil before the first one.
    private(set) var activeIndex: Int?

    /// After a tap on a line the text stays there until the sound arrives (the output's latency).
    @ObservationIgnored private var holdUntil: Double = 0
    @ObservationIgnored private var offsetTask: Task<Void, Never>?
    /// The self-test's own text: no track and no network change it.
    @ObservationIgnored private var testTimeline: LyricsTimeline?
    @ObservationIgnored private var openBeforeTest = false
    /// Called at every change of line by the clock, with the heard position in the file (self-test).
    @ObservationIgnored var onLineChange: ((_ index: Int, _ heardMs: Int) -> Void)?
    /// "Cerca di nuovo" found nothing better: said for a few seconds.
    private(set) var saysNothingBetter = false

    static let offsetStep: Int = 100
    /// Seconds between two checks of the line: playing, and at rest (a seek while paused).
    private static let playingInterval: Double = 1.0 / 30
    private static let restInterval: Double = 0.25

    init() {}

    var timeline: LyricsTimeline? {
        if case .synced(let timeline) = content { return timeline }
        return nil
    }

    func toggle() {
        isOpen.toggle()
        if !isOpen { isImmersive = false }
    }

    func setImmersive(_ on: Bool) {
        isImmersive = on && isOpen
    }

    // MARK: Text

    /// Shows the text of `row`, looking for it when it is time to, then prepares the next track of the queue.
    /// Cancelled with the view's task.
    func show(_ row: TrackRow?, next: TrackRow?) async {
        if let testTimeline {
            content = .synced(testTimeline)
            return
        }
        guard let row: TrackRow = row else {
            trackID = nil
            content = .missing
            return
        }
        if row.isGuest {
            trackID = row.id
            offsetMs = 0
            activeIndex = nil
            content = .guest
            return
        }
        let library: LyricsLibrary = LyricsLibrary.shared
        if trackID != row.id {
            trackID = row.id
            offsetMs = 0
            activeIndex = nil
            content = .loading
        }
        let record: TrackLyricsRecord? = await library.stored(row.id)
        if Task.isCancelled { return }
        let asks: Bool = await library.needsLookup(row.id, record: record)
        if Task.isCancelled { return }
        if asks {
            if let record: TrackLyricsRecord = record { apply(record) }  // an old miss, while it is asked again
            await search(row, known: record)
        } else {
            apply(record)
        }
        guard !Task.isCancelled, let next: TrackRow = next, next.id != row.id, !next.isGuest else { return }
        let nextRecord: TrackLyricsRecord? = await library.stored(next.id)
        if await library.needsLookup(next.id, record: nextRecord), !Task.isCancelled {
            _ = await library.lookup(next.id, priority: .background)
        }
    }

    /// "Cerca di nuovo": also after a text was removed.
    func searchAgain(_ row: TrackRow) async {
        content = .loading
        let known: TrackLyricsRecord? = await LyricsLibrary.shared.stored(row.id)
        // "Nothing better" only when LRCLIB did answer.
        guard await search(row, known: known) == .stored, let known: TrackLyricsRecord = known, known.kind.hasText,
            trackID == row.id,
            content == Self.content(of: known)
        else { return }
        saysNothingBetter = true
        try? await Task.sleep(for: .seconds(3))
        saysNothingBetter = false
    }

    /// Nil when it was cut short.
    @discardableResult
    private func search(_ row: TrackRow, known: TrackLyricsRecord?) async -> LyricsLibrary.LookupResult? {
        // The notice about recognition stays while it is checked again: no flicker during a long recognition.
        if known == nil && content != .unrecognized { content = .loading }
        let result: LyricsLibrary.LookupResult = await LyricsLibrary.shared.lookup(row.id, priority: .visible)
        guard !Task.isCancelled, trackID == row.id else { return nil }
        switch result {
        case .stored:
            let record: TrackLyricsRecord? = await LyricsLibrary.shared.stored(row.id)
            if !Task.isCancelled && trackID == row.id { apply(record) }
        case .unrecognized: content = .unrecognized
        case .later:
            if let known: TrackLyricsRecord = known, known.kind != .missing && known.kind != .removed {
                apply(known)  // what was there is better than an error
            } else {
                content = .unavailable
            }
        }
        return result
    }

    func remove(_ row: TrackRow) async {
        await LyricsLibrary.shared.remove(row.id)
        if trackID == row.id { content = .removed }
    }

    private func apply(_ record: TrackLyricsRecord?) {
        guard let record: TrackLyricsRecord = record else {
            content = .missing
            return
        }
        offsetMs = record.offsetMs
        content = Self.content(of: record)
    }

    nonisolated static func content(of record: TrackLyricsRecord) -> LyricsContent {
        switch record.kind {
        case .missing: return .missing
        case .removed: return .removed
        case .instrumental: return .instrumental
        case .plain: return record.plain.map { (text: String) -> LyricsContent in .plain(text) } ?? .missing
        case .synced:
            let lines: [LyricLine] = LRCParser.parse(record.synced ?? "")
            if !lines.isEmpty { return .synced(LyricsTimeline(lines: lines)) }
            return record.plain.map { (text: String) -> LyricsContent in .plain(text) } ?? .missing
        }
    }

    // MARK: Time

    /// Moves the text by `milliseconds` against the music (positive = later) and remembers it for the track.
    func nudge(by milliseconds: Int) {
        setOffset(LyricsRules.clampedOffset(offsetMs + milliseconds))
    }

    func resetOffset() { setOffset(0) }

    private func setOffset(_ value: Int) {
        guard value != offsetMs, let trackID: Int64 = trackID else { return }
        offsetMs = value
        let previous: Task<Void, Never>? = offsetTask
        offsetTask = Task {
            await previous?.value
            await LyricsLibrary.shared.setOffset(trackID, milliseconds: value)
        }
    }

    /// A tap on a line: the music goes there.
    func jump(to index: Int, player: PlayerModel, latency: Double) {
        guard let sung: Int = timeline?.seekMs(forLine: index, offsetMs: offsetMs) else { return }
        let target: Int = sung - cutMs(player)
        // A line after the end of the cut is never sung: going there would only change track.
        if player.currentDuration > 0, Double(target) / 1000 >= player.currentDuration { return }
        activeIndex = index
        holdUntil = CACurrentMediaTime() + max(0.5, latency + 0.3)  // AirPlay holds the sound for 2 s
        player.seek(to: Double(max(target, 0)) / 1000)
    }

    /// The text is in the file's time, the player in that of the track, which may start later (ADR 0064). The self-test's
    /// own text is in the player's.
    private func cutMs(_ player: PlayerModel) -> Int {
        guard testTimeline == nil, let row: TrackRow = player.nowPlaying, row.id == trackID else { return 0 }
        return (row.fileMs.map { (ms: Int) -> TrackTrim in row.trim.within(fileMs: ms) } ?? row.trim).offsetMs
    }

    /// Follows the music while the text is on screen (the view's task: cancelled when it is not).
    func follow(player: PlayerModel, disc: DiscModel) async {
        while !Task.isCancelled {
            updateLine(player: player, disc: disc)
            let interval: Double = player.isPlaying ? Self.playingInterval : Self.restInterval
            try? await Task.sleep(for: .seconds(interval))
        }
    }

    private func updateLine(player: PlayerModel, disc: DiscModel) {
        guard let timeline: LyricsTimeline = timeline else { return }
        let now: Double = CACurrentMediaTime()
        let heardMs: Int = Self.milliseconds(disc.heardSeconds(player: player, at: now)) + cutMs(player)
        let index: Int? = timeline.activeIndex(atMs: heardMs, offsetMs: offsetMs)
        guard index != activeIndex else { return }
        if now < holdUntil && (index ?? -1) < (activeIndex ?? -1) { return }
        activeIndex = index
        if let index: Int = index { onLineChange?(index, heardMs) }
    }

    /// Rounded: 2.01 s is 2009.9999 ms in floating point, and would fall before the line that starts there.
    nonisolated static func milliseconds(_ seconds: Double) -> Int {
        return Int((min(max(seconds, 0), 1_000_000) * 1000).rounded())
    }

    /// The screen stays on while the words move.
    func setKeepsAwake(_ on: Bool) {
        KeepAwake.shared.set(on, for: .lyrics)
    }

    // MARK: Self-test

    /// Closes the lyrics for the test (the scratch steps need the whole disc).
    func beginSelfTest() {
        openBeforeTest = isOpen
        isOpen = false
        isImmersive = false
    }

    func setTestTimeline(_ timeline: LyricsTimeline?) {
        testTimeline = timeline
        activeIndex = nil
        offsetMs = 0
        trackID = nil
        content = timeline.map { (value: LyricsTimeline) -> LyricsContent in .synced(value) } ?? .loading
        isOpen = timeline != nil
        isImmersive = false
    }

    func endSelfTest() {
        onLineChange = nil
        setTestTimeline(nil)
        isOpen = openBeforeTest
    }
}
