import Foundation

/// Append-only text log in one file (SPEC 16.1: `Documents/Logs`, visible in Files). When the file grows past
/// `maxBytes` it keeps only its newer half, cut at a line boundary. Every call is serialized on a private
/// queue, so any thread may log. Callers must never pass personal data (file names, titles, IDs): the user
/// shares this text.
public final class LogRing: Sendable {
    public let fileURL: URL
    public let maxBytes: Int
    private let queue: DispatchQueue

    public init(fileURL: URL, maxBytes: Int = 256 * 1024) {
        self.fileURL = fileURL
        self.maxBytes = max(1024, maxBytes)
        self.queue = DispatchQueue(label: "sonance.logring")
        try? FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
    }

    /// Appends one line, prefixed with the ISO 8601 time. Returns at once; the write happens on the queue.
    public func append(_ message: String, at date: Date = Date()) {
        let line = Self.format(message, at: date)
        queue.async { [self] in write(line) }
    }

    /// Waits until every pending line is on disk.
    public func flush() {
        queue.sync {}
    }

    /// The last `count` lines, oldest first (pending lines included).
    public func tail(_ count: Int) -> [String] {
        queue.sync {
            guard count > 0, let data = try? Data(contentsOf: fileURL) else { return [] }
            let lines = String(decoding: data, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: true)
            return lines.suffix(count).map(String.init)
        }
    }

    /// Current size of the file in bytes (0 when missing).
    public func size() -> Int {
        queue.sync { Self.fileSize(fileURL) }
    }

    /// One log line: time, a space, the message with newlines flattened (one entry = one line).
    static func format(_ message: String, at date: Date) -> String {
        let flat = message.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ")
        return "\(date.ISO8601Format()) \(flat)\n"
    }

    private func write(_ line: String) {
        let data = Data(line.utf8)
        var size = data.count
        if let handle = try? FileHandle(forWritingTo: fileURL) {
            let end = (try? handle.seekToEnd()) ?? 0
            try? handle.write(contentsOf: data)
            try? handle.close()
            size += Int(end)
        } else {
            try? data.write(to: fileURL)
        }
        if size > maxBytes { trim() }
    }

    /// Size through a file handle: attribute dictionaries bridge differently on Linux and Apple platforms.
    private static func fileSize(_ url: URL) -> Int {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return 0 }
        defer { try? handle.close() }
        return Int((try? handle.seekToEnd()) ?? 0)
    }

    /// Keeps the newer half, starting at the first full line.
    private func trim() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        var kept = data.suffix(maxBytes / 2)
        if let newline = kept.firstIndex(of: UInt8(ascii: "\n")) {
            kept = kept[kept.index(after: newline)...]
        }
        try? Data(kept).write(to: fileURL, options: .atomic)
    }
}
