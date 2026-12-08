import AVFoundation
import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import SonanceAudio
import SonanceCore
import UniformTypeIdentifiers

// The blocking and decoding steps of the import (ADR 0030): file reads with coordination, hashing, staging copy,
// validation, tags and the cover. Everything here is `@concurrent` (runs on the global executor, never on the main
// actor and never on the importer actor) and returns Sendable values. No function logs or returns a path or a name.

/// Result of one worker step.
enum StepResult<Value: Sendable>: Sendable {
    case value(Value)
    /// The file cannot be imported; the reason goes to the Inbox.
    case failed(InboxReason)
    /// The task was cancelled; nothing was changed (the item stays queued).
    case cancelled
    /// Writing in the app's own storage failed (disk full, directory gone): not the file's fault, the batch pauses.
    case storage
}

/// Internal errors of the synchronous helpers.
enum ImportIOError: Error, Sendable {
    case unreadable
    case empty
    case cancelled
    case storage
}

/// A file copied into `Staging/`.
struct StagedFile: Sendable, Equatable {
    /// Full SHA-256, lowercase hex.
    let digest: String
    let byteSize: Int64
}

/// What the decoder said about a staged file.
struct AudioFacts: Sendable, Equatable {
    let durationMs: Int?
    let sampleRate: Int
    let channels: Int
    let codec: String?
}

enum ValidationOutcome: Sendable, Equatable {
    case valid(AudioFacts)
    case invalid(InboxReason)
}

// MARK: - Synchronous file helpers

enum ImportIO {
    /// Read and hash granularity (1 MiB, ADR 0030 #3).
    static let chunkBytes: Int = 1_048_576

    static func checkCancelled() throws {
        if Task.isCancelled { throw ImportIOError.cancelled }
    }

    /// Reads `url` under a read coordination (File Provider and SMB shares materialize the file for it).
    static func coordinatedRead<T>(_ url: URL, _ body: (URL) throws -> T) throws -> T {
        var coordinationError: NSError? = nil
        var outcome: Result<T, Error>? = nil
        let coordinator: NSFileCoordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(readingItemAt: url, options: [], error: &coordinationError) { (readURL: URL) -> Void in
            outcome = Result<T, Error> { try body(readURL) }
        }
        if coordinationError != nil { throw ImportIOError.unreadable }
        guard let finished: Result<T, Error> = outcome else { throw ImportIOError.unreadable }
        return try finished.get()
    }

    /// Size and SHA-256 of the first and last MiB (`PartialKey.sampleRanges`).
    static func partialKey(at url: URL) throws -> PartialKey {
        return try coordinatedRead(url) { (readURL: URL) throws -> PartialKey in
            let handle: FileHandle
            do {
                handle = try FileHandle(forReadingFrom: readURL)
            } catch {
                throw ImportIOError.unreadable
            }
            defer { try? handle.close() }
            let end: UInt64 = try handle.seekToEnd()
            guard let size: Int64 = Int64(exactly: end) else { throw ImportIOError.unreadable }
            if size == 0 { throw ImportIOError.empty }
            var hasher: SHA256 = SHA256()
            for range: Range<Int64> in PartialKey.sampleRanges(forSize: size) {
                try handle.seek(toOffset: UInt64(range.lowerBound))
                var remaining: Int64 = range.upperBound - range.lowerBound
                while remaining > 0 {
                    try checkCancelled()
                    let wanted: Int = Int(min(remaining, Int64(chunkBytes)))
                    guard let data: Data = try handle.read(upToCount: wanted), !data.isEmpty else {
                        throw ImportIOError.unreadable  // the file shrank while it was read
                    }
                    hasher.update(data: data)
                    remaining -= Int64(data.count)
                }
            }
            guard let key: PartialKey = PartialKey(size: size, digestHex: Hex.encode(Array(hasher.finalize()))) else {
                throw ImportIOError.unreadable
            }
            return key
        }
    }

    /// SHA-256 of the whole file, 1 MiB at a time.
    static func fullDigest(at url: URL) throws -> String {
        return try coordinatedRead(url) { (readURL: URL) throws -> String in
            let handle: FileHandle
            do {
                handle = try FileHandle(forReadingFrom: readURL)
            } catch {
                throw ImportIOError.unreadable
            }
            defer { try? handle.close() }
            var hasher: SHA256 = SHA256()
            var reading: Bool = true
            while reading {
                try checkCancelled()
                reading = try autoreleasepool { () throws -> Bool in
                    guard let data: Data = try handle.read(upToCount: chunkBytes), !data.isEmpty else { return false }
                    hasher.update(data: data)
                    return true
                }
            }
            return Hex.encode(Array(hasher.finalize()))
        }
    }

