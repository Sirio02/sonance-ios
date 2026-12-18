import CoreGraphics
import MediaPlayer
import SonanceCore
import UIKit

/// The lock-screen image (slice 5.3a): the track's cover or, without a readable one, its disc drawn by code in the
/// pressing chosen in Impostazioni. Made off the main actor, kept for the current track only; a late image of an
/// older track is dropped.
@MainActor
final class NowPlayingArtwork {
    /// Side of the image, pixels.
    nonisolated static let pixels: Int = 600

    struct Request: Equatable, Sendable {
        let coverFile: String?
        let disc: DiscRenderRequest
    }

    typealias Renderer = @Sendable (Request) async -> UIImage?

    /// The image of the current track has arrived: send Now Playing again.
    var onReady: (() -> Void)?
    private var wanted: Request?
    private var ready: MPMediaItemArtwork?
    private let renderer: Renderer

    init(renderer: @escaping Renderer = NowPlayingArtwork.renderDetached) {
        self.renderer = renderer
    }

    nonisolated static let renderDetached: Renderer = { (request: Request) -> UIImage? in
        await Task.detached(priority: .userInitiated) { () -> UIImage? in NowPlayingArtwork.image(request) }.value
    }

    /// The image for `row`, or nil while it is being made (`onReady` follows).
    func artwork(for row: TrackRow) -> MPMediaItemArtwork? {
        let stored: String? = UserDefaults.standard.string(forKey: DiscModel.modeKey)
        let chosen: PressingMode? = stored.flatMap { (raw: String) -> PressingMode? in PressingMode(rawValue: raw) }
        let mode: PressingMode = chosen ?? PressingMode.default
        let disc: DiscRenderRequest = DiscModel.request(
            mode: mode, track: DiscTrack(row), side: String(localized: "Lato A · 33⅓"))
        return artwork(for: Request(coverFile: row.coverFile, disc: disc))
    }

    func artwork(for request: Request) -> MPMediaItemArtwork? {
        if request == wanted { return ready }
        // Another track of the same album, or a palette that arrived later: the old image stays until the new one.
        if request.coverFile == nil || request.coverFile != wanted?.coverFile { ready = nil }
        wanted = request
        let renderer: Renderer = self.renderer
        Task { [weak self] in
            let image: UIImage? = await renderer(request)
            guard let self, self.wanted == request, let image else { return }
            self.ready = MPMediaItemArtwork(boundsSize: image.size) { @Sendable (_: CGSize) -> UIImage in image }
            self.onReady?()
        }
        return ready
    }

    /// Call off the main actor.
    nonisolated static func image(_ request: Request) -> UIImage? {
        if let file: String = request.coverFile, let cover: CGImage = CoverImage.cgImage(file: file, pixels: pixels) {
            return UIImage(cgImage: cover)
        }
        let rendered: RenderedArtwork = DiscArtwork.render(request.disc, skin: StandardDiscSkin(), pixels: pixels)
        guard let disc: CGImage = rendered.image, let space: CGColorSpace = CGColorSpace(name: CGColorSpace.sRGB),
            let context: CGContext = CGContext(
                data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        let bounds: CGRect = CGRect(x: 0, y: 0, width: pixels, height: pixels)
        context.setFillColor(CGColor(gray: 0.16, alpha: 1))  // lighter than a black disc, so its rim shows
        context.fill(bounds)
        context.draw(disc, in: bounds.insetBy(dx: 24, dy: 24))
        return context.makeImage().map { (image: CGImage) -> UIImage in UIImage(cgImage: image) }
    }
}
