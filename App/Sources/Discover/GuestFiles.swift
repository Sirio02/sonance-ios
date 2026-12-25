import AVFoundation
import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import SonanceCore
import UniformTypeIdentifiers

/// The temporary folder of "Scopri" (slice 8.2, ADR 0052): the tracks being listened to and the pictures of their discs.
/// In `Caches/`: outside the library, so no backup carries it, and iOS may empty it when the phone is full. File names are
/// hashes. File work: call it off the main actor, except for the look at one name.
enum GuestFiles {
    /// `CoverImage` tells these pictures from the covers of the library by it.
    static let coverPrefix: String = "guest-cover-"

    /// The demo starts from an empty folder of its own at each launch.
    static let folder: URL = DiscoverDemo.mode == nil
        ? URL.cachesDirectory.appending(path: "DiscoverTracks", directoryHint: .isDirectory)
        : URL.temporaryDirectory.appending(path: "DiscoverDemo-\(UUID().uuidString)", directoryHint: .isDirectory)

    static func url(_ name: String, in root: URL = GuestFiles.folder) -> URL {
        return root.appending(path: name, directoryHint: .notDirectory)
    }

    static func exists(_ name: String, in root: URL = GuestFiles.folder) -> Bool {
        return FileManager.default.fileExists(atPath: url(name, in: root).path(percentEncoded: false))
    }

    static func trackName(_ key: GuestKey) -> String {
        return hash(key.recordID + "\n" + key.fileName) + ".mp3"
    }

    /// The thumbnail comes first, the large picture later: two names, so nobody keeps the small one by mistake.
    static func coverName(recordID: String, isLarge: Bool) -> String {
        return coverPrefix + String(hash(recordID).prefix(24)) + (isLarge ? "-l" : "-s") + ".jpg"
    }

    static func hash(_ text: String) -> String {
        return SHA256.hash(data: Data(text.utf8)).map { (byte: UInt8) -> String in String(format: "%02x", byte) }.joined()
    }

    /// The file was put on the disc now: it leaves last.
    static func touch(_ name: String, in root: URL = GuestFiles.folder) {
        try? FileManager.default.setAttributes(
            [.modificationDate: Date()], ofItemAtPath: url(name, in: root).path(percentEncoded: false))
    }

    @concurrent
    static func copy(_ name: String, in root: URL, to destination: URL) async -> GuestCopy {
        guard exists(name, in: root) else { return .noFile }
        let manager: FileManager = FileManager.default
        let part: URL = destination.appendingPathExtension("part")
        do {
            try? manager.removeItem(at: part)
            try manager.copyItem(at: url(name, in: root), to: part)
            try? manager.removeItem(at: destination)
            try manager.moveItem(at: part, to: destination)
            return .done
        } catch {
            try? manager.removeItem(at: part)
            return exists(name, in: root) ? .failed : .noFile
        }
    }

    static func files(in root: URL = GuestFiles.folder) -> [GuestFile] {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        let found: [URL] = (try? FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: Array(keys))) ?? []
        return found.compactMap { (url: URL) -> GuestFile? in
            guard let values: URLResourceValues = try? url.resourceValues(forKeys: keys), values.isRegularFile == true
            else { return nil }
            return GuestFile(
                name: url.lastPathComponent, bytes: Int64(values.fileSize ?? 0),
                usedAt: (values.contentModificationDate ?? .distantPast).timeIntervalSinceReferenceDate)
        }
    }

    @concurrent
    static func bytes(in root: URL = GuestFiles.folder) async -> Int64 {
        return files(in: root).reduce(0) { (sum: Int64, file: GuestFile) -> Int64 in sum + file.bytes }
    }

    /// Brings the folder back within `limit` (`GuestRules.leaving`). Returns the names that went.
    @concurrent
    static func trim(kept: Set<String>, limit: Int64, in root: URL = GuestFiles.folder) async -> [String] {
        return GuestRules.leaving(files(in: root), kept: kept, limit: limit).filter { (name: String) -> Bool in
            (try? FileManager.default.removeItem(at: url(name, in: root))) != nil
        }
    }

    /// Writes a picture as JPEG. False when it could not.
    static func write(_ image: CGImage, name: String, in root: URL = GuestFiles.folder) -> Bool {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let data: NSMutableData = NSMutableData()
        guard let destination: CGImageDestination = CGImageDestinationCreateWithData(
            data as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil) else { return false }
        let options: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.9]
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return false }
        return (try? (data as Data).write(to: url(name, in: root), options: [.atomic])) != nil
    }

    /// Whether the player can open it: the site may answer with a page instead of the file.
    static func isPlayable(_ url: URL) -> Bool {
        guard let file: AVAudioFile = try? AVAudioFile(forReading: url) else { return false }
        return file.length > 0
    }
}