    /// Streams `source` into `destination` in 1 MiB chunks, hashing in the same pass. The destination is created
    /// (an existing file is replaced) and flushed to disk. A failure on the reading side is `unreadable`, a failure
    /// on the writing side is `storage`.
    static func copyHashing(from source: URL, to destination: URL) throws -> StagedFile {
        return try coordinatedRead(source) { (readURL: URL) throws -> StagedFile in
            let input: FileHandle
            do {
                input = try FileHandle(forReadingFrom: readURL)
            } catch {
                throw ImportIOError.unreadable
            }
            defer { try? input.close() }
            let manager: FileManager = FileManager.default
            try? manager.removeItem(at: destination)
            guard manager.createFile(atPath: destination.path(percentEncoded: false), contents: nil) else {
                throw ImportIOError.storage
            }
            let output: FileHandle
            do {
                output = try FileHandle(forWritingTo: destination)
            } catch {
                throw ImportIOError.storage
            }
            defer { try? output.close() }
            var hasher: SHA256 = SHA256()
            var total: Int64 = 0
            var reading: Bool = true
            while reading {
                try checkCancelled()
                reading = try autoreleasepool { () throws -> Bool in
                    let chunk: Data?
                    do {
                        chunk = try input.read(upToCount: chunkBytes)
                    } catch {
                        throw ImportIOError.unreadable
                    }
                    guard let data: Data = chunk, !data.isEmpty else { return false }
                    hasher.update(data: data)
                    do {
                        try output.write(contentsOf: data)
                    } catch {
                        throw ImportIOError.storage
                    }
                    total += Int64(data.count)
                    return true
                }
            }
            do {
                try output.synchronize()
            } catch {
                throw ImportIOError.storage
            }
            return StagedFile(digest: Hex.encode(Array(hasher.finalize())), byteSize: total)
        }
    }

    /// Maps a thrown error to a step result.
    static func result<Value: Sendable>(_ body: () throws -> Value) -> StepResult<Value> {
        do {
            return StepResult<Value>.value(try body())
        } catch let failure as ImportIOError {
            switch failure {
            case .empty: return StepResult<Value>.failed(.empty)
            case .unreadable: return StepResult<Value>.failed(.unreadable)
            case .cancelled: return StepResult<Value>.cancelled
            case .storage: return StepResult<Value>.storage
            }
        } catch is CancellationError {
            return StepResult<Value>.cancelled
        } catch {
            return StepResult<Value>.failed(.unreadable)
        }
    }

    /// Only a-z and 0-9, at most 8 characters, never empty: safe to put in a file name.
    static func safeExtension(_ text: String?) -> String {
        guard let text: String = text else { return "audio" }
        var kept: String = ""
        for scalar: Unicode.Scalar in text.lowercased().unicodeScalars {
            let value: UInt32 = scalar.value
            let isDigit: Bool = value >= 0x30 && value <= 0x39
            let isLetter: Bool = value >= 0x61 && value <= 0x7A
            if (isDigit || isLetter) && kept.count < 8 { kept.unicodeScalars.append(scalar) }
        }
        return kept.isEmpty ? "audio" : kept
    }
}

// MARK: - Async steps

enum ImportWorker {
    /// Lists a source and makes its bookmark while access is open.
    @concurrent static func list(_ source: any ImportSource) async -> StepResult<ImportListing> {
        let access: ImportAccess = source.openAccess()
        defer { access.end() }
        return ImportIO.result { () throws -> ImportListing in
            let listed: ImportFileList = try source.listFiles()
            return ImportListing(files: listed.files, bookmark: source.makeBookmark(), deferred: listed.deferred)
        }
    }

    /// First step of a file: empty? readable? and its partial key.
    @concurrent static func probe(_ url: URL) async -> StepResult<PartialKey> {
        return ImportIO.result { () throws -> PartialKey in try ImportIO.partialKey(at: url) }
    }

    /// Full SHA-256 of the original (only for a partial-key match).
    @concurrent static func fullDigest(_ url: URL) async -> StepResult<String> {
        return ImportIO.result { () throws -> String in try ImportIO.fullDigest(at: url) }
    }

    /// Copies the original into `destination` (in `Staging/`) hashing in the same pass.
    @concurrent static func stage(from source: URL, to destination: URL) async -> StepResult<StagedFile> {
        return ImportIO.result { () throws -> StagedFile in try ImportIO.copyHashing(from: source, to: destination) }
    }

    /// Opens the staged copy with the decoder and checks protection and the tail (ADR 0030 #5).
    @concurrent static func validate(_ url: URL) async -> ValidationOutcome {
        let asset: AVURLAsset = AVURLAsset(url: url)
        if let protected: Bool = try? await asset.load(.hasProtectedContent), protected {
            return ValidationOutcome.invalid(.drm)
        }
        let file: AVAudioFile
        do {
            file = try AVAudioFile(forReading: url)
        } catch {
            return ValidationOutcome.invalid(.unreadable)
        }
        let format: AVAudioFormat = file.processingFormat
        let length: AVAudioFramePosition = file.length
        let rate: Double = format.sampleRate
        let channels: Int = Int(format.channelCount)
        if !(rate > 0) || channels <= 0 { return ValidationOutcome.invalid(.unreadable) }
        if length <= 0 { return ValidationOutcome.invalid(.empty) }

        // The head and the tail must decode: a file cut short opens (its header is fine) but cannot be read to the end.
        let probeFrames: AVAudioFrameCount = AVAudioFrameCount(min(Int64(4096), length))
        guard let buffer: AVAudioPCMBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: probeFrames) else {
            return ValidationOutcome.invalid(.unreadable)
        }
        file.framePosition = 0
        do {
            try file.read(into: buffer, frameCount: probeFrames)
        } catch {
            return ValidationOutcome.invalid(.unreadable)
        }
        if buffer.frameLength == 0 { return ValidationOutcome.invalid(.unreadable) }
        file.framePosition = max(0, length - AVAudioFramePosition(probeFrames))
        do {
            try file.read(into: buffer, frameCount: probeFrames)
        } catch {
            return ValidationOutcome.invalid(.truncated)
        }
        if buffer.frameLength == 0 { return ValidationOutcome.invalid(.truncated) }

