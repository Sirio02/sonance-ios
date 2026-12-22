/// The square cut out of a picture the user frames by dragging and pinching (an artist's photo, ADR 0045 #7). The frame
/// is the unit: a position of 0.5 is half a frame. The picture always covers the whole frame.
public struct PhotoCrop: Sendable, Equatable {
    public static let maximumZoom: Double = 5

    /// Pixels.
    public let width: Double
    public let height: Double

    /// The part to keep, in pixels of the picture.
    public struct Square: Sendable, Equatable {
        public let x: Double
        public let y: Double
        public let side: Double

        public init(x: Double, y: Double, side: Double) {
            self.x = x
            self.y = y
            self.side = side
        }
    }

    /// Nil for a picture without an area.
    public init?(width: Double, height: Double) {
        guard width.isFinite, height.isFinite, width >= 1, height >= 1 else { return nil }
        self.width = width
        self.height = height
    }

    private var shortest: Double { return min(width, height) }
    /// The picture's size in frames, at zoom 1: the short side fills the frame.
    public var fittedWidth: Double { return width / shortest }
    public var fittedHeight: Double { return height / shortest }

    public func clamped(zoom: Double) -> Double {
        guard zoom.isFinite else { return 1 }
        return min(max(zoom, 1), PhotoCrop.maximumZoom)
    }

    /// How far the picture's centre may be from the frame's without leaving a gap.
    public func clamped(x: Double, y: Double, zoom: Double) -> (x: Double, y: Double) {
        let scale: Double = clamped(zoom: zoom)
        let maximumX: Double = (fittedWidth * scale - 1) / 2
        let maximumY: Double = (fittedHeight * scale - 1) / 2
        return (
            x: x.isFinite ? min(max(x, -maximumX), maximumX) : 0,
            y: y.isFinite ? min(max(y, -maximumY), maximumY) : 0
        )
    }

    /// The place that keeps the same point of the picture in the middle of the frame while the zoom changes.
    public func place(x: Double, y: Double, zoomingFrom old: Double, to new: Double) -> (x: Double, y: Double) {
        let growth: Double = clamped(zoom: new) / clamped(zoom: old)
        return clamped(x: x * growth, y: y * growth, zoom: new)
    }

    public func square(x: Double, y: Double, zoom: Double) -> Square {
        let scale: Double = clamped(zoom: zoom)
        let place: (x: Double, y: Double) = clamped(x: x, y: y, zoom: scale)
        let side: Double = shortest / scale
        let left: Double = width / 2 - place.x * side - side / 2
        let top: Double = height / 2 - place.y * side - side / 2
        return Square(x: min(max(left, 0), width - side), y: min(max(top, 0), height - side), side: side)
    }
}
