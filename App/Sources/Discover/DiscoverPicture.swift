import CoreGraphics
import Foundation
import ImageIO
import SonanceCore
import SonanceServices
import SwiftUI
import UIKit

/// The bytes of one picture while they arrive: refused as soon as they pass the limit.
struct DiscoverByteBuffer: Sendable {
    let limit: Int
    private(set) var data: Data = Data()
    private(set) var isOver: Bool = false

    init(limit: Int) {
        self.limit = limit
    }

    /// False once the picture is too big: the download is to be cancelled.
    mutating func append(_ chunk: Data) -> Bool {
        if isOver || data.count + chunk.count > limit {
            isOver = true
            data = Data()
            return false
        }
        data.append(chunk)
        return true
    }
}

private struct DiscoverDownload: Sendable {
    /// nil unless the whole picture arrived with status 200.
    let data: Data?
    let status: Int?
}

/// The session's delegate. `@unchecked Sendable`: `pending` is only touched under `lock`.
private final class DiscoverPictureReceiver: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private struct Pending {
        var buffer: DiscoverByteBuffer
        let continuation: CheckedContinuation<DiscoverDownload, Never>
    }

    private let lock: NSLock = NSLock()
    private var pending: [Int: Pending] = [:]
    /// Tasks cancelled before `register`: the session's answer would find nobody, and the caller would wait for ever.
    private var cancelledEarly: Set<Int> = []

    func run(_ task: URLSessionDataTask, limit: Int) async -> DiscoverDownload {
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<DiscoverDownload, Never>) in
                let entry: Pending = Pending(buffer: DiscoverByteBuffer(limit: limit), continuation: continuation)
                if register(task, entry) {
                    task.resume()
                } else {
                    continuation.resume(returning: DiscoverDownload(data: nil, status: nil))
                }
            }
        } onCancel: {
            cancel(task)
        }
    }

    /// False when the task was already cancelled.
    private func register(_ task: URLSessionTask, _ entry: Pending) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if cancelledEarly.remove(task.taskIdentifier) != nil { return false }
        pending[task.taskIdentifier] = entry
        return true
    }

    private func cancel(_ task: URLSessionTask) {
        lock.lock()
        if pending[task.taskIdentifier] == nil { cancelledEarly.insert(task.taskIdentifier) }
        lock.unlock()
        task.cancel()
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let status: Int? = (dataTask.response as? HTTPURLResponse)?.statusCode
        var keep: Bool = false
        lock.lock()
        if var entry: Pending = pending[dataTask.taskIdentifier], status == 200 {
            keep = entry.buffer.append(data)
            pending[dataTask.taskIdentifier] = entry
        }
        lock.unlock()
        if !keep { dataTask.cancel() }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        let status: Int? = (task.response as? HTTPURLResponse)?.statusCode
        lock.lock()
        let entry: Pending? = pending.removeValue(forKey: task.taskIdentifier)
        lock.unlock()
        guard let entry: Pending = entry else { return }
        let isWhole: Bool = error == nil && status == 200 && !entry.buffer.isOver
        entry.continuation.resume(returning: DiscoverDownload(data: isWhole ? entry.buffer.data : nil, status: status))
    }
}

