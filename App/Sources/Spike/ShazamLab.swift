import AVFoundation
import Foundation
import Observation
import ShazamKit

/// Spike S0.6 half B (ADR 0020 pass criteria): does ShazamKit's catalog match work on the free-signed build,
/// does it survive 50 requests in a row without a throttle error, and how many of the user's files does it
/// recognize? The screen lists file name -> match locally; the report carries counts and error codes only
/// (public repo: never names, titles or artists).
@MainActor
@Observable
final class ShazamLab {
    /// One request. `file` and `outcome` are shown on screen only.
    struct Row: Identifiable {
        let id: Int
        let file: String
        let outcome: String
    }

    struct Counts {
        var requests = 0
        var files = 0
        var matched = 0
        var noMatch = 0
        var errors = 0
        var readFailed = 0
        var errorCodes: [String: Int] = [:]
        var longestRunWithoutError = 0
        var currentRun = 0
        var matchMs: [Double] = []
    }

    /// Requests made at least, cycling through the chosen files at other offsets when there are fewer.
    nonisolated static let minimumRequests = 50
    /// Seconds of audio per signature; ShazamKit needs a few seconds, more raises the match rate.
    nonisolated static let segmentSeconds = 12.0

    static let shared = ShazamLab()

    private(set) var rows: [Row] = []
    private(set) var counts = Counts()
    private(set) var isBusy = false
    private(set) var status = "Nessuna prova eseguita."

    var reportLines: [String] {
        var lines = ["", "Riconoscimento S0.6 (ShazamKit, catalogo Shazam):"]
        guard counts.requests > 0 || counts.readFailed > 0 else {
            lines.append("  non eseguito")
            return lines
        }
        let c = counts
        lines.append("  file \(c.files) · richieste \(c.requests) · match \(c.matched) · nessun match \(c.noMatch)"
            + " · errori \(c.errors) · lettura fallita \(c.readFailed)")
        lines.append("  serie più lunga senza errori: \(c.longestRunWithoutError)")
        if !c.matchMs.isEmpty {
            let sorted = c.matchMs.sorted()
            let median = sorted[sorted.count / 2]
            lines.append("  tempo risposta: mediana \(Int(median)) ms · max \(Int(sorted.last ?? 0)) ms")
        }
        for (code, n) in c.errorCodes.sorted(by: { $0.key < $1.key }) {
            lines.append("  errore \(code): \(n)")
        }
        return lines
    }

    /// Text for the S0.6 section: status, then one line per request (local names, screen only).
    var displayText: String {
        ([status] + rows.suffix(80).map { "\($0.id). \($0.file) → \($0.outcome)" }).joined(separator: "\n")
    }

    func run(urls: [URL]) {
        guard !isBusy, !urls.isEmpty else { return }
        isBusy = true
        rows = []
        counts = Counts()
        counts.files = urls.count
        status = "Riconoscimento in corso..."
        DiagLog.log("shazam: start, \(urls.count) files")
        Task.detached(priority: .userInitiated) { [self] in
            // Keep access to every picked file for the whole run (the cycle reuses them).
            let scoped = urls.map { $0.startAccessingSecurityScopedResource() }
            defer { for (url, ok) in zip(urls, scoped) where ok { url.stopAccessingSecurityScopedResource() } }
            let total = max(urls.count, Self.minimumRequests)
            for index in 0..<total {
                let url = urls[index % urls.count]
                // First pass at 35% of the track, later passes move on, so repeats are new signatures.
                let pass = index / urls.count
                let position = (0.35 + 0.15 * Double(pass)).truncatingRemainder(dividingBy: 0.9)
                let outcome = await Self.recognize(url: url, position: position)
                await self.record(index: index + 1, file: url.lastPathComponent, outcome: outcome)
            }
            await self.finish()
        }
    }

    private func record(index: Int, file: String, outcome: Outcome) {
        switch outcome.kind {
        case .match:
            counts.requests += 1
            counts.matched += 1
            counts.matchMs.append(outcome.ms)
            counts.currentRun += 1
        case .noMatch:
            counts.requests += 1
            counts.noMatch += 1
            counts.currentRun += 1
        case .error:
            counts.requests += 1
            counts.errors += 1
            counts.errorCodes[outcome.code, default: 0] += 1
            counts.currentRun = 0
        case .readFailed:
            counts.readFailed += 1
        }
        counts.longestRunWithoutError = max(counts.longestRunWithoutError, counts.currentRun)
        rows.append(Row(id: index, file: file, outcome: outcome.text))
        status = "Riconoscimento in corso: \(index) · match \(counts.matched) · errori \(counts.errors)"
    }

