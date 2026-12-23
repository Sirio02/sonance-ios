import Foundation
import SonanceData
import UIKit
import WidgetKit

/// Plain-text report the user shares after each device checklist. No personal data.
@MainActor
enum DiagnosticsReport {
    static func make(player: PlayerModel, vinyl: VinylLab, shell: ShellModel? = nil) -> String {
        let bundle = Bundle.main
        let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        let probe = appGroupProbe()
        let widgetSeen = (SpikeShared.groupDefaults?.object(forKey: SpikeShared.widgetRenderedKey) as? Double)
            .map { Date(timeIntervalSince1970: $0).formatted(date: .abbreviated, time: .shortened) } ?? "mai visto dall'app"
        let backgroundModes = (bundle.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String] ?? []).joined(separator: ",")

        var lines = [
            "Sonance · report S0.1b/S0.2/S0.3a/S0.3b · \(Date.now.formatted(date: .abbreviated, time: .standard))",
            "App \(version) (\(build)) · iOS \(UIDevice.current.systemVersion) · \(modelIdentifier)",
            "",
        ]
        lines.append(contentsOf: signingLines())
        lines += DiagnosticsCenter.shared.reportLines(now: .now)
        lines.append("")
        lines += [
            "App Group: container \(yesNo(probe.container)) · scrittura/lettura \(yesNo(probe.readWrite))",
            keychainLine(),
            "Estensione nel bundle: \(yesNo(widgetExtensionPresent)) · widget ultimo render: \(widgetSeen)",
            "Live Activity: abilitate \(yesNo(player.probes.liveActivitiesEnabled)) · \(player.probes.liveActivityResult)",
            "Audio: modi [\(backgroundModes)] · in riproduzione \(yesNo(player.isPlaying))",
            "  \(player.queueSummary)",  // counts and modes only, no titles
            "  heartbeat in background \(player.probes.backgroundHeartbeats) · \(player.probes.backgroundLoad.summary) · interruzioni \(player.interruptions)"
                + " · cambi route \(player.routeChanges)",
            "Motore: \(player.probes.engineSummary)",
            "  suono: \(player.soundSummary)",
            "  \(player.probes.soakSummary)",
            "  \(player.starvedSummary)",
            "  \(player.playLatency.summary)",
            "  \(player.probes.backgroundPlayback.summary)",
            "BGProcessingTask: \(MaintenanceTask.summary)",
            "  aggiorna in background: \(backgroundRefreshText) · risparmio energetico "
                + yesNo(ProcessInfo.processInfo.isLowPowerModeEnabled),
            "MetricKit: \(MetricsSubscriber.summary)",
            "Database: \(DatabaseEngineInfo.probe().summary)",  // in-memory probe, ADR 0029
            "Libreria: \(LibraryHost.shared.summary)",
            ImportCoordinator.shared.importSummary,  // "Import: N importati · D doppioni · I in Inbox · X file/min"
            RecognitionCoordinator.shared.summary,  // "Riconoscimento: N auto · N da verificare · ..." (counts only)
            ArtistCatalog.shared.summary,  // "Foto artisti: N cercati · N con foto · N non identificati" (counts only)
            LyricsLibrary.shared.summary,  // counts only
            ListenRecorder.summary,
            LoudnessCoordinator.shared.summary,  // counts only
            BackupCoordinator.shared.reportLine,  // "Backup: ultimo ..." or "Backup: mai" (no names, no paths)
        ]
        lines += RealCorpusStore.shared.reportLines  // counts only, never names
        lines += MoodMeasurement.reportLines  // counts and means only
        lines += vinyl.reportLines
        if let shell { lines += shell.lab.reportLines() }
        if let result = SelfTestModel.lastResult { lines += ["", result] }  // counts and times only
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
            "App Group nel profilo: \(info.profileAppGroupCount) · gruppo atteso \(yesNo(info.profileHasExpectedGroup))",
            "Gruppi Portachiavi nel profilo: \(info.keychainGroupCount) · jolly \(yesNo(info.keychainGroupHasWildcard))",
        ]
    }

    /// App -> widget and widget -> app through the shared keychain group (no team ID in the text).
    private static func keychainLine() -> String {
        let group = SharedKeychain.accessGroup()
        guard group.group != nil else {
            return "Portachiavi condiviso: gruppo \(SharedKeychain.label(group.status))"
        }
        let written = SharedKeychain.write(.now, key: SharedKeychain.appWriteKey)
        WidgetCenter.shared.reloadAllTimelines()  // so the widget reads the new value on its next render
        let fromWidget = SharedKeychain.read(key: SharedKeychain.widgetRenderKey)
        let seen = fromWidget.date.map { $0.formatted(date: .abbreviated, time: .shortened) }
            ?? "mai (\(SharedKeychain.label(fromWidget.status)))"
        return "Portachiavi condiviso: gruppo ok · scrittura app \(SharedKeychain.label(written)) · widget visto \(seen)"
    }

    private static var backgroundRefreshText: String {
        switch UIApplication.shared.backgroundRefreshStatus {
        case .available: "attivo"
        case .denied: "NO (spento)"
        case .restricted: "NO (limitato)"
        @unknown default: "?"
        }
    }

    private static func appGroupProbe() -> (container: Bool, readWrite: Bool) {
        guard let container = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: SpikeShared.appGroupID
        ) else { return (false, false) }
        let file = container.appending(path: "probe.txt")
        let token = UUID().uuidString
        do {
            try token.write(to: file, atomically: true, encoding: .utf8)
            return (true, try String(contentsOf: file, encoding: .utf8) == token)
        } catch {
            return (true, false)
        }
    }

    private static var widgetExtensionPresent: Bool {
        guard let plugins = Bundle.main.builtInPlugInsURL,
              let items = try? FileManager.default.contentsOfDirectory(atPath: plugins.path(percentEncoded: false))
        else { return false }
        return items.contains { $0.hasSuffix(".appex") }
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
