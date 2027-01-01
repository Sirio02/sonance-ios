import Foundation
import MetricKit

/// MetricKit probe: payloads arrive at most once a day, so the counters are persisted. The payloads themselves go beside the
/// log as files, the newest few of each kind.
final class MetricsSubscriber: NSObject, MXMetricManagerSubscriber, @unchecked Sendable {
    static let shared = MetricsSubscriber()
    private static let metricKey = "spike.mxMetricCount"
    private static let diagnosticKey = "spike.mxDiagnosticCount"
    private static let metricKind = "metric"
    private static let diagnosticKind = "diagnostic"

    func start() {
        MXMetricManager.shared.add(self)
        DiagLog.log("MetricKit: subscribed")
        // Versions before 1.0.0 never deleted one.
        Task.detached(priority: .background) {
            MetricFiles.prune(kind: MetricsSubscriber.metricKind, in: DiagLog.directory)
            MetricFiles.prune(kind: MetricsSubscriber.diagnosticKind, in: DiagLog.directory)
        }
    }

    func didReceive(_ payloads: [MXMetricPayload]) {
        Self.bump(Self.metricKey, by: payloads.count)
        for payload in payloads {
            MetricFiles.save(payload.jsonRepresentation(), kind: Self.metricKind, in: DiagLog.directory)
        }
        MetricFiles.prune(kind: Self.metricKind, in: DiagLog.directory)
        DiagLog.log("MetricKit: \(payloads.count) metric payload(s)")
    }

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        Self.bump(Self.diagnosticKey, by: payloads.count)
        for payload in payloads {
            MetricFiles.save(payload.jsonRepresentation(), kind: Self.diagnosticKind, in: DiagLog.directory)
        }
        MetricFiles.prune(kind: Self.diagnosticKind, in: DiagLog.directory)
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
}

/// The files of the payloads, "metrickit-<kind>-<seconds>-<index>.json": their names sort by time. No state: the system calls
/// on a queue of its own.
enum MetricFiles {
    static let keptPerKind: Int = 5
    /// More payloads than this in one second are not worth a file.
    private static let maximumPerSecond: Int = 100

    static func save(_ data: Data, kind: String, in directory: URL, now: Date = Date()) {
        let start: String = prefix(of: kind) + String(Int(now.timeIntervalSince1970))
        for index: Int in 0..<maximumPerSecond {
            let number: String = index < 10 ? "0\(index)" : "\(index)"
            let url: URL = directory.appending(path: "\(start)-\(number).json", directoryHint: .notDirectory)
            do {
                try data.write(to: url, options: .withoutOverwriting)
                return
            } catch CocoaError.fileWriteFileExists {
                continue  // another payload of the same delivery
            } catch {
                return
            }
        }
    }

    /// Deletes all but the newest `keptPerKind` files of a kind.
    static func prune(kind: String, in directory: URL) {
        let manager: FileManager = FileManager.default
        let names: [String] = (try? manager.contentsOfDirectory(atPath: directory.path(percentEncoded: false))) ?? []
        for name: String in stale(names, kind: kind) {
            try? manager.removeItem(at: directory.appending(path: name, directoryHint: .notDirectory))
        }
    }

    /// Those of `names` that go: never a file of another kind or of something else.
    static func stale(_ names: [String], kind: String) -> [String] {
        let start: String = prefix(of: kind)
        let files: [String] = names.filter { (name: String) -> Bool in name.hasPrefix(start) && name.hasSuffix(".json") }
        return Array(files.sorted().dropLast(keptPerKind))
    }

    private static func prefix(of kind: String) -> String {
        return "metrickit-\(kind)-"
    }
}
