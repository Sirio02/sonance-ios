import Foundation
import os
import SonanceDiagnostics

/// The app's file log (SPEC 16.1): `Documents/Logs/sonance.log`, trimmed by `LogRing`, shareable from
/// Impostazioni → Avanzate. Never log file names, titles, IDs or other personal data.
enum DiagLog {
    private static let logger = Logger(subsystem: "io.github.sirio02.sonance", category: "app")

    static let directory: URL = URL.documentsDirectory.appending(path: "Logs", directoryHint: .isDirectory)
    static let fileURL: URL = directory.appending(path: "sonance.log")
    private static let ring = LogRing(fileURL: fileURL)

    static func log(_ message: String) {
        logger.info("\(message, privacy: .public)")
        ring.append(message)
    }

    /// Last lines of the log, for the shareable report.
    static func tail(_ count: Int) -> String {
        let lines = ring.tail(count)
        return lines.isEmpty ? "(log vuoto)" : lines.joined(separator: "\n")
    }

    static var sizeBytes: Int { ring.size() }

    /// Waits until pending lines are written (before sharing the file).
    static func flush() { ring.flush() }
}
