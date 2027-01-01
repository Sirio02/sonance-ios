import SonanceCore
import SwiftUI
import UIKit

/// The cover of a playlist of the user (ADR 0048 #7): the user's picture, else a collage of four album covers, else the
/// first cover, else the blank disc. Decorative, as `CoverThumbnail`. The automatic lists have `PlaylistEmblemCover`.
struct PlaylistCoverView: View {
    let coverFile: String?
    let collage: [String]
    let points: CGFloat
    /// As in `CoverThumbnail`: fills the width it is given.
    var flexible: Bool = false

    var body: some View {
        let shown: [String] = PlaylistCollage.shown(collage)
        if coverFile == nil && shown.count == 4 {
            CollageView(files: shown, points: points, flexible: flexible)
        } else {
            CoverThumbnail(file: coverFile ?? shown.first, points: points, flexible: flexible)
        }
    }
}

private struct CollageView: View {
    /// Four.
    let files: [String]
    let points: CGFloat
    let flexible: Bool
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let pixels: Int = max(Int((points / 2 * displayScale).rounded(.up)), 32)
        square
            .overlay {
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        CollageTile(file: files[0], pixels: pixels)
                        CollageTile(file: files[1], pixels: pixels)
                    }
                    HStack(spacing: 0) {
                        CollageTile(file: files[2], pixels: pixels)
                        CollageTile(file: files[3], pixels: pixels)
                    }
                }
            }
            // The rim of a single cover (`HandCut`): it keeps a dark quarter apart from the ink.
            .overlay {
                HandFrameLineShape(line: .rim, variant: HandFrames.variant(for: files.first), points: points)
                    .fill(Color(HandFrames.rimColor))
                    .blendMode(.lighten)
            }
            .clipShape(HandSquare(key: files.first, points: points))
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

/// A quarter of the collage. Not a `CoverThumbnail`: its own frame would leave gaps in the middle.
private struct CollageTile: View {
    let file: String
    let pixels: Int
    @Environment(\.theme) private var theme
    @State private var loaded: UIImage? = nil
    /// The file `loaded` was read from.
    @State private var loadedFile: String? = nil

    var body: some View {
        let shown: UIImage? = (loadedFile == file ? loaded : nil) ?? CoverCache.shared.image(file: file, pixels: pixels)
        theme.surface
            .overlay {
                if let shown: UIImage = shown {
                    Image(uiImage: shown)
                        .resizable()
                        .scaledToFill()
                }
            }
            .clipped()
            .task(id: file) {
                let image: UIImage? = await CoverLoader.thumbnail(file: file, pixels: pixels)
                if Task.isCancelled { return }
                loaded = image
                loadedFile = file
            }
    }
}