    private func finish() {
        let c = counts
        status = "Finito: \(c.requests) richieste · match \(c.matched) · nessun match \(c.noMatch)"
            + " · errori \(c.errors) · lettura fallita \(c.readFailed)"
        DiagLog.log("shazam: requests \(c.requests), match \(c.matched), nomatch \(c.noMatch), errors \(c.errors),"
            + " readFailed \(c.readFailed), run \(c.longestRunWithoutError)")
        isBusy = false
    }

    // MARK: - Off the main actor

    struct Outcome: Sendable {
        enum Kind: Sendable { case match, noMatch, error, readFailed }
        let kind: Kind
        /// Screen text: "artist - title", or the reason.
        let text: String
        /// Sanitized error code for the report ("domain code"), empty unless `.error`.
        let code: String
        let ms: Double
    }

    private nonisolated static func recognize(url: URL, position: Double) async -> Outcome {
        let signature: SHSignature
        do {
            let buffer = try readSegment(url: url, position: position, seconds: segmentSeconds)
            let generator = SHSignatureGenerator()
            try generator.append(buffer, at: nil)
            signature = generator.signature()
        } catch {
            let ns = error as NSError
            return Outcome(kind: .readFailed, text: "lettura fallita (\(ns.domain) \(ns.code))", code: "", ms: 0)
        }
        let session = SHSession()
        let start = ContinuousClock.now
        let result = await session.result(from: signature)
        let elapsed = start.duration(to: .now)
        let ms = Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15
        switch result {
        case .match(let match):
            let item = match.mediaItems.first
            let text = "\(item?.artist ?? "?") - \(item?.title ?? "?") (\(Int(ms)) ms)"
            return Outcome(kind: .match, text: text, code: "", ms: ms)
        case .noMatch:
            return Outcome(kind: .noMatch, text: "nessun match (\(Int(ms)) ms)", code: "", ms: ms)
        case .error(let error, _):
            let ns = error as NSError
            let code = "\(ns.domain) \(ns.code)"
            return Outcome(kind: .error, text: "errore \(code): \(ns.localizedDescription)", code: code, ms: ms)
        @unknown default:
            return Outcome(kind: .error, text: "esito sconosciuto", code: "unknown", ms: ms)
        }
    }

    private struct SegmentError: Error {}

    /// Reads `seconds` of audio starting at `position` (0...1) of the file and converts it to 44.1 kHz mono
    /// Float32, a format SHSignatureGenerator accepts.
    private nonisolated static func readSegment(
        url: URL, position: Double, seconds: Double
    ) throws -> AVAudioPCMBuffer {
        let file = try AVAudioFile(forReading: url)
        let inFormat = file.processingFormat
        let wanted = AVAudioFrameCount(inFormat.sampleRate * seconds)
        let start = AVAudioFramePosition(Double(file.length) * position)
        file.framePosition = max(0, min(start, file.length - AVAudioFramePosition(wanted)))
        guard let input = AVAudioPCMBuffer(pcmFormat: inFormat, frameCapacity: wanted),
              let outFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 44_100, channels: 1,
                                            interleaved: false),
              let converter = AVAudioConverter(from: inFormat, to: outFormat)
        else { throw SegmentError() }
        try file.read(into: input, frameCount: wanted)
        converter.downmix = true
        let capacity = AVAudioFrameCount(Double(input.frameLength) * 44_100 / inFormat.sampleRate) + 4096
        guard let output = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: capacity) else { throw SegmentError() }
        // The input block runs synchronously inside convert(to:error:withInputFrom:) on this thread; the
        // nonisolated(unsafe) locals only silence the capture check in case the SDK marks the block @Sendable.
        nonisolated(unsafe) var fed = false
        nonisolated(unsafe) let source = input
        var conversionError: NSError?
        let status = converter.convert(to: output, error: &conversionError) { _, inputStatus in
            if fed {
                inputStatus.pointee = .endOfStream
                return nil
            }
            fed = true
            inputStatus.pointee = .haveData
            return source
        }
        if status == .error || output.frameLength == 0 { throw conversionError ?? SegmentError() }
        return output
    }
}
