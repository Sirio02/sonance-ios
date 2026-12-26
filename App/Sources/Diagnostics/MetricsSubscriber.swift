import Foundation
import MetricKit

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
