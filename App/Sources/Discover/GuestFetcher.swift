import Foundation
import SonanceCore
import SonanceServices

/// How the download of a track ended.
enum GuestFetchResult: Sendable, Equatable {
    /// The file is in its place, and the player can open it.
    case done
    /// Missing, too big or not music: not asked again.
    case gone
    /// No network or a busy site. `after`: the seconds the site asks to wait.
    case later(after: Double?)
}

/// Downloads one file. A protocol so that the tests and the demo answer without a network.
protocol GuestFetcher: Sendable {
    /// `progress`: bytes received, bytes expected when the site says them; from any thread.
    func fetch(
        _ url: URL, to destination: URL, limit: Int64,
        progress: @escaping @Sendable (_ received: Int64, _ expected: Int64?) -> Void
    ) async -> GuestFetchResult
}

/// A download session of its own: no cookies, no cache (the file is the cache), no credentials. The system writes the
/// bytes on disk while they arrive. `@unchecked Sendable`: `pending` and `cancelledEarly` are only touched under `lock`.
final class GuestSessionFetcher: NSObject, GuestFetcher, URLSessionDownloadDelegate, @unchecked Sendable {
    private struct Pending {
        let destination: URL
        let limit: Int64
        let progress: @Sendable (Int64, Int64?) -> Void
        let continuation: CheckedContinuation<GuestFetchResult, Never>
        var isTooBig: Bool = false
        var isMoved: Bool = false
    }

    private let lock: NSLock = NSLock()
    private var pending: [Int: Pending] = [:]
    /// Tasks cancelled before `register`: the session's answer would find nobody, and the caller would wait for ever.
    private var cancelledEarly: Set<Int> = []
    private var session: URLSession = URLSession.shared
    private let userAgent: String

    override init() {
        let version: String = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "0"
        userAgent = ProviderQueue.userAgent(version: version)
        super.init()
        let configuration: URLSessionConfiguration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 60
        // The whole of a long track (80 MB) from a slow site; a minute without a byte ends it before.
        configuration.timeoutIntervalForResource = 2_400
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }

    func fetch(
        _ url: URL, to destination: URL, limit: Int64,
        progress: @escaping @Sendable (_ received: Int64, _ expected: Int64?) -> Void
    ) async -> GuestFetchResult {
        var request: URLRequest = URLRequest(url: url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let task: URLSessionDownloadTask = session.downloadTask(with: request)
        let result: GuestFetchResult = await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<GuestFetchResult, Never>) in
                let entry: Pending = Pending(
                    destination: destination, limit: limit, progress: progress, continuation: continuation)
                if register(task, entry) {
                    task.resume()
                } else {
                    continuation.resume(returning: .later(after: nil))
                }
            }
        } onCancel: {
            cancel(task)
        }
        guard result == .done else { return result }
        if await GuestSessionFetcher.isPlayable(destination) { return .done }
        try? FileManager.default.removeItem(at: destination)
        return .gone
    }

    @concurrent
    private static func isPlayable(_ url: URL) async -> Bool {
        return GuestFiles.isPlayable(url)
    }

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

    private static func status(_ task: URLSessionTask) -> Int? {
        return (task.response as? HTTPURLResponse)?.statusCode
    }

    func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
    ) {
        guard GuestSessionFetcher.status(downloadTask) == 200 else { return }
        let expected: Int64? = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : nil
        lock.lock()
        let entry: Pending? = pending[downloadTask.taskIdentifier]
        let isTooBig: Bool = entry.map { (entry: Pending) -> Bool in
            max(totalBytesWritten, expected ?? 0) > entry.limit
        } ?? false
        if isTooBig { pending[downloadTask.taskIdentifier]?.isTooBig = true }
        lock.unlock()
        if isTooBig {
            downloadTask.cancel()
        } else {
            entry?.progress(totalBytesWritten, expected)
        }
    }

    /// The system deletes `location` when this returns.
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard GuestSessionFetcher.status(downloadTask) == 200 else { return }
        lock.lock()
        let entry: Pending? = pending[downloadTask.taskIdentifier]
        lock.unlock()
        guard let entry: Pending = entry, !entry.isTooBig else { return }
        let manager: FileManager = FileManager.default
        do {
            try manager.createDirectory(
                at: entry.destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? manager.removeItem(at: entry.destination)
            try manager.moveItem(at: location, to: entry.destination)
        } catch {
            DiagLog.log("discover: track not stored (\((error as NSError).code))")
            return
        }
        lock.lock()
        pending[downloadTask.taskIdentifier]?.isMoved = true
        lock.unlock()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        lock.lock()
        let entry: Pending? = pending.removeValue(forKey: task.taskIdentifier)
        lock.unlock()
        guard let entry: Pending = entry else { return }
        let retryAfter: String? = (task.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Retry-After")
        entry.continuation.resume(returning: GuestSessionFetcher.result(
            status: GuestSessionFetcher.status(task), isTooBig: entry.isTooBig, isMoved: entry.isMoved,
            retryAfter: retryAfter))
    }

    /// A 4xx says the file is not for us; no answer, 429, 5xx or an answer cut short are worth another try.
    static func result(status: Int?, isTooBig: Bool, isMoved: Bool, retryAfter: String?) -> GuestFetchResult {
        if isTooBig { return .gone }
        if isMoved { return .done }
        if let status: Int = status, (400..<500).contains(status), status != 408, status != 429 { return .gone }
        let seconds: Double? = retryAfter.flatMap { (text: String) -> Double? in Double(text) }
        if let seconds: Double = seconds, seconds.isFinite, seconds > 0 { return .later(after: min(seconds, 600)) }
        return .later(after: status == 429 || status == 503 ? 60 : nil)
    }
}
