import SonanceCore
import SwiftUI

/// The drawings of the seven covers on their 120 grid, built once and never changed: safe to read from any thread.
enum PlaylistEmblemPaths {
    struct Art: Sendable {
        let top: Color
        let bottom: Color
        let field: Color
        let line: Color
        let mark: Color
        let spot: Color
        let fieldPath: Path
        let linePath: Path
        let markPath: Path
        let spotPath: Path

        init(_ emblem: PlaylistEmblem) {
            top = Color(emblem.colors.top)
            bottom = Color(emblem.colors.bottom)
            field = Color(emblem.colors.field)
            line = Color(emblem.colors.line)
            mark = Color(emblem.colors.mark)
            spot = Color(emblem.colors.spot)
            fieldPath = Path(handOutline: PlaylistEmblem.backgroundOutline(emblem.fields), scale: 1)
            linePath = Path(handOutline: PlaylistEmblem.backgroundOutline(emblem.lines), scale: 1)
            markPath = Path(handOutline: PlaylistEmblem.outline(emblem.mark), scale: 1)
            spotPath = Path(handOutline: PlaylistEmblem.outline(emblem.spot), scale: 1)
        }
    }

    static let table: [AutoPlaylist: Art] = makeTable()

    /// Builds the table off the main actor, before the first cover is on screen.
    static func prepare() async {
        await Task.detached(priority: .userInitiated) {
            _ = PlaylistEmblemPaths.table.count
        }.value
    }

    private static func makeTable() -> [AutoPlaylist: Art] {
        var table: [AutoPlaylist: Art] = [:]
        for playlist: AutoPlaylist in AutoPlaylist.allCases {
            table[playlist] = Art(PlaylistEmblemLibrary.emblem(playlist))
        }
        return table
    }
}

/// The cover of an automatic playlist: its emblem on its own ground, whatever record plays. In a hand-cut
/// square as `CoverThumbnail`, and decorative like it: the title is beside it.
struct PlaylistEmblemCover: View {
    let playlist: AutoPlaylist
    let points: CGFloat
    /// As in `CoverThumbnail`: fills the width it is given.
    var flexible: Bool = false

    var body: some View {
        square
            .overlay {
                if let art: PlaylistEmblemPaths.Art = PlaylistEmblemPaths.table[playlist] {
                    let cut: HandSquare = HandSquare(key: playlist.rawValue, points: points)
                    Canvas { (context: inout GraphicsContext, size: CGSize) in
                        let whole: CGRect = CGRect(origin: .zero, size: size)
                        context.clip(to: cut.path(in: whole))
                        context.fill(
                            Path(whole),
                            with: .linearGradient(
                                Gradient(colors: [art.top, art.bottom]), startPoint: .zero,
                                endPoint: CGPoint(x: size.width, y: size.height)))
                        let scale: CGFloat = min(size.width, size.height) / CGFloat(PlaylistEmblemLibrary.grid)
                        let fit: CGAffineTransform = CGAffineTransform(scaleX: scale, y: scale)
                        context.fill(art.fieldPath.applying(fit), with: .color(art.field))
                        context.fill(art.linePath.applying(fit), with: .color(art.line))
                        context.fill(art.markPath.applying(fit), with: .color(art.mark))
                        context.fill(art.spotPath.applying(fit), with: .color(art.spot))
                    }
                }
            }
            .accessibilityHidden(true)
    }

    @ViewBuilder private var square: some View {
        if flexible {
            Color.clear.aspectRatio(1, contentMode: .fit)
        } else {
            Color.clear.frame(width: points, height: points)
        }
    }
}
