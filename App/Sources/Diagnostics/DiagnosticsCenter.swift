import Darwin
import Foundation
import Observation
import Security
import SonanceDiagnostics
import UserNotifications

/// App side of `SonanceDiagnostics` (SPEC 16.1, ADR 0020 slice 2.2): unclean-exit marker, persistence sentinels
/// (gate condition C4), signing countdown and reminder, HUD switch, report lines. Counts and dates only.
@MainActor
@Observable
final class DiagnosticsCenter {
    /// One storage place probed for C4.
    struct Place: Sendable {
        let name: String
        let outcome: PersistenceProbe.Outcome?
    }

    static let shared = DiagnosticsCenter()

    private static let hudKey = "diag.hud"
    nonisolated private static let sentinelDefaultsKey = "diag.sentinel"
    private static let reminderID = "signing.reminder"

    static var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?" }
    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }

    /// HUD overlay on/off. Off, nothing samples (SPEC 16.1: zero overhead when off).
    var hudEnabled: Bool {
        didSet { UserDefaults.standard.set(hudEnabled, forKey: Self.hudKey) }
    }

    private(set) var previousExit: ExitMarker.PreviousExit = .firstLaunch
    private(set) var markerRecord: ExitMarker.Record?
    private(set) var places: [Place] = []
    private(set) var signing: SigningInfo?
    private(set) var reminderStatus = "promemoria non programmato"

    private let marker = ExitMarker(
        fileURL: URL.applicationSupportDirectory.appending(path: "Diagnostics/exit.json")
    )
    /// Marker writes after launch run here, in order, off the main thread.
    private let markerQueue = DispatchQueue(label: "sonance.exitmarker", qos: .utility)
    private var started = false

    private init() {
        hudEnabled = UserDefaults.standard.bool(forKey: Self.hudKey)
    }

    /// Once per launch, from the App initializer.
    func start(launchedInBackground: Bool) {
        guard !started else { return }
        started = true
        let now = Date.now
        let result = marker.launch(build: Self.build, phase: launchedInBackground ? .background : .foreground, now: now)
        previousExit = result.previous
        markerRecord = result.record
        signing = SigningInfo.load()
        DiagLog.log("diag: previous exit \(Self.exitText(result.previous)), launch \(result.record.launches),"
            + " unclean total \(result.record.uncleanCount)")
        let build = Self.build
        Task.detached(priority: .utility) { [self] in
            let probed = Self.touchSentinels(build: build, now: now)
            await self.publish(probed)
        }
        Task { await refreshReminder() }
    }

    /// Scene phase changes (`.inactive` is ignored: it happens on the way in and out).
    func setForeground(_ foreground: Bool) {
        let marker = self.marker
        let now = Date.now
        markerQueue.async { marker.setPhase(foreground ? .foreground : .background, now: now) }
    }

    func countdown(now: Date) -> SigningCountdown {
        SigningCountdown(expiration: signing?.expiration, now: now)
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
            reminderStatus = status == .notDetermined ? "promemoria non programmato" : "notifiche non permesse"
            return
        }
        center.removePendingNotificationRequests(withIdentifiers: [Self.reminderID])
        let now = Date.now
        guard let date = countdown(now: now).reminderDate(now: now) else {
            reminderStatus = "nessun promemoria: scadenza ignota o troppo vicina"
            return
        }
        let content = UNMutableNotificationContent()
        content.title = "Sonance: rinnova la firma"
        content.body = "La firma scade domani. Collega l'iPhone al PC e reinstalla con Sideloadly."
        content.sound = .default
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        let request = UNNotificationRequest(
            identifier: Self.reminderID, content: content,
            trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
        )
        do {
            try await center.add(request)
            reminderStatus = "promemoria: \(date.formatted(date: .abbreviated, time: .shortened))"
        } catch {
            reminderStatus = "promemoria non programmato (errore \((error as NSError).code))"
        }
    }

    // MARK: - Report

    func reportLines(now: Date) -> [String] {
        var lines = ["", "Diagnostica (2.2):"]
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
                + (record.lastUnclean.map { " (ultima \($0.formatted(date: .abbreviated, time: .shortened)))" } ?? ""))
        }
        if places.isEmpty {
            lines.append("  persistenza: in lettura")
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
    nonisolated static func physFootprint() -> UInt64? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? info.phys_footprint : nil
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

    /// nil when the keychain refuses the write (the place then shows "non leggibile").
    static func touch(build: String, now: Date) -> PersistenceProbe.Outcome? {
        let outcome = PersistenceProbe.touch(stored: read(), build: build, now: now)
        return write(outcome.encoded) == errSecSuccess ? outcome : nil
    }

    private static func read() -> Data? {
        var query = base
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess else { return nil }
        return item as? Data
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
