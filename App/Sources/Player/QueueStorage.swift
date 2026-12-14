import Foundation
import SonanceCore

/// The queue between launches (ADR 0036): `QueueSnapshot` as JSON in the library folder (`queue.json`), written
/// atomically. Track IDs only, no titles. It is not part of a backup; a staged restore discards it (the restored
/// database may give the same IDs to other tracks).
enum QueueStorage {
    static let fileName: String = "queue.json"

    static func url(_ layout: LibraryLayout) -> URL {
        layout.root.appending(path: fileName, directoryHint: .notDirectory)
    }

    static func save(_ snapshot: QueueSnapshot) {
        guard let layout: LibraryLayout = LibraryLayout.current else { return }
        do {
            try FileManager.default.createDirectory(at: layout.root, withIntermediateDirectories: true)
            let data: Data = try JSONEncoder().encode(snapshot)
            try data.write(to: url(layout), options: [.atomic])
        } catch {
            DiagLog.log("queue: save FAILED (\((error as NSError).code))")
        }
    }

    /// The saved queue; nil when there is none, it cannot be read, or a restore is waiting to be applied.
    static func load() -> QueueSnapshot? {
        guard let layout: LibraryLayout = LibraryLayout.current else { return nil }
        let file: URL = url(layout)
        if FileManager.default.fileExists(atPath: layout.restoreReadyURL.path(percentEncoded: false)) {
            try? FileManager.default.removeItem(at: file)
            DiagLog.log("queue: discarded (restore staged)")
            return nil
        }
        guard let data: Data = try? Data(contentsOf: file) else { return nil }
        do {
            return try JSONDecoder().decode(QueueSnapshot.self, from: data)
        } catch {
            DiagLog.log("queue: unreadable, discarded")
            try? FileManager.default.removeItem(at: file)
            return nil
        }
    }
}