        let seconds: Double = Double(length) / rate
        let milliseconds: Int? = Int(exactly: (seconds * 1000).rounded())
        return ValidationOutcome.valid(
            AudioFacts(durationMs: milliseconds, sampleRate: Int(rate.rounded()), channels: channels, codec: codec(of: file))
        )
    }

    /// Short lowercase name of the file's codec from its format id (four characters), nil when unknown.
    private static func codec(of file: AVAudioFile) -> String? {
        let settings: [String: Any] = file.fileFormat.settings
        guard let number: NSNumber = settings[AVFormatIDKey] as? NSNumber else { return nil }
        let value: UInt32 = number.uint32Value
        var text: String = ""
        let shifts: [UInt32] = [24, 16, 8, 0]
        for shift: UInt32 in shifts {
            let byte: UInt8 = UInt8(truncatingIfNeeded: value >> shift)
            if byte >= 0x20 && byte < 0x7F { text.unicodeScalars.append(Unicode.Scalar(byte)) }
        }
        text = text.trimmingCharacters(in: .whitespaces).lowercased()
        if text == ".mp3" { return "mp3" }
        return text.isEmpty ? nil : text
    }

    /// Tags: AVFoundation first, our own parsers fill what it did not give (ADR 0019).
    @concurrent static func readTags(_ url: URL) async -> TagSet {
        let system: TagSet = await SystemTagReader.avFoundation(url).tags
        if system.title != nil && system.artist != nil && system.artwork != nil { return system }
        let own: TagSet = SystemTagReader.own(url).tags
        return system.filling(from: own)
    }

    /// The pressing palette of an embedded cover: 64 px thumbnail through ImageIO, RGBA bytes, `PaletteExtractor`.
    @concurrent static func palette(fromCover bytes: [UInt8]) async -> PressingPalette? {
        guard let image: RGBAImage = ImportCover.thumbnail(from: bytes, side: 64) else { return nil }
        return PaletteExtractor().extract(image)
    }

    /// The album cover file of an embedded cover (ADR 0032 #5): longest side at most 600 px, JPEG quality 0.85.
    @concurrent static func coverJPEG(fromCover bytes: [UInt8]) async -> Data? {
        return ImportCover.jpeg(from: bytes, side: 600, quality: 0.85)
    }
}

// MARK: - Cover

enum ImportCover {
    /// Covers larger than this are not decoded (the tag readers cap an element at 64 MiB; this is tighter).
    static let maximumBytes: Int = 24 * 1024 * 1024

    /// A thumbnail of at most `side` pixels as straight-alpha-ish RGBA (premultiplied, which is identical for the
    /// opaque covers the palette needs). Nil for data ImageIO cannot decode.
    static func thumbnail(from bytes: [UInt8], side: Int) -> RGBAImage? {
        if bytes.isEmpty || bytes.count > maximumBytes || side <= 0 { return nil }
        let data: CFData = Data(bytes) as CFData
        guard let source: CGImageSource = CGImageSourceCreateWithData(data, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: side,
        ]
        guard let image: CGImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        let width: Int = image.width
        let height: Int = image.height
        if width <= 0 || height <= 0 || width > 4096 || height > 4096 { return nil }
        var pixels: [UInt8] = [UInt8](repeating: 0, count: width * height * 4)
        let space: CGColorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo: CGBitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        let drawn: Bool = pixels.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) -> Bool in
            guard let context: CGContext = CGContext(
                data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: space, bitmapInfo: bitmapInfo.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        if !drawn { return nil }
        return RGBAImage(width: width, height: height, pixels: pixels)
    }

    /// The cover re-encoded as JPEG, longest side at most `side` pixels (never upscaled). Nil for data ImageIO
    /// cannot decode or encode.
    static func jpeg(from bytes: [UInt8], side: Int, quality: Double) -> Data? {
        if bytes.isEmpty || bytes.count > maximumBytes || side <= 0 { return nil }
        guard let source: CGImageSource = CGImageSourceCreateWithData(Data(bytes) as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: side,
        ]
        guard let image: CGImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        let output: NSMutableData = NSMutableData()
        guard let destination: CGImageDestination = CGImageDestinationCreateWithData(
            output as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil)
        else { return nil }
        let properties: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }
}
