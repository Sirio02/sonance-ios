import Foundation
import Observation
import SonanceAudio

/// Spike S0.5: which reader reads which tag, per format (AVFoundation, AudioToolbox, our parsers).
/// `runProbe()` writes synthetic fixtures and grades the three readers; `analyzeReceived()` reports only
/// yes/no per field for a real shared file (never values, key names or the file name: public repo).
@MainActor
@Observable
final class TagLab {
    /// One analysed real file.
    struct Analysis: Equatable {
        /// Arrival time of the received file, to tell "same file analysed again" from "a new file".
        let key: Date?
        /// 1-based number of the analysis in this run of the app.
        let number: Int
        let lines: [String]
    }

    /// Most analyses kept (one per received file).
    static let maxAnalyses = 6

    private(set) var probeLines: [String] = []
    private(set) var analyses: [Analysis] = []
    private(set) var isBusy = false
    private(set) var status = "Nessuna prova eseguita."
    private var analysisCounter = 0

    /// Fixtures live here only while the probe runs.
    static var fixtureDirectory: URL {
        URL.cachesDirectory.appending(path: "TagProbe", directoryHint: .isDirectory)
    }

    /// Lines for the Diagnostics report: the probe report and every kept analysis.
    var reportLines: [String] {
        var lines: [String] = ["", "Tag S0.5 (AVFoundation / AudioToolbox / parser nostro):"]
        if probeLines.isEmpty {
            lines.append("  prova fixture: non eseguita")
        } else {
            lines += probeLines
        }
        if analyses.isEmpty {
            lines.append("  file ricevuti analizzati: nessuno")
        } else {
            for analysis in analyses {
                lines.append("")
                lines += analysis.lines
            }
        }
        return lines
    }

    /// The text shown in the Tag S0.5 section: status line, then the latest probe and the analyses.
    var displayText: String {
        var lines: [String] = [status]
        if !probeLines.isEmpty { lines += [""] + probeLines }
        for analysis in analyses {
            lines += [""] + analysis.lines
        }
        return lines.joined(separator: "\n")
    }

    func runProbe() {
        guard !isBusy else { return }
        isBusy = true
        status = "Prova tag in corso..."
        let directory: URL = Self.fixtureDirectory
        Task { [self] in
            let report: TagProbeReport = await TagProbe.run(directory: directory)
            try? FileManager.default.removeItem(at: directory)
            probeLines = report.lines()
            let decodeOK: Int = report.results.filter { $0.decode.ok }.count
            status = "Prova tag finita: \(report.results.count) fixture, decodifica ok \(decodeOK)."
                + (report.errors.isEmpty ? "" : " Errori: \(report.errors.count).")
            DiagLog.log("tagprobe: \(report.results.count) fixtures, decode ok \(decodeOK), errors \(report.errors.count)")
            isBusy = false
        }
    }

    /// Analyses the last received file (`SpikeStorage.currentTrack`). `receivedAt` is the arrival time
    /// of that file (`SpikePlayer.lastReceived`): pressing the button twice for the same file replaces
    /// its analysis, a newly received file adds one (up to `maxAnalyses`).
    func analyzeReceived(receivedAt: Date? = nil) {
        guard !isBusy else { return }
        guard let url = SpikeStorage.currentTrack else {
            status = "Nessun file ricevuto da analizzare."
            return
        }
        isBusy = true
        status = "Analisi in corso..."
        Task { [self] in
            let report: RealFileReport = await TagProbe.analyze(url: url)
            let replaceLast: Bool = receivedAt != nil && analyses.last?.key == receivedAt
            let number: Int
            if replaceLast, let last = analyses.last {
                number = last.number
                analyses.removeLast()
            } else {
                analysisCounter += 1
                number = analysisCounter
            }
            let lines: [String] = report.lines(title: "File \(number)")
            analyses.append(Analysis(key: receivedAt, number: number, lines: lines))
            if analyses.count > Self.maxAnalyses { analyses.removeFirst(analyses.count - Self.maxAnalyses) }
            status = "Analisi del file \(number) finita (solo sì/no, nessun valore)."
            DiagLog.log("taganalyze: file \(number) done")
            isBusy = false
        }
    }
}
