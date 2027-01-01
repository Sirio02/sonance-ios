import QuartzCore
import SonanceCore
import SwiftUI
import UIKit

/// The disc's layers, shared by every disc surface (scratch view, mini-vinyl, flying disc): the
/// pressing texture, rotated by the GPU, and a conic highlight that does not rotate with the disc
/// (SPEC 7.2). The highlight sits in a host clipped to the disc; the tilt sheen (I-08) moves it with
/// one transform (`setSheen`), never a redraw. Nothing is redrawn per frame; every change runs with
/// implicit animations off.
@MainActor
final class DiscLayers {
    /// The texture; rotated with `setAngle`.
    let disc = CALayer()
    /// Clips the highlight to the disc.
    private let highlightHost = CALayer()
    /// Reflection over the disc; larger than the disc, so a shifted highlight never shows its edge.
    let highlight = CAGradientLayer()
    private let highlightMask = CAShapeLayer()
    /// The circle on «now» over a disc with the groove of its track (I-01, ADR 0061 #9): a thin line as a hand draws it, not
    /// quite round and not closed. Its path changes only when it moves. It does not rotate.
    private let nowLine = CAShapeLayer()
    /// Its distance from the centre, disc radii; nil = hidden.
    private var nowRadius: Double?
    private var sheen = SheenPose.rest
    private var radius: CGFloat = 0
    /// The record drawn: colour of the circle, strength of the highlight.
    private var record: RecordPress = HousePress.press(cover: nil)
    private static let nowWidth: CGFloat = 0.7
    /// Highlight side, in disc diameters.
    private static let highlightScale: CGFloat = 1.4

    init() {
        disc.contentsGravity = .resizeAspect
        disc.minificationFilter = .trilinear
        disc.magnificationFilter = .linear

        highlight.type = .conic
        highlight.startPoint = CGPoint(x: 0.5, y: 0.5)
        highlight.endPoint = CGPoint(x: 0.5, y: 0)
        highlight.locations = [0, 0.09, 0.2, 0.5, 0.6, 0.71, 1]
        nowLine.fillColor = nil
        nowLine.lineWidth = Self.nowWidth
        nowLine.lineCap = .round
        nowLine.lineJoin = .round
        nowLine.strokeEnd = CGFloat(GrooveShape.nowLength)
        nowLine.isHidden = true
        applyRecord()
        highlightHost.mask = highlightMask
        highlightHost.addSublayer(highlight)
    }

    /// Adds the disc and, above it, the highlight to `host`.
    func install(in host: CALayer) {
        host.addSublayer(disc)
        host.addSublayer(nowLine)
        host.addSublayer(highlightHost)
    }

    /// Places the drawn disc (`diameter` points) around `center`. Only bounds and position change:
    /// the texture is scaled by the layer, never re-rendered.
    func layout(center: CGPoint, diameter: CGFloat) {
        let square = CGRect(x: center.x - diameter / 2, y: center.y - diameter / 2, width: diameter, height: diameter)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        disc.bounds = CGRect(x: 0, y: 0, width: diameter, height: diameter)
        disc.position = center
        highlightHost.frame = square
        highlightMask.frame = highlightHost.bounds
        highlightMask.path = UIBezierPath(ovalIn: highlightHost.bounds).cgPath
        let side = diameter * Self.highlightScale
        highlight.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        highlight.position = CGPoint(x: diameter / 2, y: diameter / 2)
        radius = diameter / 2
        nowLine.contentsScale = max(UITraitCollection.current.displayScale, 2)
        applySheen()
        applyNow(center: center)
        CATransaction.commit()
    }

    /// Moves the circle on «now» (`DiscModel.nowRadius`); skipped while it would move by less than a fifth of a point.
    func setNow(_ distance: Double?) {
        if let distance, let shown = nowRadius, abs(distance - shown) * Double(radius) < 0.2 { return }
        guard distance != nowRadius else { return }
        nowRadius = distance
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        applyNow(center: disc.position)
        CATransaction.commit()
    }

