import Foundation
import os

/// Minimal file log (ring buffer) for spikes. Never log file names, titles or other personal data.
enum DiagLog {
    private static let logger = Logger(subsystem: "io.github.sirio02.sonance", category: "spike")
    private static let queue = DispatchQueue(label: "sonance.diaglog")
    private static let maxBytes = 256 * 1024

    static let directory: URL = {
        let dir = URL.documentsDirectory.appending(path: "Logs", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    static let fileURL: URL = directory.appending(path: "sonance.log")

    static func log(_ message: String) {
        logger.info("\(message, privacy: .public)")
        let line = "\(Date.now.ISO8601Format()) \(message)\n"
        queue.async { append(line) }
    }

    /// Last lines of the log, for the shareable report.
    static func tail(_ count: Int) -> String {
        queue.sync {
            guard let text = try? String(contentsOf: fileURL, encoding: .utf8) else { return "(log vuoto)" }
            return text.split(separator: "\n").suffix(count).joined(separator: "\n")
        }
    }

    private static func append(_ line: String) {
        let data = Data(line.utf8)
        guard let handle = try? FileHandle(forWritingTo: fileURL) else {
            try? data.write(to: fileURL)
            return
        }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: data)
        if let size = try? handle.offset(), size > UInt64(maxBytes) {
            try? handle.close()
            trim()
        }
    }

    private static func trim() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        try? data.suffix(maxBytes / 2).write(to: fileURL, options: .atomic)
    }
}
