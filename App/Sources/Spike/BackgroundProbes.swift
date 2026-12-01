import BackgroundTasks
import Foundation
import MetricKit

/// BGProcessingTask probe: registered at launch, submitted on demand and when the app goes to background.
enum MaintenanceTask {
    static let identifier = "io.github.sirio02.sonance.maintenance"
    private static let lastRunKey = "spike.bgLastRun"
    private static let runCountKey = "spike.bgRunCount"
    private static let submitResultKey = "spike.bgSubmitResult"
    private static let registeredKey = "spike.bgRegistered"
    private static let pendingKey = "spike.bgPending"

    static func register() {
        let ok = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil) { task in
            let defaults = UserDefaults.standard
            defaults.set(Date.now.timeIntervalSince1970, forKey: lastRunKey)
            defaults.set(defaults.integer(forKey: runCountKey) + 1, forKey: runCountKey)
            DiagLog.log("BGProcessingTask: run")
            task.setTaskCompleted(success: true)
            submit()
        }
        UserDefaults.standard.set(ok, forKey: registeredKey)
        DiagLog.log("BGProcessingTask: register \(ok ? "ok" : "FAILED")")
    }

    /// Submitting a pending identifier replaces the request (Apple docs), which would push `earliestBeginDate`
    /// forward on every backgrounding: submit only when nothing is pending.
    static func submitIfNeeded() {
        BGTaskScheduler.shared.getPendingTaskRequests { requests in
            let pending = requests.filter { $0.identifier == identifier }.count
            UserDefaults.standard.set(pending, forKey: pendingKey)
            if pending == 0 {
                submit()
            } else {
                DiagLog.log("BGProcessingTask: already pending, not resubmitted")
            }
        }
    }

    /// Always submits (replaces any pending request). Used by the "Pianifica" button.
    @discardableResult
    static func submit() -> String {
        let request = BGProcessingTaskRequest(identifier: identifier)
        request.requiresExternalPower = false
        request.requiresNetworkConnectivity = false
        request.earliestBeginDate = .now.addingTimeInterval(15 * 60)
        let result: String
        do {
            try BGTaskScheduler.shared.submit(request)
            UserDefaults.standard.set(1, forKey: pendingKey)
            result = "submit ok \(Date.now.formatted(date: .omitted, time: .shortened))"
        } catch {
            result = "submit errore \((error as NSError).domain) \((error as NSError).code)"
        }
        UserDefaults.standard.set(result, forKey: submitResultKey)
        DiagLog.log("BGProcessingTask: \(result)")
        return result
    }

    static var summary: String {
        let defaults = UserDefaults.standard
        let registered = defaults.bool(forKey: registeredKey) ? "registrato" : "NON registrato"
        let submit = defaults.string(forKey: submitResultKey) ?? "mai inviato"
        let runs = defaults.integer(forKey: runCountKey)
        let last = defaults.object(forKey: lastRunKey) as? Double
        let lastText = last.map { Date(timeIntervalSince1970: $0).formatted(date: .abbreviated, time: .shortened) } ?? "mai"
        let pending = defaults.integer(forKey: pendingKey)
        return "\(registered) · \(submit) · in attesa \(pending) · esecuzioni \(runs) (ultima: \(lastText))"
    }
}

/// MetricKit probe: payloads arrive at most once a day, so the counters are persisted.
final class MetricsSubscriber: NSObject, MXMetricManagerSubscriber, @unchecked Sendable {
    static let shared = MetricsSubscriber()
    private static let metricKey = "spike.mxMetricCount"
    private static let diagnosticKey = "spike.mxDiagnosticCount"

    func start() {
        MXMetricManager.shared.add(self)
        DiagLog.log("MetricKit: subscribed")
    }

    func didReceive(_ payloads: [MXMetricPayload]) {
        Self.bump(Self.metricKey, by: payloads.count)
        for payload in payloads { Self.save(payload.jsonRepresentation(), kind: "metric") }
        DiagLog.log("MetricKit: \(payloads.count) metric payload(s)")
    }

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        Self.bump(Self.diagnosticKey, by: payloads.count)
        for payload in payloads { Self.save(payload.jsonRepresentation(), kind: "diagnostic") }
        DiagLog.log("MetricKit: \(payloads.count) diagnostic payload(s)")
    }

    static var summary: String {
        let defaults = UserDefaults.standard
        let manager = MXMetricManager.shared
        return "metriche \(defaults.integer(forKey: metricKey)) · diagnostici \(defaults.integer(forKey: diagnosticKey))"
            + " · passati \(manager.pastPayloads.count)/\(manager.pastDiagnosticPayloads.count)"
    }

    private static func bump(_ key: String, by count: Int) {
        let defaults = UserDefaults.standard
        defaults.set(defaults.integer(forKey: key) + count, forKey: key)
    }

    private static func save(_ data: Data, kind: String) {
        let name = "metrickit-\(kind)-\(Int(Date.now.timeIntervalSince1970)).json"
        try? data.write(to: DiagLog.directory.appending(path: name))
    }
}
