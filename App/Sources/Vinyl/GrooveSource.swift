import Foundation
import SonanceAudio
import SonanceCore
import SonanceData

/// «Il solco è il brano» (I-01, ADR 0058): where the disc gets the volume shape of a track. Read from the file once and kept
/// in the caches, which iOS may empty: it is read again then. A guest's shape stays in memory (ADR 0052: no trace).
@MainActor
enum GrooveSource {
    /// Reading a file waits this long: a track that has just been started has better use for the processor.
    private static let patience: Duration = .milliseconds(1_500)

    // For the Diagnostics line: numbers only.
    private static var measured: Int = 0
    private static var kept: Int = 0
    private static var failed: Int = 0
    private static var longest: Double = 0

    private nonisolated static var folder: URL {
        URL.cachesDirectory.appending(path: "Groove", directoryHint: .isDirectory)
    }

    /// Shapes of the guests heard lately, by ID (an ID stands for one track until the app closes).
    private static var guests: [Int64: GrooveShape] = [:]
    private static let maximumGuests: Int = 24

    /// The shape of a track; nil: none (a missing file, silence) or, with `mayRead` false, not known yet.
    static func shape(of trackID: Int64, mayRead: Bool) async -> GrooveShape? {
        if LibraryDemo.mode != nil { return invented(trackID) }
        if GuestTrack.isGuest(trackID) { return await guestShape(trackID, mayRead: mayRead) }
        // At launch the database is still opening (`PatinaSource`).
        var waited: Int = 0
        while LibraryHost.shared.store == nil && waited < 40 && !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(250))
            waited += 1
        }
        guard let layout: LibraryLayout = LibraryLayout.current, let store: LibraryStore = LibraryHost.shared.store,
            let track: TrackRecord = try? await store.track(id: trackID)
        else { return nil }
        // The caches keep the shape of the whole file: a cut takes its part of it (ADR 0064).
        let file: URL = folder.appending(path: track.contentHash + ".groove", directoryHint: .notDirectory)
        switch await load(file) {
        case .shape(let known):
            kept += 1
            return cut(known, track)
        case .silence: return nil
        case .unknown: break
        }
        guard mayRead, let reading: GrooveReading = await read(
            layout.audioURL(contentHash: track.contentHash, fileExtension: track.fileExtension))
        else { return nil }
        let shape: GrooveShape? = GrooveShape(rms: reading.rms, seconds: reading.seconds)
        // Deleted while it was read: nothing of it stays.
        if let _: TrackRecord = try? await store.track(id: trackID) {
            await save(shape, seconds: reading.seconds, to: file)
        }
        return shape.flatMap { (whole: GrooveShape) -> GrooveShape? in cut(whole, track) }
    }

    private static func cut(_ shape: GrooveShape, _ track: TrackRecord) -> GrooveShape {
        guard let fileMs: Int = track.durationMs else { return shape }
        return shape.part(track.trim, fileMs: fileMs)
    }

    /// A guest may be on its way: its file is waited for, but not for ever (no network, or a queue left in pause). `DiscModel`
    /// asks again when the disc takes it.
    private static func guestShape(_ trackID: Int64, mayRead: Bool) async -> GrooveShape? {
        if let known: GrooveShape = guests[trackID] { return known }
        guard mayRead else { return nil }
        let shelf: GuestShelf = PlayerModel.shared.guests
        var waited: Int = 0
        while shelf.fileURL(of: trackID) == nil {
            if waited == 60 || shelf.isGone(trackID) || Task.isCancelled { return nil }
            try? await Task.sleep(for: .seconds(2))
            waited += 1
        }
        guard let url: URL = shelf.fileURL(of: trackID), let reading: GrooveReading = await read(url),
            let shape = GrooveShape(rms: reading.rms, seconds: reading.seconds)
        else { return nil }
        if guests.count >= maximumGuests { guests.removeAll() }
        guests[trackID] = shape
        return shape
    }

    /// Nil when it was called off or the file cannot be read.
    private static func read(_ url: URL) async -> GrooveReading? {
        do {
            try await Task.sleep(for: patience)
            let start: ContinuousClock.Instant = ContinuousClock.now
            let work: Task<GrooveReading, Error> = Task.detached(priority: .utility) {
                try await GrooveProbe.measure(url: url)
            }
            let reading: GrooveReading = try await withTaskCancellationHandler {
                try await work.value
            } onCancel: {
                work.cancel()
            }
            let took: Double = start.duration(to: ContinuousClock.now).totalSeconds
            measured += 1
            longest = max(longest, took)
            return reading
        } catch is CancellationError {
            return nil
        } catch {
            failed += 1
            DiagLog.log("groove: not read (\((error as NSError).code))")
            return nil
        }
    }

    /// The tracks with these audio files ("<content hash>.<extension>") were deleted.
    static func forget(_ names: [String]) {
        let files: [URL] = names.map { (name: String) -> URL in
            folder.appending(path: (name as NSString).deletingPathExtension + ".groove", directoryHint: .notDirectory)
        }
        Task.detached(priority: .utility) {
            for file: URL in files { try? FileManager.default.removeItem(at: file) }
        }
    }

    /// The Diagnostics line: counts and times only.
    static var summary: String {
        let time: String = longest.formatted(.number.precision(.fractionLength(1)))
        return "Solco del brano: letti \(measured) (al massimo \(time) s) · già pronti \(kept) · falliti \(failed)"
    }

    // MARK: Files

    enum Stored: Equatable, Sendable {
        case shape(GrooveShape)
        /// Read once, and there is nothing to draw.
        case silence
        case unknown
    }

    /// The length in milliseconds, 4 bytes, then the levels: none for a silent track.
    nonisolated static func encode(_ shape: GrooveShape?, seconds: Double) -> Data {
        let milliseconds: UInt32 = UInt32(min(max(seconds.isFinite ? seconds * 1_000 : 1, 1), 4e9))
        let head: [UInt8] = [24, 16, 8, 0].map { (shift: UInt32) -> UInt8 in UInt8(truncatingIfNeeded: milliseconds >> shift) }
        return Data(head + (shape?.levels ?? []))
    }

    nonisolated static func decode(_ data: Data) -> Stored {
        let bytes: [UInt8] = [UInt8](data)
        guard bytes.count >= 4 else { return .unknown }
        guard bytes.count > 4 else { return .silence }
        let milliseconds: UInt32 = bytes[0..<4].reduce(0) { (sum: UInt32, byte: UInt8) -> UInt32 in sum << 8 | UInt32(byte) }
        guard let shape = GrooveShape(levels: Array(bytes[4...]), seconds: Double(milliseconds) / 1_000) else { return .unknown }
        return .shape(shape)
    }

    @concurrent
    private nonisolated static func load(_ file: URL) async -> Stored {
        guard let data: Data = try? Data(contentsOf: file) else { return .unknown }
        return decode(data)
    }

    @concurrent
    private nonisolated static func save(_ shape: GrooveShape?, seconds: Double, to file: URL) async {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? encode(shape, seconds: seconds).write(to: file, options: .atomic)
    }

    // MARK: Demo

    /// UI tests and screenshots: verses, choruses and a break, different for each invented track.
    private static func invented(_ trackID: Int64) -> GrooveShape? {
        var random: SplitMix64 = SplitMix64(state: UInt64(bitPattern: trackID) &+ 41)
        var rms: [Float] = []
        while rms.count < 2_100 {
            let volume: Double = 0.03 + 0.4 * Double(random.unit()) * Double(random.unit())
            let length: Int = 90 + Int(random.unit() * 260)
            for step: Int in 0..<length {
                let beat: Double = step % 5 == 0 ? 1.25 : 0.9
                rms.append(Float(volume * beat * (0.85 + 0.3 * Double(random.unit()))))
            }
        }
        return GrooveShape(rms: rms, seconds: Double(rms.count) / 10)
    }
}
