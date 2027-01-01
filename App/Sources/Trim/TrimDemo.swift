import Foundation
import SonanceCore

/// Invented shapes for the page "Taglia" over the demo library, for UI tests and screenshots: no file, no sound. The cut is
/// kept in memory (`LibraryDemo`), so the list shows the new length. `-trim.demo`:
/// - `whole`: music from the first to the last instant, no cut.
/// - `silence`: almost five seconds of silence at the start and eight at the end, after the applause.
/// - `cut`: the same track, already cut there.
/// - `playing`: the same as `cut`; a trial stops after three seconds and stays there, as if still sounding.
/// With the demo library and no `-trim.demo` it is `whole`.
enum TrimDemo {
    enum Mode: String, Sendable {
        case whole
        case silence
        case cut
        case playing
    }

    static let key: String = "trim.demo"
    static let silentStart: Double = 4.8
    static let silentEnd: Double = 8
    static let applause: Double = 12.4

    static let mode: Mode? = {
        if let raw: String = UserDefaults.standard.string(forKey: TrimDemo.key) { return Mode(rawValue: raw) ?? .whole }
        return LibraryDemo.mode != nil ? .whole : nil
    }()

    /// nil outside the demo.
    @MainActor static var environment: TrimEnvironment? {
        guard let mode: Mode = TrimDemo.mode else { return nil }
        return makeEnvironment(mode)
    }

    @MainActor static func makeEnvironment(_ mode: Mode) -> TrimEnvironment {
        var environment: TrimEnvironment = TrimEnvironment.live
        environment.stored = { (row: TrackRow) async -> TrackTrim? in
            guard mode == .cut || mode == .playing, row.trim.isWhole, let fileMs: Int = row.fileMs else { return row.trim }
            let music: Double = Double(fileMs) / 1_000 - silentEnd - applause
            return TrackTrim.whole.movingStart(to: Int((silentStart - 0.2) * 1_000), fileMs: fileMs)
                .movingEnd(to: Int(music * 1_000), fileMs: fileMs)
        }
        // The length goes along in the name: there is no file.
        environment.file = { (row: TrackRow) -> URL? in
            URL.temporaryDirectory.appending(path: "demo-\(row.fileMs ?? 0)", directoryHint: .notDirectory)
        }
        environment.measure = { (url: URL) async throws -> TrimReading in
            let ms: Int = url.lastPathComponent.split(separator: "-").last.flatMap { (text: Substring) -> Int? in Int(text) } ?? 0
            let seconds: Double = Double(ms) / 1_000
            return TrimReading(rms: rms(seconds: seconds, isWhole: mode == .whole), seconds: seconds)
        }
        environment.makeSound = { () -> any TrimSound in TrimDemoSound(holdsAfter: mode == .playing ? 3 : nil) }
        environment.isBlocked = { () -> Bool in false }
        environment.store = { (trackID: Int64, trim: TrackTrim) async throws -> Void in
            LibraryDemo.setTrim(trackID: trackID, trim)
        }
        return environment
    }

    /// A song with a beat, quieter and louder parts, an ending that fades and, unless it is whole, applause between silences.
    static func rms(seconds: Double, isWhole: Bool) -> [Float] {
        let begin: Double = isWhole ? 0 : silentStart
        let stop: Double = isWhole ? seconds : seconds - silentEnd
        let clap: Double = isWhole ? seconds : stop - applause
        let parts: [Double] = [0.5, 0.74, 0.95, 0.66, 0.42, 0.97, 0.97, 0.62]
        var random: SplitMix64 = SplitMix64(state: 7)
        return (0..<max(Int(seconds * 10), 0)).map { (index: Int) -> Float in
            let time: Double = Double(index) / 10
            let chance: Double = Double(random.unit())
            guard time >= begin, time < stop else { return 0 }
            if time >= clap {
                let swell: Double = min((time - clap) / 0.9, 1) * min((stop - time) / 6, 1)
                return Float(0.3 * swell * (0.3 + 0.13 * chance))
            }
            let along: Double = (time - begin) / max(clap - begin, 1)
            let part: Double = parts[min(Int(along * Double(parts.count)), parts.count - 1)]
            let hit: Double = [1, 0.72, 0.55, 0.46, 0.46][index % 5]
            let ending: Double = min((clap - time) / 4.5, 1)
            return Float(0.3 * part * (hit * 0.75 + 0.25 * chance) * ending)
        }
    }
}

/// A clock in place of a sound.
@MainActor
final class TrimDemoSound: TrimSound {
    var onEnd: (@MainActor (TrimSoundEnd) -> Void)?
    private let holdsAfter: Double?
    private var from: Double = 0
    private var began: ContinuousClock.Instant?
    private var watch: Task<Void, Never>?

    init(holdsAfter: Double?) { self.holdsAfter = holdsAfter }

    var place: Double? {
        guard let began else { return nil }
        let elapsed: Double = began.duration(to: ContinuousClock.now).totalSeconds
        return from + min(elapsed, holdsAfter ?? Double.infinity)
    }

    func play(_ url: URL, from: Double, to: Double) {
        stop()
        self.from = from
        began = ContinuousClock.now
        guard holdsAfter == nil else { return }
        watch = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(to - from, 0)))
            guard let self, !Task.isCancelled else { return }
            self.stop()
            self.onEnd?(.finished)
        }
    }

    func stop() {
        watch?.cancel()
        watch = nil
        began = nil
    }

    func close() { stop() }
}