    private func applyNow(center: CGPoint) {
        nowLine.isHidden = nowRadius == nil
        guard let distance = nowRadius, radius > 0 else { return }
        nowLine.position = center  // no bounds: the path is around this point
        nowLine.path = CGPath.handOutline([GrooveShape.nowCircle(radius: distance * Double(radius))], scale: 1)
    }

    private func applyRecord() {
        nowLine.strokeColor = CGColor.token(record.isLight ? HousePress.nowOnLight : record.accent, alpha: 0.9)
        let strength: CGFloat = DiscArtwork.sheenStrength(isLight: record.isLight)
        let clear: CGColor = UIColor(white: 1, alpha: 0).cgColor
        let strong: CGColor = UIColor(white: 1, alpha: 0.11 * strength).cgColor
        let soft: CGColor = UIColor(white: 1, alpha: 0.07 * strength).cgColor
        highlight.colors = [clear, strong, clear, clear, soft, clear, clear]
    }

    /// Tilt sheen pose (I-08): rotation about the disc centre plus a shift in disc radii. One
    /// transform of the highlight layer; skipped when unchanged.
    func setSheen(_ pose: SheenPose) {
        guard pose != sheen else { return }
        sheen = pose
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        applySheen()
        CATransaction.commit()
    }

    private func applySheen() {
        let transform = CGAffineTransform(translationX: 0, y: CGFloat(sheen.shiftY) * radius)
            .rotated(by: CGFloat(sheen.rotation))
        highlight.setAffineTransform(transform)
    }

    /// Swaps the texture. `animated` (a track change, `DiscModel` decides: never the first image, a size-only
    /// re-render or with Reduce Motion): a `CATransition` fade of `DiscModel.fadeDuration` on the disc layer, a GPU
    /// cross-fade of the two textures with no per-frame redraw. Only `contents` changes: the rotation transform,
    /// set every frame, keeps turning the disc through the fade. A newer fade replaces a running one (same key). The circle
    /// and the highlight take the colours of `record` in the same fade.
    func setImage(_ image: CGImage, record: RecordPress, animated: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if animated && disc.contents != nil {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = DiscModel.fadeDuration
            fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            disc.add(fade, forKey: Self.fadeKey)
            if record != self.record {
                nowLine.add(fade, forKey: Self.fadeKey)
                highlight.add(fade, forKey: Self.fadeKey)
            }
        }
        disc.contents = image
        if record != self.record {
            self.record = record
            applyRecord()
        }
        CATransaction.commit()
    }

    private static let fadeKey = "disc.trackFade"

    /// Radians, clockwise.
    func setAngle(_ radians: Double) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        disc.setAffineTransform(CGAffineTransform(rotationAngle: CGFloat(radians)))
        CATransaction.commit()
    }
}

/// A disc that only shows: the mini-vinyl and the disc that flies between mini and player
/// (spike S0.3b). No touch handling (`isUserInteractionEnabled` is left to the caller). The disc
/// fills the view's square (no rim margin, unlike `ScratchTouchView`).
///
/// - Texture and angle come from `DiscModel`: the same `CGImage` and the same audio angle as the
///   player's scratch disc. Reduce Motion: no autonomous rotation, the disc rests at the angle
///   the scratch view last drew.
/// - Resizing changes only layer bounds; it never asks for a new texture. For a transition,
///   animate the view's `transform` / SwiftUI `scaleEffect` (the layers scale with the view and
///   no layout pass runs) rather than its bounds: a bounds change lays the layers out once, at
///   the final size.
/// - Own `CADisplayLink` while in a window and not hidden; `onFrame` receives each frame's
///   `timestamp` and `targetTimestamp` (per-surface frame counters).
final class DiscView: UIView {
    let model: DiscModel
    /// Called first in every display-link frame with `link.timestamp, link.targetTimestamp`.
    var onFrame: (@MainActor (Double, Double) -> Void)?
    /// Soft drop shadow drawn from an explicit `shadowPath` (no offscreen pass, no blur view).
    var showsShadow = false {
        didSet {
            if showsShadow != oldValue { updateShadow() }
        }
    }

