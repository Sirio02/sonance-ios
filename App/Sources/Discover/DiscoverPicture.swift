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
    var isTooBig: Bool = false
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
        // The size the site declares, -1 when it says none: a picture too big is refused at its first bytes.
        if var entry: Pending = pending[dataTask.taskIdentifier], status == 200,
           dataTask.countOfBytesExpectedToReceive <= Int64(entry.buffer.limit) {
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
        entry.continuation.resume(
            returning: DiscoverDownload(
                data: isWhole ? entry.buffer.data : nil, status: status,
                isTooBig: entry.buffer.isOver || task.countOfBytesExpectedToReceive > Int64(entry.buffer.limit)))
    }
}

/// How the request of a picture ended.
enum DiscoverPictureAnswer<Value: Sendable>: Sendable {
    case found(Value)
    /// Missing, too big or not a picture: not asked again.
    case nothing
    /// No network, a busy site, or the minute of rest: worth another try while the picture is on screen.
    case later
}

/// Downloads the pictures of "Scopri", apart from the provider queue: three at a time, a disk cache, a limit on the
/// bytes accepted, and a minute of rest when the site says it is busy.
actor DiscoverPictureLoader {
    static let shared: DiscoverPictureLoader = DiscoverPictureLoader()
    static let thumbnailLimit: Int = 2 * 1024 * 1024
    static let coverLimit: Int = Int(DiscoverRules.maximumCoverBytes)
    /// `URLCache` keeps no answer larger than a twentieth of its size.
    private static let diskCapacity: Int = coverLimit * 21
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
            memoryCapacity: 0, diskCapacity: DiscoverPictureLoader.diskCapacity,
            directory: URL.cachesDirectory.appending(path: "DiscoverPictures", directoryHint: .isDirectory))
        let receiver: DiscoverPictureReceiver = DiscoverPictureReceiver()
        self.receiver = receiver
        self.session = URLSession(configuration: configuration, delegate: receiver, delegateQueue: nil)
        let version: String = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "0"
        self.userAgent = ProviderQueue.userAgent(version: version)
    }

    func data(url: URL, limit: Int) async -> DiscoverPictureAnswer<Data> {
        guard !isResting, await acquire() else { return .later }
        defer { release() }
        guard !isResting, !Task.isCancelled else { return .later }
        // The site gives a picture five minutes; a record's cover does not change.
        var request: URLRequest = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let answer: DiscoverDownload = await receiver.run(session.dataTask(with: request), limit: limit)
        if answer.status == 429 || answer.status == 503 {
            restUntil = ContinuousClock.now.advanced(by: DiscoverPictureLoader.rest)
        }
        if let data: Data = answer.data { return .found(data) }
        return DiscoverPictureLoader.isWorthAnotherTry(status: answer.status, isTooBig: answer.isTooBig)
            ? .later : .nothing
    }

    /// No answer, a busy site (429, 5xx), or an answer 200 that broke off.
    static func isWorthAnotherTry(status: Int?, isTooBig: Bool) -> Bool {
        guard !isTooBig else { return false }
        guard let status: Int = status else { return true }
        return status == 200 || status == 429 || status >= 500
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
    /// The cover file, for the page (300 points at 3x), the disc's label and the lock screen.
    static let coverPixels: Int = 900

    private static func key(_ id: String, _ coverFile: String?, _ pixels: Int) -> String {
        return "\(id)|\(coverFile ?? "")|\(pixels)"
    }

    /// The picture, asked again (`Connectivity.delays`, once each) while the view that wants it is there.
    @MainActor
    static func image(id: String, coverFile: String?, pixels: Int) async -> UIImage? {
        guard case .found(let image) = await fetch(id: id, coverFile: coverFile, pixels: pixels) else { return nil }
        return image
    }

    /// The same, telling "there is none" from "not now".
    @MainActor
    static func fetch(id: String, coverFile: String?, pixels: Int) async -> DiscoverPictureAnswer<UIImage> {
        for attempt: Int in 0...Connectivity.delays.count {
            switch await answer(id: id, coverFile: coverFile, pixels: pixels) {
            case .found(let image): return .found(image)
            // Offline or switched off, nothing was asked.
            case .nothing: return DiscoverEnvironment.app.availability() == .ready ? .nothing : .later
            case .later:
                guard attempt < Connectivity.delays.count,
                    await Connectivity.shared.waitToRetry(attempt: attempt) else { return .later }
            }
        }
        return .later
    }

    @MainActor
    private static func answer(id: String, coverFile: String?, pixels: Int) async -> DiscoverPictureAnswer<UIImage> {
        let name: String = key(id, coverFile, pixels)
        if let hit: UIImage = DiscoverPictureCache.shared.image(name) { return .found(hit) }
        let image: UIImage?
        if let fixture: PressingFixture = DiscoverDemo.fixture(id: id) {
            image = await Task.detached(priority: .utility) { () -> UIImage? in
                return DemoCover.cgImage(fixture, pixels: pixels).map { (cg: CGImage) -> UIImage in UIImage(cgImage: cg) }
            }.value
        } else {
            // The demo never opens a connection.
            // Switched off or offline: the view asks again when that changes.
            guard DiscoverDemo.mode == nil, DiscoverEnvironment.app.availability() == .ready else { return .nothing }
            let url: URL? = coverFile.map { (file: String) -> URL? in DiscoverProvider.fileURL(id: id, fileName: file) }
                ?? DiscoverProvider.thumbnailURL(id: id)
            let limit: Int = coverFile == nil ? DiscoverPictureLoader.thumbnailLimit : DiscoverPictureLoader.coverLimit
            guard let url: URL = url else { return .nothing }
            let data: Data
            switch await DiscoverPictureLoader.shared.data(url: url, limit: limit) {
            case .found(let bytes): data = bytes
            case .nothing: return .nothing
            case .later: return .later
            }
            image = await Task.detached(priority: .utility) { () -> UIImage? in
                return DiscoverPictures.decode(data, pixels: pixels)
            }.value
        }
        guard let image: UIImage = image else { return .nothing }
        DiscoverPictureCache.shared.store(image, key: name)
        return .found(image)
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

/// The picture of a record in its hand-cut square: the thumbnail first, then the cover when `coverFile` is
/// known; a blank vinyl without one. Decorative (the text next to it names the record), so hidden from VoiceOver.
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

    /// The site's thumbnail and the cover file are cut alike: the square does not move when the second one arrives.
    private var cut: HandCut {
        return HandCut.cover(key: id, points: points)
    }

    private func cutName(_ file: String?) -> String {
        return cut.cacheName("discover|\(id)|\(file ?? "")")
    }

    /// The picture in its frame, cut off the main actor and kept as every cover is.
    private func framed(_ image: UIImage, file: String?) async -> UIImage? {
        let name: String = cutName(file)
        let side: Int = pixels
        if let hit: UIImage = CoverCache.shared.image(file: name, pixels: side) { return hit }
        let cut: HandCut = self.cut
        let made: UIImage? = await Task.detached(priority: .utility) { () -> UIImage? in
            guard let picture: CGImage = image.cgImage else { return nil }
            return cut.image(picture, pixels: side).map { (result: CGImage) -> UIImage in UIImage(cgImage: result) }
        }.value
        if let made: UIImage = made { CoverCache.shared.store(made, file: name, pixels: side) }
        return made
    }

    private struct LoadKey: Hashable {
        let id: String
        let coverFile: String?
        let pixels: Int
        let isReady: Bool
    }

    var body: some View {
        let shown: UIImage? = cover ?? thumbnail ?? CoverCache.shared.image(file: cutName(nil), pixels: pixels)
        square
            .overlay {
                if let shown: UIImage = shown {
                    Image(uiImage: shown)
                        .resizable()
                } else {
                    BlankVinyl(palette: nil, cutTo: HandSquare(key: id, points: points))
                }
            }
            .accessibilityHidden(true)
            .task(id: LoadKey(id: id, coverFile: nil, pixels: 0, isReady: access.availability == .ready)) {
                let small: UIImage? = await DiscoverPictures.image(
                    id: id, coverFile: nil, pixels: DiscoverPictures.thumbnailPixels)
                if Task.isCancelled { return }
                if let small: UIImage = small {
                    onThumbnail(small)
                    let shown: UIImage? = await framed(small, file: nil)
                    if !Task.isCancelled { thumbnail = shown }
                }
            }
            // On its own: a thumbnail that is asked again must not hold the cover back.
            .task(id: LoadKey(id: id, coverFile: coverFile, pixels: pixels, isReady: access.availability == .ready)) {
                guard let file: String = coverFile else { return }
                let large: UIImage? = await DiscoverPictures.image(id: id, coverFile: file, pixels: pixels)
                guard !Task.isCancelled, let found: UIImage = large else { return }
                let shown: UIImage? = await framed(found, file: file)
                if !Task.isCancelled { cover = shown }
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
