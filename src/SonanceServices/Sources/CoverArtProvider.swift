import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// What the Cover Art Archive answered for one release group.
public enum CoverOutcome: Sendable, Equatable {
    /// The image bytes (JPEG or PNG as served; the caller decodes and stores it).
    case image(Data)
    /// The release group has no front cover.
    case notFound
    /// Rate limited, shedding or offline: try again later.
    case busy(Double?)
    /// Malformed ID, empty body or a non-retryable status.
    case failed
}

/// Front cover (500 px) of a MusicBrainz release group from the Cover Art Archive (ADR 0031 #4, ADR 0012
/// `ArtworkProvider` step 2). The image is for the local personal-use cache only (`docs/DATA_SOURCES.md`).
public struct CoverArtProvider: Sendable {
    public static let base: String = "https://coverartarchive.org/release-group/"

    private let queue: ProviderQueue

    public init(queue: ProviderQueue) {
        self.queue = queue
    }

    /// `.failed` without a request when `releaseGroupID` is not a UUID (the ID is the only thing in the URL).
    public func frontCover(releaseGroupID: String, priority: ProviderQueue.Priority) async -> CoverOutcome {
        guard let url: URL = CoverArtProvider.frontURL(releaseGroupID: releaseGroupID) else {
            return .failed
        }
        let request: HTTPRequest = HTTPRequest(url: url, headers: ["Accept": "image/*"])
        let result: QueueResult = await queue.perform(request, priority: priority)
        switch result {
        case .busy(let retryAfter):
            return .busy(retryAfter)
        case .failed:
            return .failed
        case .response(let response):
            if response.status == 404 {
                return .notFound
            }
            return response.body.isEmpty ? .failed : .image(response.body)
        }
    }

    /// `https://coverartarchive.org/release-group/<uuid>/front-500`, the UUID lowercased; nil for anything else.
    static func frontURL(releaseGroupID: String) -> URL? {
        let trimmed: String = releaseGroupID.trimmingCharacters(in: .whitespaces)
        guard trimmed.count == 36, let uuid: UUID = UUID(uuidString: trimmed) else {
            return nil
        }
        return URL(string: base + uuid.uuidString.lowercased() + "/front-500")
    }
}