    private let layers: DiscLayers
    private let shadowLayer = CALayer()
    private var displayLink: CADisplayLink?
    /// Drawn angle, radians, clockwise.
    private(set) var displayedAngle: Double
    /// Highlight pose drawn (eases from the player's pose to the source pose, rest when closed).
    private var sheen = SheenPose.rest
    private var lastSheenTime: Double = 0
    /// «Now» is read every few frames: it moves by less than a point a second.
    private var frames = 0

    init(model: DiscModel) {
        self.model = model
        layers = DiscLayers()
        displayedAngle = model.drawnAngle
        super.init(frame: .zero)
        backgroundColor = .clear
        isOpaque = false
        shadowLayer.shadowColor = UIColor.black.cgColor
        shadowLayer.shadowOpacity = 0
        shadowLayer.shadowRadius = 6
        shadowLayer.shadowOffset = CGSize(width: 0, height: 3)
        layer.addSublayer(shadowLayer)
        layers.install(in: layer)
        layers.setAngle(displayedAngle)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    // MARK: Layout

    override func layoutSubviews() {
        super.layoutSubviews()
        let diameter = min(bounds.width, bounds.height)
        guard diameter > 0 else { return }
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        layers.layout(center: center, diameter: diameter)
        let square = CGRect(x: center.x - diameter / 2, y: center.y - diameter / 2, width: diameter, height: diameter)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shadowLayer.frame = bounds
        shadowLayer.shadowPath = CGPath(ellipseIn: square, transform: nil)
        CATransaction.commit()
    }

    private func updateShadow() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shadowLayer.shadowOpacity = showsShadow ? 0.35 : 0
        CATransaction.commit()
    }

    // MARK: Display link

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            model.addTextureObserver(self) { [weak self] (image: CGImage, record: RecordPress, animated: Bool) in
                self?.layers.setImage(image, record: record, animated: animated)
            }
            startDisplayLink()
        } else {
            stopDisplayLink()
        }
    }

    /// Hidden = display link paused. Shown again: the angle is brought up to date at once, so the
    /// first visible frame is not the angle of the moment it was hidden.
    override var isHidden: Bool {
        didSet {
            displayLink?.isPaused = isHidden
            if oldValue && !isHidden {
                updateAngle(at: CACurrentMediaTime())
                layers.setNow(model.nowRadius())
                // Take over the player's highlight, then ease to the source pose (rest once the
                // player is closed: the mini-vinyl itself stays static, ADR 0024).
                sheen = model.drawnSheen
                lastSheenTime = 0
                layers.setSheen(sheen)
            }
        }
    }

    private func startDisplayLink() {
        guard displayLink == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(step(_:)))
        // 120 Hz is requested but "not verified" (ADR 0007): the test iPhone is 60 Hz.
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.isPaused = isHidden
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    /// Also breaks the retain cycle (the link retains its target).
    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    @objc private func step(_ link: CADisplayLink) {
        onFrame?(link.timestamp, link.targetTimestamp)
        updateAngle(at: link.targetTimestamp)
        let now = link.timestamp
        let step = lastSheenTime > 0 ? min(max(now - lastSheenTime, 0), 0.1) : 0
        lastSheenTime = now
        sheen = sheen.approaching(TiltSheenSource.shared.pose, dt: step)
        layers.setSheen(sheen)  // no-op once at rest
        if frames % DiscModel.nowEveryFrames == 0 { layers.setNow(model.nowRadius()) }
        frames += 1
    }

    /// The audio angle at the frame's target time; with Reduce Motion (or no playing source) the
    /// angle the scratch view last drew.
    private func updateAngle(at target: Double) {
        var angle = model.drawnAngle
        if !UIAccessibility.isReduceMotionEnabled, let audio = model.audioAngle(engine: model.engine, at: target) {
            angle = audio
        }
        angle = DiscModel.wrap(angle)
        guard angle != displayedAngle else { return }
        displayedAngle = angle
        layers.setAngle(angle)
    }
}
