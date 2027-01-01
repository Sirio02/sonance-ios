import Darwin
import Foundation
import Observation
import Security
import SonanceDiagnostics
import UIKit
import UserNotifications

/// App side of `SonanceDiagnostics` (SPEC 16.1, ADR 0020 slice 2.2): unclean-exit marker, persistence sentinels
/// (gate condition C4), signing countdown and reminder, report lines. Counts and dates only.
@MainActor
@Observable
final class DiagnosticsCenter {
    /// One storage place probed for C4.
    struct Place: Sendable {
        let name: String
        let outcome: PersistenceProbe.Outcome?
    }

    static let shared = DiagnosticsCenter()

    nonisolated private static let sentinelDefaultsKey = "diag.sentinel"
    private static let reminderID = "signing.reminder"

    static var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?" }
    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }

    private(set) var previousExit: ExitMarker.PreviousExit = .firstLaunch
    private(set) var markerRecord: ExitMarker.Record?
    private(set) var places: [Place] = []
    private(set) var signing: SigningInfo?
    /// `-signing.demo <hours>` (UI tests: the Simulator has no profile): the signature expires that long after launch.
    private let demoExpiration: Date? = UserDefaults.standard.string(forKey: "signing.demo")
        .flatMap { (text: String) -> Double? in Double(text) }
        .map { (hours: Double) -> Date in Date().addingTimeInterval(hours * 3600) }
    private(set) var reminderStatus: String = String(localized: "Promemoria non programmato")

    private let marker = ExitMarker(
        fileURL: URL.applicationSupportDirectory.appending(path: "Diagnostics/exit.json")
    )
    private var started = false
    private var isForeground = false
    /// Between the foreground and what comes next: playback that starts or stops then must not hide it.
    private var isInactive = false
    private var audioPlaying = false
    /// The sentinels wait for protected data (a background launch before the first unlock cannot read them).
    private var sentinelsDone = false

    private init() {}

    /// Once per launch, from the App initializer.
    /// Every launch counts as a background one until the scene is active: iOS answers `.active` in the App initializer
    /// also when it starts the app by itself, and those runs were counted as crashes (four on 12-25, IPA #62).
    func start() {
        guard !started else { return }
        started = true
        let now = Date.now
        signing = SigningInfo.load()
        let result = marker.launch(
            build: Self.build, phase: .background, now: now, installedAt: signing?.creation
        )
        previousExit = result.previous
        markerRecord = result.record
        DiagLog.log("diag: previous exit \(Self.exitText(result.previous)), launch \(result.record.launches),"
            + " unclean total \(result.record.uncleanCount), ended in background audio \(result.record.audioEndCount)")
        touchSentinelsIfPossible()
        Task { await refreshReminder() }
    }

    /// The app switcher, a call or a system panel: only the marker needs to know (an app swiped away there is no crash).
    func becameInactive() {
        guard isForeground else { return }
        isInactive = true
        writePhase()
    }

    /// Scene phase changes (`.inactive`: `becameInactive`). The write is synchronous (a few hundred bytes): an
    /// asynchronous one could still be pending when iOS suspends the app.
    func setForeground(_ foreground: Bool) {
        isForeground = foreground
        isInactive = false
        writePhase()
        if foreground {
            touchSentinelsIfPossible()
            Task { await refreshReminder() }
        }
    }

    /// Playback started or stopped (PlayerModel). Matters in the background: the process then stays alive.
    func audioStateChanged(playing: Bool) {
        guard audioPlaying != playing else { return }
        audioPlaying = playing
        writePhase()
    }

    private func writePhase() {
        let phase: ExitMarker.Phase
        if isForeground {
            phase = isInactive ? .inactive : .foreground
        } else {
            phase = audioPlaying ? .backgroundAudio : .background
        }
        marker.setPhase(phase, now: .now)
    }

    private func touchSentinelsIfPossible() {
        guard !sentinelsDone, UIApplication.shared.isProtectedDataAvailable else { return }
        sentinelsDone = true
        let build = Self.build
        let now = Date.now
        Task.detached(priority: .utility) { [self] in
            let probed = Self.touchSentinels(build: build, now: now)
            await self.publish(probed)
        }
    }

    func countdown(now: Date) -> SigningCountdown {
        SigningCountdown(expiration: demoExpiration ?? signing?.expiration, now: now)
    }

    // MARK: - Signing reminder

    /// Asks for notification permission (user tap), then schedules the reminder.
    func requestReminder() async {
        let granted = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]))
            ?? false
        DiagLog.log("diag: reminder permission \(granted ? "granted" : "denied")")
        await refreshReminder()
    }

    /// Re-schedules the reminder for the current profile (a re-sign moves the expiry). Never prompts.
    func refreshReminder() async {
        let center = UNUserNotificationCenter.current()
        let status = await center.notificationSettings().authorizationStatus
        guard status == .authorized || status == .provisional else {
            reminderStatus = status == .notDetermined
                ? String(localized: "Promemoria non programmato") : String(localized: "Notifiche non permesse")
            return
        }
        center.removePendingNotificationRequests(withIdentifiers: [Self.reminderID])
        let now = Date.now
        guard let date = countdown(now: now).reminderDate(now: now) else {
            reminderStatus = String(localized: "Nessun promemoria: scadenza ignota o troppo vicina")
            return
        }
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Sonance: rinnova la firma")
        content.body = String(localized: "La firma scade domani. Collega l'iPhone al PC e reinstalla con Sideloadly.")
        content.sound = .default
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        let request = UNNotificationRequest(
            identifier: Self.reminderID, content: content,
            trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
        )
        do {
            try await center.add(request)
            let when: String = date.formatted(date: .abbreviated, time: .shortened)
            reminderStatus = String(localized: "Promemoria: \(when)")
        } catch {
            let code: Int = (error as NSError).code
            reminderStatus = String(localized: "Promemoria non programmato (errore \(code))")
        }
    }

    // MARK: - Report

    func reportLines(now: Date) -> [String] {
        var lines = ["", "Diagnostica:"]
        let countdown = countdown(now: now)
        if let parts = countdown.daysAndHours {
            lines.append("  firma: \(Self.levelText(countdown.level)) · restano \(parts.days) g \(parts.hours) h")
        } else {
            lines.append("  firma: scadenza ignota")
        }
        lines.append("  \(reminderStatus)")
        if let record = markerRecord {
            lines.append("  uscita precedente: \(Self.exitText(previousExit)) · avvii \(record.launches)"
                + " · uscite anomale \(record.uncleanCount)"
                + " · fine durante audio in background \(record.audioEndCount)"
                + (record.lastUnclean.map { " (ultima \($0.formatted(date: .abbreviated, time: .shortened)))" } ?? ""))
        }
        if places.isEmpty {
            lines.append(
                sentinelsDone ? "  persistenza: in lettura" : "  persistenza: rimandata (dati protetti non disponibili)"
            )
        }
        for place in places {
            guard let outcome = place.outcome else {
                lines.append("  persistenza \(place.name): non leggibile")
                continue
            }
            let s = outcome.sentinel
            lines.append("  persistenza \(place.name): \(outcome.wasPresent ? "presente" : "NUOVA")"
                + " · creata \(s.created.formatted(date: .abbreviated, time: .shortened)) (build \(s.createdBuild))"
                + " · avvii \(s.launches)")
        }
        let memory = Self.physFootprint().map { "\($0 / 1_048_576) MB" } ?? "?"
        lines.append("  memoria (phys_footprint): \(memory) · log \(DiagLog.sizeBytes / 1024) KB")
        return lines
    }

    // MARK: - Helpers

    static func exitText(_ exit: ExitMarker.PreviousExit) -> String {
        switch exit {
        case .firstLaunch: "primo avvio (nessun marcatore)"
        case .clean: "pulita"
        case .uncleanInForeground(let since, let build):
            "ANOMALA in primo piano (dal \(since.formatted(date: .abbreviated, time: .standard)), build \(build))"
        case .closedFromSwitcher(let since, let build):
            "chiusa dal multitasking (\(since.formatted(date: .abbreviated, time: .standard)), build \(build))"
        case .endedDuringBackgroundAudio(let since, let build):
            "finita durante l'audio in background (dal \(since.formatted(date: .abbreviated, time: .standard)),"
                + " build \(build); crash, memoria o chiusa dal multitasking)"
        case .reinstalledWhileOpen(let build):
            "reinstallata con l'app aperta (build \(build))"
        }
    }

    static func levelText(_ level: SigningCountdown.Level) -> String {
        switch level {
        case .unknown: "ignota"
        case .ok: "ok"
        case .soon: "in scadenza"
        case .urgent: "scade entro 24 h"
        case .expired: "SCADUTA"
        }
    }

    /// Memory charged to the app, as Jetsam counts it (`task_vm_info.phys_footprint`).
    nonisolated static func physFootprint() -> UInt64? { memoryInfo()?.phys_footprint }

    /// The highest footprint since the launch, as iOS keeps it (`task_vm_info.ledger_phys_footprint_peak`).
    nonisolated static func physFootprintPeak() -> UInt64? {
        guard let peak: Int64 = memoryInfo()?.ledger_phys_footprint_peak, peak > 0 else { return nil }
        return UInt64(peak)
    }

    private nonisolated static func memoryInfo() -> task_vm_info_data_t? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? info : nil
    }

    private func publish(_ probed: [Place]) {
        places = probed
        let summary = probed.map { "\($0.name)=\($0.outcome.map { $0.wasPresent ? "kept" : "new" } ?? "error")" }
        DiagLog.log("diag: sentinels \(summary.joined(separator: " "))")
    }

    /// Touches one sentinel per storage place. Runs off the main actor (file and keychain I/O).
    private nonisolated static func touchSentinels(build: String, now: Date) -> [Place] {
        let appSupport = PersistenceProbe.touch(
            fileURL: URL.applicationSupportDirectory.appending(path: "Diagnostics/sentinel.json"),
            build: build, now: now
        )
        let documents = PersistenceProbe.touch(
            fileURL: URL.documentsDirectory.appending(path: "Diagnostics/sentinel.json"), build: build, now: now
        )
        let defaults = UserDefaults.standard
        let fromDefaults = PersistenceProbe.touch(
            stored: defaults.data(forKey: sentinelDefaultsKey), build: build, now: now
        )
        defaults.set(fromDefaults.encoded, forKey: sentinelDefaultsKey)
        let keychain = SentinelKeychain.touch(build: build, now: now)
        return [
            Place(name: "Application Support", outcome: appSupport),
            Place(name: "Documents", outcome: documents),
            Place(name: "UserDefaults", outcome: fromDefaults),
            Place(name: "Portachiavi", outcome: keychain),
        ]
    }
}

/// The C4 sentinel in the app's own keychain (not the shared group: free signing has none, ADR 0014).
private enum SentinelKeychain {
    private static var base: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "io.github.sirio02.sonance.persistence",
            kSecAttrAccount as String: "sentinel",
        ]
    }

    /// nil when the keychain cannot be read for sure or refuses the write (the place then shows "non leggibile").
    /// Only "found" and "not found" count: any other status (e.g. locked) must not replace the sentinel.
    static func touch(build: String, now: Date) -> PersistenceProbe.Outcome? {
        var query = base
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess || status == errSecItemNotFound else { return nil }
        let outcome = PersistenceProbe.touch(stored: item as? Data, build: build, now: now)
        return write(outcome.encoded) == errSecSuccess ? outcome : nil
    }

    private static func write(_ data: Data) -> OSStatus {
        let update = SecItemUpdate(base as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        guard update == errSecItemNotFound else { return update }
        var add = base
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(add as CFDictionary, nil)
    }
}
