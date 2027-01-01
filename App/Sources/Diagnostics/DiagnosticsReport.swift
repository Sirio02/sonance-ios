import Foundation
import SonanceData
import UIKit

/// Plain-text report the user shares after each device checklist. No personal data.
@MainActor
enum DiagnosticsReport {
    static func make(player: PlayerModel, vinyl: VinylLab, shell: ShellModel? = nil) -> String {
        let bundle = Bundle.main
        let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        let backgroundModes = (bundle.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String] ?? []).joined(separator: ",")

        var lines = [
            "Report Sonance · \(Date.now.formatted(date: .abbreviated, time: .standard))",
            "App \(version) (\(build)) · iOS \(UIDevice.current.systemVersion) · \(modelIdentifier)",
            "",
        ]
        lines.append(contentsOf: signingLines())
        lines += DiagnosticsCenter.shared.reportLines(now: .now)
        lines.append("")
        lines += [
            "Audio: modi [\(backgroundModes)] · in riproduzione \(yesNo(player.isPlaying))",
            "  \(player.queueSummary)",  // counts and modes only, no titles
            "  heartbeat in background \(player.probes.backgroundHeartbeats) · \(player.probes.backgroundLoad.summary) · interruzioni \(player.interruptions)"
                + " · cambi route \(player.routeChanges)",
            "Motore: \(player.probes.engineSummary)",
            "  suono: \(player.soundSummary)",
            "  \(player.probes.callbackSummary)",
            "  \(player.starvedSummary)",
            "  \(player.playLatency.summary)",
            "  \(player.probes.backgroundPlayback.summary)",
            "Aggiorna in background: \(backgroundRefreshText) · risparmio energetico "
                + yesNo(ProcessInfo.processInfo.isLowPowerModeEnabled),
            "MetricKit: \(MetricsSubscriber.summary)",
            "Database: \(DatabaseEngineInfo.probe().summary)",  // in-memory probe, ADR 0029
            "Libreria: \(LibraryHost.shared.summary)",
            ImportCoordinator.shared.importSummary,  // "Import: N importati · D doppioni · I in Inbox · X file/min"
            RecognitionCoordinator.shared.summary,  // "Riconoscimento: N auto · N da verificare · ..." (counts only)
            ArtistCatalog.shared.summary,  // "Foto artisti: N cercati · N con foto · N non identificati" (counts only)
            LyricsLibrary.shared.summary,  // counts only
            LoudnessCoordinator.shared.summary,  // counts only
            ListenRecorder.summary,
            GrooveSource.summary,  // counts only
            BackupCoordinator.shared.reportLine,  // "Backup: ultimo ..." or "Backup: mai" (no names, no paths)
        ]
        lines += vinyl.reportLines
        if let shell { lines += shell.lab.reportLines() }
        if let result = SelfTestModel.lastResult { lines += ["", result] }  // counts and times only
        lines += TVTrialModel.shared.reportLines  // numbers and the television's model only, no address
        lines += ["", "Log (ultime 30 righe):", DiagLog.tail(30)]
        return lines.joined(separator: "\n")
    }

    private static func signingLines() -> [String] {
        guard let info = SigningInfo.load() else { return ["Firma: profilo non trovato"] }
        var expiry = "?"
        if let date = info.expiration {
            let days = Calendar.current.dateComponents([.day], from: .now, to: date).day ?? 0
            expiry = "\(date.formatted(date: .abbreviated, time: .shortened)) (tra \(days) g)"
        }
        let created = info.creation?.formatted(date: .abbreviated, time: .shortened) ?? "?"
        return [
            "Firma: scade \(expiry) · creata \(created)",
            "Entitlement nel profilo: \(info.entitlementKeys.joined(separator: ", "))",
        ]
    }

    private static var backgroundRefreshText: String {
        switch UIApplication.shared.backgroundRefreshStatus {
        case .available: "attivo"
        case .denied: "NO (spento)"
        case .restricted: "NO (limitato)"
        @unknown default: "?"
        }
    }

    private static var modelIdentifier: String {
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
    }

    private static func yesNo(_ value: Bool) -> String { value ? "sì" : "NO" }
}
