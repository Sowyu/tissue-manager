import AppKit

/// Turns off Core Animation's own implicit animations: every value here is already driven by a spring.
func withoutAnimation(_ body: () -> Void) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    body()
    CATransaction.commit()
}

/// The ring around a window: the focus gradient, or one plain colour. The live border and the pictures share it, so
/// the two line up to the pixel.
final class Ring: CAGradientLayer {
    static var outset: CGFloat { Config.borderWidth - Config.borderOverlap }

    private let outline = CALayer()
    private var showsGradient = false

    /// `topDown` says which way y runs where the ring lives, so the gradient always starts at the top left.
    init(topDown: Bool) {
        super.init()
        startPoint = CGPoint(x: 0, y: topDown ? 0 : 1)
        endPoint = CGPoint(x: 1, y: topDown ? 1 : 0)
        outline.borderColor = .black
        for layer in [self, outline] { layer.cornerCurve = .continuous }
    }
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError() }

    /// Hugs a window of this size, sitting at the origin. Concentric with its corners; a square window gets a square ring.
    func fit(_ size: CGSize, corner: CGFloat, width: CGFloat = Config.borderWidth) {
        let outset = width - Config.borderOverlap
        frame = CGRect(origin: .zero, size: size).insetBy(dx: -outset, dy: -outset)
        outline.frame = bounds
        for layer in [self, outline] {
            layer.borderWidth = width
            layer.cornerRadius = corner == 0 ? 0 : corner + outset
        }
    }

    /// Picks up a change of gradient colours.
    func refresh() {
        if showsGradient { colors = Config.borderGradient }
    }

    /// Only the gradient needs a mask, which costs the GPU an extra pass; plain rings are an ordinary layer border.
    func paint(_ color: CGColor?) {
        borderColor = color ?? .clear
        guard showsGradient != (color == nil) else { return }
        showsGradient = color == nil
        colors = showsGradient ? Config.borderGradient : nil
        mask = showsGradient ? outline : nil
    }
}

/// One window's picture on the stage, with its ring. They share a layer, so they can't drift apart.
final class Card {
    let id: WindowID
    let layer = CALayer()
    /// The window's outline. The picture inside keeps its own size, so while a window is being resized its edge moves
    /// over the content instead of stretching it.
    private let pane = CALayer()
    private let image = CALayer()
    private var pictureSize = CGSize.zero
    private let ring = Ring(topDown: true)
    private let radius: CGFloat

    /// A window's place in its strip, at full size and in the overview.
    struct Spot: Equatable {
        var rest, overview: CGRect
        func mixed(with other: Spot, _ t: Double) -> Spot {
            t >= 1 ? other : Spot(rest: rest.mixed(with: other.rest, t), overview: overview.mixed(with: other.overview, t))
        }
    }

    /// Where the current rearrangement started and where it ends.
    var from: Spot
    var to: Spot
    private(set) var spot: Spot
    enum Picture { case none, small, full }
    private(set) var picture = Picture.none
    private(set) var frame = CGRect.zero
    private var ringWidth: CGFloat = 0

    init(id: WindowID, spot: Spot) {
        self.id = id
        (from, to, self.spot) = (spot, spot, spot)
        radius = SkyLight.cornerRadius(id) ?? 0
        layer.anchorPoint = .zero
        layer.shadowOpacity = 0.35
        layer.shadowRadius = 14
        layer.shadowOffset = CGSize(width: 0, height: 6)
        pane.anchorPoint = .zero
        pane.cornerRadius = radius
        pane.masksToBounds = true
        // Shown only until the first picture arrives.
        pane.backgroundColor = CGColor(gray: 0.12, alpha: 1)
        image.anchorPoint = .zero
        image.minificationFilter = .trilinear
        ring.opacity = 0
        pane.addSublayer(image)
        layer.addSublayer(pane)
        layer.addSublayer(ring)
    }

    func show(_ new: Snapshot, full: Bool) {
        guard full || picture != .full else { return }
        picture = full ? .full : .small
        image.contents = new.image
        pictureSize = new.size
        // Fills whatever the picture doesn't reach yet while the window grows.
        pane.backgroundColor = new.edge
        fitPicture()
    }

    /// Life-size, times however much the overview shrinks this window within its row.
    private func fitPicture() {
        let shrink = spot.rest.width > 0 ? frame.width / spot.rest.width : 1
        image.bounds.size = CGSize(width: pictureSize.width * shrink, height: pictureSize.height * shrink)
    }

    /// `progress` runs 0...1 through a rearrangement, `zoom` 0...1 into the overview.
    func place(progress: Double, zoom: Double) {
        spot = from.mixed(with: to, progress)
        let f = zoom <= 0 ? spot.rest : zoom >= 1 ? spot.overview : spot.rest.mixed(with: spot.overview, zoom)
        guard f != frame else { return }
        if f.size != frame.size {
            pane.bounds.size = f.size
            layer.bounds.size = f.size
            layer.shadowPath = CGPath(roundedRect: CGRect(origin: .zero, size: f.size), cornerWidth: radius, cornerHeight: radius, transform: nil)
            ringWidth = 0
        }
        let resized = f.size != frame.size
        frame = f
        layer.position = f.origin
        if resized { fitPicture() }
    }

    /// No colour means the focus gradient. `scale` is how far the whole row is shrunk: the ring thickens to match, so it
    /// always looks the same width.
    func outline(_ color: CGColor?, opacity: Double, scale: CGFloat) {
        ring.opacity = Float(opacity)
        guard opacity > 0 else { return }
        ring.paint(color)
        let width = Config.borderWidth / scale
        guard abs(width - ringWidth) > 0.01 else { return }
        ringWidth = width
        ring.fit(frame.size, corner: radius, width: width)
    }
}

extension CGRect {
    func mixed(with other: CGRect, _ t: Double) -> CGRect {
        CGRect(x: mix(minX, other.minX, t), y: mix(minY, other.minY, t), width: mix(width, other.width, t), height: mix(height, other.height, t))
    }
}

func mix(_ a: CGFloat, _ b: CGFloat, _ t: Double) -> CGFloat { a + (b - a) * t }
