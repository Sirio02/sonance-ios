import ImageIO
import Observation
import PhotosUI
import SonanceCore
import SonanceData
import SwiftUI
import UIKit

/// "Foto" in the artist page (ADR 0045 #7): a picture from the phone, no photo at all, or the automatic one again. The
/// system's picker runs outside the app: Sonance sees only the picture that is chosen and asks for no permission.
struct ArtistPhotoMenu: ViewModifier {
    let artistID: Int64
    let hasPhoto: Bool
    let choice: ArtistPhotoChoice?
    /// The automatic photo is wanted again: look for it now.
    let onAutomatic: () -> Void

    @State private var pick: PhotoPick = PhotoPick()
    /// "Togli la foto" or "Usa la foto automatica" could not be stored.
    @State private var failed: Bool = false

    func body(content: Content) -> some View {
        content
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { menu }
            }
            .modifier(PhotoPickFlow(pick: pick) { (image: UIImage, square: PhotoCrop.Square) in
                await ArtistCatalog.shared.choose(image, square: square, artistID: artistID)
            })
            .alert("Salvataggio non riuscito. Riprova.", isPresented: $failed) {
                Button("OK", role: .cancel) {}
            }
    }

    private var menu: some View {
        Menu {
            Button("Scegli dalle foto", menuGlyph: .picture) { pick.start() }
            if hasPhoto {
                Button("Togli la foto", menuGlyph: .remove) {
                    Task { failed = !(await ArtistCatalog.shared.setChoice(.hidden, artistID: artistID)) }
                }
            }
            if choice != nil {
                Button("Usa la foto automatica", menuGlyph: .restore) {
                    Task {
                        if await ArtistCatalog.shared.setChoice(nil, artistID: artistID) {
                            onAutomatic()
                        } else {
                            failed = true
                        }
                    }
                }
            }
        } label: {
            GlyphImages.bar(.picture)
        }
        .accessibilityLabel(Text("Foto dell'artista"))
        .accessibilityIdentifier("artist.photo.menu")
    }
}

/// A picture on its way from the phone: the system's picker, then the framing. Shared by the artist's photo and the
/// cover of a playlist.
@MainActor
@Observable
final class PhotoPick {
    struct Picked: Identifiable {
        let id: UUID = UUID()
        let image: UIImage
    }

    var picking: Bool = false
    var item: PhotosPickerItem? = nil
    var picked: Picked? = nil
    var unreadable: Bool = false

    func start() {
        // Demo library (UI tests): straight to the framing, with a picture drawn by code.
        if LibraryDemo.mode != nil {
            picked = DemoCover.cgImage(.vivid, pixels: 1_000).map { (image: CGImage) -> Picked in
                Picked(image: UIImage(cgImage: image))
            }
            return
        }
        picking = true
    }

    func open() async {
        guard let chosen: PhotosPickerItem = item else { return }
        let started: ContinuousClock.Instant = ContinuousClock.now
        let data: Data? = try? await chosen.loadTransferable(type: Data.self)
        var image: UIImage? = nil
        if let data: Data = data { image = await ArtistPhotoFile.decode(data) }
        // The picker is still going down: a second screen over it would be refused.
        try? await Task.sleep(until: started + .seconds(0.6), clock: .continuous)
        if Task.isCancelled { return }
        if let image: UIImage = image { picked = Picked(image: image) } else { unreadable = true }
        item = nil  // the same picture can be chosen again
    }
}

/// The screens of a `PhotoPick`. `onUse` is false when the framed picture could not be saved.
struct PhotoPickFlow: ViewModifier {
    @Bindable var pick: PhotoPick
    var shape: PhotoFrameShape = .round
    /// Start of the framing's accessibility identifiers.
    var identifier: String = "artist.photo"
    let onUse: @MainActor (UIImage, PhotoCrop.Square) async -> Bool