/// Downloads the pictures of "Scopri", apart from the provider queue: three at a time, 50 MB of disk cache, a limit on
/// the bytes accepted, and a minute of rest when the site says it is busy.
actor DiscoverPictureLoader {
    static let shared: DiscoverPictureLoader = DiscoverPictureLoader()
    static let thumbnailLimit: Int = 2 * 1024 * 1024
    static let coverLimit: Int = 6 * 1024 * 1024
    private static let slots: Int = 3
    private static let rest: Duration = .seconds(60)

    private struct Waiter {
        let id: UUID
        let continuation: CheckedContinuation<Bool, Never>
    }

    private let receiver: DiscoverPictureReceiver
    private let session: URLSession
    private let userAgent: String
    private var restUntil: ContinuousClock.Instant? = nil
    private var active: Int = 0
    private var waiters: [Waiter] = []

    private init() {
        let configuration: URLSessionConfiguration = URLSessionConfiguration.default
        configuration.httpMaximumConnectionsPerHost = DiscoverPictureLoader.slots
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 90
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = URLCache(
            memoryCapacity: 0, diskCapacity: 50 * 1024 * 1024,
            directory: URL.cachesDirectory.appending(path: "DiscoverPictures", directoryHint: .isDirectory))
        let receiver: DiscoverPictureReceiver = DiscoverPictureReceiver()
        self.receiver = receiver
        self.session = URLSession(configuration: configuration, delegate: receiver, delegateQueue: nil)
        let version: String = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "0"
        self.userAgent = ProviderQueue.userAgent(version: version)
    }

    /// nil when the picture is missing, too big, not wanted any more, or the site asked for a rest.
    func data(url: URL, limit: Int) async -> Data? {
        guard !isResting, await acquire() else { return nil }
        defer { release() }
        guard !isResting, !Task.isCancelled else { return nil }
        // The site gives a picture five minutes; a record's cover does not change.
        var request: URLRequest = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let answer: DiscoverDownload = await receiver.run(session.dataTask(with: request), limit: limit)
        if answer.status == 429 || answer.status == 503 {
            restUntil = ContinuousClock.now.advanced(by: DiscoverPictureLoader.rest)
        }
        return answer.data
    }

    private var isResting: Bool {
        guard let until: ContinuousClock.Instant = restUntil else { return false }
        return ContinuousClock.now < until
    }

    private func acquire() async -> Bool {
        if Task.isCancelled { return false }
        if active < DiscoverPictureLoader.slots {
            active += 1
            return true
        }
        let id: UUID = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                if Task.isCancelled {
                    continuation.resume(returning: false)
                } else {
                    waiters.append(Waiter(id: id, continuation: continuation))
                }
            }
        } onCancel: {
            Task { await self.drop(id) }
        }
    }

    private func drop(_ id: UUID) {
        guard let index: Int = waiters.firstIndex(where: { (waiter: Waiter) -> Bool in waiter.id == id }) else { return }
        waiters.remove(at: index).continuation.resume(returning: false)
    }

    /// The last to ask goes first: it is the one on screen after a fast scroll.
    private func release() {
        if let next: Waiter = waiters.popLast() {
            next.continuation.resume(returning: true)
        } else {
            active -= 1
        }
    }
}

/// Decoded pictures in memory (about 16 MB). `@unchecked Sendable`: the only state is an `NSCache`, thread-safe.
private final class DiscoverPictureCache: @unchecked Sendable {
    static let shared: DiscoverPictureCache = DiscoverPictureCache()
    private let cache: NSCache<NSString, UIImage> = NSCache<NSString, UIImage>()

    private init() {
        cache.totalCostLimit = 16 * 1024 * 1024
    }

    func image(_ key: String) -> UIImage? {
        return cache.object(forKey: key as NSString)
    }

    func store(_ image: UIImage, key: String) {
        let cost: Int = image.cgImage.map { (cg: CGImage) -> Int in cg.bytesPerRow * cg.height } ?? 0
        cache.setObject(image, forKey: key as NSString, cost: cost)
    }
}

/// The thumbnail of a record, or its cover file, as pixels.
enum DiscoverPictures {
    /// The site's thumbnails are at most 180 pixels wide (12-25): one size for every page, so none is asked for twice.
    static let thumbnailPixels: Int = 360

    private static func key(_ id: String, _ coverFile: String?, _ pixels: Int) -> String {
        return "\(id)|\(coverFile ?? "")|\(pixels)"
    }

    static func cachedThumbnail(id: String) -> UIImage? {
        return DiscoverPictureCache.shared.image(key(id, nil, thumbnailPixels))
    }

