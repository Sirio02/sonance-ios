import Foundation
import Observation
import SonanceAudio

/// Spike S0.5 (closed, ADR 0019): which reader reads which tag, per format (AVFoundation, AudioToolbox, our
/// parsers). `analyzeReceived()` reports only yes/no per field for a real shared file (never values, key
/// names or the file name: public repo). The synthetic-fixture probe now runs in the SonanceAudio tests only.
@MainActor
@Observable
final class TagLab {
    /// One analysed real file.
    struct Analysis: Equatable {
        /// Size and modification date of the analysed file, to tell "same file again" from "a new file".
        let key: TagFileKey
        /// 1-based number of the analysis in this run of the app.
        let number: Int
        let lines: [String]
    }

    /// Most analyses kept (one per received file).
    static let maxAnalyses = 6

    private(set) var analyses: [Analysis] = []
    private(set) var isBusy = false
    private(set) var status = "Nessuna analisi eseguita."
    private var analysisCounter = 0

    /// Lines for the Diagnostics report: every kept analysis.
    var reportLines: [String] {
        var lines: [String] = ["", "Tag S0.5 (AVFoundation / AudioToolbox / parser nostro):"]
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

    /// The text shown in the Tag S0.5 section: status line, then the analyses.
    var displayText: String {
        var lines: [String] = [status]
        for analysis in analyses {
            lines += [""] + analysis.lines
        }
        return lines.joined(separator: "\n")
    }

    /// Analyses the last received file (`SpikeStorage.currentTrack`). Since slice 4.2 nothing sets that file any
    /// more (shared and opened files go to the import pipeline), so the lab reports "nothing received": it is kept as
    /// a Gate 0b record and retired in Phase 5. The file is copied to a temporary
    /// file first (a share arriving mid-analysis replaces `current.*`), and the analysis is keyed by the
    /// size and modification date of what was copied: pressing the button again for the same file
    /// replaces its analysis, a different file adds one (up to `maxAnalyses`).
    func analyzeReceived() {
        guard !isBusy else { return }
        guard let url = SpikeStorage.currentTrack else {
            status = "Nessun file da analizzare: dalla 4.2 i file condivisi vanno all'import (lab inattivo)."
            return
        }
        isBusy = true
        status = "Analisi in corso..."
        Task { [self] in
            guard let outcome = await TagAnalysisCopier.analyzeCopy(of: url) else {
                status = "Copia del file non riuscita o file cambiato durante la copia: riprova."
                DiagLog.log("taganalyze: copy failed or file changed")
                isBusy = false
                return
            }
            let number: Int
            let existing: Int? = analyses.firstIndex(where: { $0.key == outcome.key })
            if let index = existing {
                number = analyses[index].number
            } else {
                analysisCounter += 1
                number = analysisCounter
            }
            let analysis = Analysis(key: outcome.key, number: number, lines: outcome.report.lines(title: "File \(number)"))
            if let index = existing {
                analyses[index] = analysis
            } else {
                analyses.append(analysis)
                if analyses.count > Self.maxAnalyses { analyses.removeFirst(analyses.count - Self.maxAnalyses) }
            }
            status = "Analisi del file \(number) finita (solo sì/no, nessun valore)."
            DiagLog.log("taganalyze: file \(number) done")
            isBusy = false
        }
    }
}

/// Size and modification date of a file, to tell one received file from another.
struct TagFileKey: Equatable, Sendable {
    let size: Int64
    let modified: Date?
}

/// A finished analysis of a received file.
struct TagAnalysisOutcome: Sendable {
    let report: RealFileReport
    let key: TagFileKey
}

/// File handling for `TagLab` outside the main actor.
enum TagAnalysisCopier {
    /// Copies `source` to a temporary file, analyses the copy and deletes it. Nil when the copy fails or
    /// when `source` changed while it was being copied.
    @concurrent
    static func analyzeCopy(of source: URL) async -> TagAnalysisOutcome? {
        let fm = FileManager.default
        guard let before = fileKey(source) else { return nil }
        let ext: String = TagProbe.sanitizedExtension(source)
        let name: String = "tagprobe-\(UUID().uuidString).\(ext == "?" ? "audio" : ext)"
        let copy: URL = URL.temporaryDirectory.appending(path: name)
        do {
            try fm.copyItem(at: source, to: copy)
        } catch {
            return nil
        }
        defer { try? fm.removeItem(at: copy) }
        guard let after = fileKey(source), after == before, let copied = fileKey(copy), copied.size == before.size
        else { return nil }
        let report: RealFileReport = await TagProbe.analyze(url: copy)
        return TagAnalysisOutcome(report: report, key: before)
    }

    static func fileKey(_ url: URL) -> TagFileKey? {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
            let size = values.fileSize
        else { return nil }
        return TagFileKey(size: Int64(size), modified: values.contentModificationDate)
    }
}