    func body(content: Content) -> some View {
        content
            .photosPicker(isPresented: $pick.picking, selection: $pick.item, matching: .images)
            .task(id: pick.item) { await pick.open() }
            .fullScreenCover(item: $pick.picked) { (picked: PhotoPick.Picked) in
                ArtistPhotoCropView(image: picked.image, shape: shape, identifier: identifier) {
                    (square: PhotoCrop.Square) in
                    await onUse(picked.image, square)
                }
            }
            .alert("Non riesco a leggere questa foto", isPresented: $pick.unreadable) {
                Button("OK", role: .cancel) {}
            }
    }
}

enum PhotoFrameShape {
    case round
    case square
}

/// Pixels of the user's picture, off the main actor.
enum ArtistPhotoFile {
    /// Upright, at most 2048 px on the longest side. Nil when it is not a picture.
    @concurrent
    static func decode(_ data: Data) async -> UIImage? {
        guard let source: CGImageSource = CGImageSourceCreateWithData(data as CFData, nil),
            let image: CGImage = ImageDownsampling.thumbnail(from: source, maxPixelSize: 2_048, cacheImmediately: true)
        else { return nil }
        return UIImage(cgImage: image)
    }

    /// Saves the framed square in `Covers/`.
    @concurrent
    static func write(
        _ image: UIImage, square: PhotoCrop.Square, fileName: String, layout: LibraryLayout
    ) async -> Bool {
        guard let jpeg: Data = ArtistPhotoFile.jpeg(image, square: square) else { return false }
        layout.prepareCoversDirectory()
        do {
            try jpeg.write(to: layout.coverURL(fileName: fileName), options: .atomic)
            return true
        } catch {
            return false
        }
    }

    /// The framed square as JPEG, at most 960 px, without the original's metadata (place and time of the shot).
    static func jpeg(_ image: UIImage, square: PhotoCrop.Square) -> Data? {
        let area: CGRect = CGRect(x: square.x, y: square.y, width: square.side, height: square.side)
        guard let cut: CGImage = image.cgImage?.cropping(to: area) else { return nil }
        let side: Int = min(960, max(cut.width, cut.height))
        guard let context: CGContext = CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        let whole: CGRect = CGRect(x: 0, y: 0, width: side, height: side)
        // JPEG has no transparency: a cut-out picture gets a white ground.
        context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        context.fill(whole)
        context.interpolationQuality = .high
        context.draw(cut, in: whole)
        return context.makeImage().flatMap { (result: CGImage) -> Data? in ImportCover.encode(result, quality: 0.88) }
    }
}

/// The picture under its frame (round for an artist, square for a playlist): drag and pinch, then "Usa".
struct ArtistPhotoCropView: View {
    let image: UIImage
    let shape: PhotoFrameShape
    let identifier: String
    /// False when the photo could not be saved.
    let onUse: (PhotoCrop.Square) async -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var zoom: Double = 1
    @State private var place: CGPoint = .zero
    /// What each running gesture has already moved: only its new part is added, so the two can start and end apart.
    @State private var dragged: (start: CGPoint, by: CGSize) = (.zero, .zero)
    @State private var pinched: (start: CGPoint, by: Double) = (.zero, 1)
    @State private var saving: Bool = false
    @State private var failed: Bool = false

    private var crop: PhotoCrop? {
        return PhotoCrop(width: Double(image.size.width * image.scale), height: Double(image.size.height * image.scale))
    }