    /// nil when there is none, it cannot be read, or it may not be asked for now.
    @MainActor
    static func image(id: String, coverFile: String?, pixels: Int) async -> UIImage? {
        let name: String = key(id, coverFile, pixels)
        if let hit: UIImage = DiscoverPictureCache.shared.image(name) { return hit }
        let image: UIImage?
        if let fixture: PressingFixture = DiscoverDemo.fixture(id: id) {
            image = await Task.detached(priority: .utility) { () -> UIImage? in
                return DemoCover.cgImage(fixture, pixels: pixels).map { (cg: CGImage) -> UIImage in UIImage(cgImage: cg) }
            }.value
        } else {
            // The demo never opens a connection.
            guard DiscoverDemo.mode == nil, DiscoverEnvironment.app.availability() == .ready else { return nil }
            let url: URL? = coverFile.map { (file: String) -> URL? in DiscoverProvider.fileURL(id: id, fileName: file) }
                ?? DiscoverProvider.thumbnailURL(id: id)
            let limit: Int = coverFile == nil ? DiscoverPictureLoader.thumbnailLimit : DiscoverPictureLoader.coverLimit
            guard let url: URL = url, let data: Data = await DiscoverPictureLoader.shared.data(url: url, limit: limit)
            else { return nil }
            image = await Task.detached(priority: .utility) { () -> UIImage? in
                return DiscoverPictures.decode(data, pixels: pixels)
            }.value
        }
        if let image: UIImage = image { DiscoverPictureCache.shared.store(image, key: name) }
        return image
    }

    private static func decode(_ data: Data, pixels: Int) -> UIImage? {
        let options: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source: CGImageSource = CGImageSourceCreateWithData(data as CFData, options as CFDictionary),
            let image: CGImage = ImageDownsampling.thumbnail(
                from: source, maxPixelSize: max(pixels, 1), cacheImmediately: true)
        else { return nil }
        return UIImage(cgImage: image)
    }

    /// The pressing colours of a picture. Call it off the main actor.
    static func palette(of image: UIImage) -> PressingPalette? {
        guard let small: CGImage = image.preparingThumbnail(of: CGSize(width: 64, height: 64))?.cgImage,
            let rgba: RGBAImage = CoverImage.rgbaImage(small)
        else { return nil }
        return PaletteExtractor().extract(rgba)
    }
}

/// The picture of a record: the thumbnail first, then the cover when `coverFile` is known; a blank vinyl without one.
/// Decorative (the text next to it names the record), so hidden from VoiceOver.
struct DiscoverPicture: View {
    let id: String
    let coverFile: String?
    /// Points the picture is decoded for.
    let points: CGFloat
    /// True: fills the width it is given as a square; false: exactly `points` wide.
    let flexible: Bool
    /// Called with the thumbnail once it is there (the colour of the vinyl comes from it).
    let onThumbnail: @MainActor (UIImage) -> Void

    @Environment(\.displayScale) private var displayScale
    @State private var thumbnail: UIImage? = nil
    @State private var cover: UIImage? = nil
    private var access: DiscoverState = DiscoverState()

    init(
        id: String, coverFile: String? = nil, points: CGFloat, flexible: Bool = false,
        onThumbnail: @escaping @MainActor (UIImage) -> Void = { (_: UIImage) in }
    ) {
        self.id = id
        self.coverFile = coverFile
        self.points = points
        self.flexible = flexible
        self.onThumbnail = onThumbnail
    }

    private var pixels: Int {
        return max(Int((points * displayScale).rounded(.up)), 32)
    }

    private struct LoadKey: Hashable {
        let id: String
        let coverFile: String?
        let pixels: Int
        let isReady: Bool
    }

    var body: some View {
        let shown: UIImage? = cover ?? thumbnail ?? DiscoverPictures.cachedThumbnail(id: id)
        square
            .overlay {
                if let shown: UIImage = shown {
                    Image(uiImage: shown)
                        .resizable()
                        .scaledToFill()
                } else {
                    BlankVinyl(palette: nil)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: max(points * 0.06, 3), style: .continuous))
            .accessibilityHidden(true)
            .task(id: LoadKey(id: id, coverFile: coverFile, pixels: pixels, isReady: access.availability == .ready)) {
                let small: UIImage? = await DiscoverPictures.image(
                    id: id, coverFile: nil, pixels: DiscoverPictures.thumbnailPixels)
                if Task.isCancelled { return }
                if let small: UIImage = small {
                    thumbnail = small
                    onThumbnail(small)
                }
                guard let file: String = coverFile else { return }
                let large: UIImage? = await DiscoverPictures.image(id: id, coverFile: file, pixels: pixels)
                if !Task.isCancelled, let large: UIImage = large { cover = large }
            }
    }

    @ViewBuilder private var square: some View {
        if flexible {
            Color.clear.aspectRatio(1, contentMode: .fit)
        } else {
            Color.clear.frame(width: points, height: points)
        }
    }
}