    var body: some View {
        NavigationStack {
            GeometryReader { (proxy: GeometryProxy) in
                let side: CGFloat = max(min(proxy.size.width, proxy.size.height) - 32, 1)
                ZStack {
                    Color.black
                    if let crop: PhotoCrop = crop {
                        Image(uiImage: image)
                            .resizable()
                            .frame(
                                width: side * CGFloat(crop.fittedWidth * zoom),
                                height: side * CGFloat(crop.fittedHeight * zoom))
                            // The ground a cut-out picture is saved on.
                            .background(Color.white)
                            .offset(x: place.x * side, y: place.y * side)
                    }
                    FrameHole(side: side, shape: shape)
                        .fill(Color.black.opacity(0.65), style: FillStyle(eoFill: true))
                    border
                        .frame(width: side, height: side)
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
                .clipped()
                .contentShape(Rectangle())
                .gesture(drag(side: side).simultaneously(with: pinch))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("Inquadratura della foto"))
                .accessibilityValue(Text(verbatim: "\(Int((zoom * 100).rounded()))%"))
                .accessibilityAdjustableAction { (direction: AccessibilityAdjustmentDirection) in
                    magnify(to: direction == .increment ? zoom * 1.25 : zoom / 1.25)
                }
                .accessibilityIdentifier("\(identifier).crop")
            }
            .ignoresSafeArea(edges: .bottom)
            .overlay(alignment: .bottom) {
                Text(hint)
                    .font(.footnote)
                    .foregroundStyle(Color.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 24)
                    .allowsHitTesting(false)
            }
            .background(Color.black)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annulla") { dismiss() }
                        .accessibilityIdentifier("\(identifier).cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Usa") { use() }
                        .disabled(saving || crop == nil)
                        .accessibilityIdentifier("\(identifier).use")
                }
            }
        }
        .environment(\.colorScheme, .dark)
        .alert("Non sono riuscito a salvare la foto", isPresented: $failed) {
            Button("OK", role: .cancel) {}
        }
    }

    private var hint: LocalizedStringKey {
        switch shape {
        case .round: return "Trascina e pizzica per inquadrare il volto"
        case .square: return "Trascina e pizzica per inquadrare la foto"
        }
    }

    @ViewBuilder private var border: some View {
        switch shape {
        case .round: Circle().strokeBorder(Color.white.opacity(0.85), lineWidth: 1.5)
        case .square: Rectangle().strokeBorder(Color.white.opacity(0.85), lineWidth: 1.5)
        }
    }

    private func drag(side: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { (value: DragGesture.Value) in
                // Another start: a new gesture (a cancelled one never says that it ended).
                let before: CGSize = dragged.start == value.startLocation ? dragged.by : .zero
                dragged = (value.startLocation, value.translation)
                move(
                    to: CGPoint(
                        x: place.x + (value.translation.width - before.width) / side,
                        y: place.y + (value.translation.height - before.height) / side))
            }
            .onEnded { (_: DragGesture.Value) in dragged = (.zero, .zero) }
    }

    private var pinch: some Gesture {
        MagnifyGesture()
            .onChanged { (value: MagnifyGesture.Value) in
                let magnification: Double = max(Double(value.magnification), 0.01)
                let before: Double = pinched.start == value.startLocation ? pinched.by : 1
                pinched = (value.startLocation, magnification)
                magnify(to: zoom * magnification / before)
            }
            .onEnded { (_: MagnifyGesture.Value) in pinched = (.zero, 1) }
    }

    private func magnify(to wanted: Double) {
        guard let crop: PhotoCrop = crop else { return }
        let new: Double = crop.clamped(zoom: wanted)
        let kept: (x: Double, y: Double) = crop.place(x: Double(place.x), y: Double(place.y), zoomingFrom: zoom, to: new)
        zoom = new
        place = CGPoint(x: kept.x, y: kept.y)
    }

    private func move(to wanted: CGPoint) {
        guard let crop: PhotoCrop = crop else { return }
        let inside: (x: Double, y: Double) = crop.clamped(x: Double(wanted.x), y: Double(wanted.y), zoom: zoom)
        place = CGPoint(x: inside.x, y: inside.y)
    }

    private func use() {
        guard let crop: PhotoCrop = crop, !saving else { return }
        saving = true
        Task {
            let saved: Bool = await onUse(crop.square(x: Double(place.x), y: Double(place.y), zoom: zoom))
            saving = false
            if saved { dismiss() } else { failed = true }
        }
    }
}

/// Everything but the frame in the middle (even-odd fill).
private struct FrameHole: Shape {
    let side: CGFloat
    let shape: PhotoFrameShape

    func path(in rect: CGRect) -> Path {
        var path: Path = Path(rect)
        let hole: CGRect = CGRect(x: rect.midX - side / 2, y: rect.midY - side / 2, width: side, height: side)
        switch shape {
        case .round: path.addEllipse(in: hole)
        case .square: path.addRect(hole)
        }
        return path
    }
}
