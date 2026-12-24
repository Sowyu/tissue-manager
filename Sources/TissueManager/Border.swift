import AppKit

/// The ring around the focused window. It follows the window server's own move events, so it stays glued on while
/// you drag, and it overlaps the window by half a point so nothing shows between them.
///
/// A window and its popovers and sheets are stacked as one, so nothing fits between them: just above the window is also
/// above its popovers. Where one crosses the ring, the ring is cut away and a second one behind the window shows round
/// the popover's edges. That one can't do the whole job, because the window's shadow falls on it.
final class Border {
    private let front = RingPanel()
    private lazy var back = RingPanel()
    private(set) var target: WindowID?
    /// What the target has open in front of it.
    private(set) var popovers: Set<WindowID> = [] {
        didSet { if popovers != oldValue { onPopovers() } }
    }
    var onPopovers: () -> Void = {}
    private var corner: CGFloat = 0
    private var isCut = false

    /// Moves the ring to a window, or takes it away.
    func show(on id: WindowID?) {
        guard let id else {
            target = nil
            popovers = []
            front.orderOut(nil)
            uncut()
            return
        }
        if id != target {
            target = id
            corner = SkyLight.cornerRadius(id) ?? 0
        }
        popovers = SkyLight.popovers(of: id)
        follow()
    }

    func refresh() {
        front.ring.refresh()
        if isCut { back.ring.refresh() }
        follow()
    }

    /// Looks again at what the target has open, after some window came or went.
    func findPopovers() {
        guard let target else { return }
        let found = SkyLight.popovers(of: target)
        guard found != popovers else { return }
        popovers = found
        follow()
    }

    /// Puts the ring where its window is now.
    func follow() {
        guard let target, let frame = SkyLight.bounds(target) else { return }
        let cuts = Border.cuts(for: popovers.compactMap(SkyLight.bounds), around: frame)
        front.fit(frame, corner: corner, hiding: cuts)
        front.order(.above, relativeTo: Int(target))
        guard !cuts.isEmpty else { return uncut() }
        isCut = true
        back.ring.refresh()
        back.fit(frame, corner: corner, showing: cuts)
        back.order(.below, relativeTo: Int(target))
    }

    /// The popovers that reach past the window's edge, where the ring is.
    static func cuts(for popovers: [CGRect], around window: CGRect) -> [CGRect] {
        let ring = window.insetBy(dx: -Ring.outset, dy: -Ring.outset)
        return popovers.filter { $0.intersects(ring) && !window.contains($0) }
    }

    private func uncut() {
        guard isCut else { return }
        isCut = false
        back.orderOut(nil)
    }
}

/// A see-through window holding one ring, or only part of it.
private final class RingPanel: NSPanel {
    let ring = Ring(topDown: false)
    private let holder = CALayer()

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        collectionBehavior = [.ignoresCycle, .fullScreenNone]
        ring.paint(nil)
        holder.addSublayer(ring)
        let view = NSView()
        view.wantsLayer = true
        view.layer?.addSublayer(holder)
        contentView = view
    }

    func fit(_ window: CGRect, corner: CGFloat, hiding cuts: [CGRect]) {
        fit(window, corner: corner, cuts: cuts) { CGPath(rect: $0, transform: nil).subtracting($1) }
    }

    func fit(_ window: CGRect, corner: CGFloat, showing cuts: [CGRect]) {
        fit(window, corner: corner, cuts: cuts) { $1 }
    }

    /// Everything arrives with y running down from the top of the main display, as the window server has it.
    private func fit(_ window: CGRect, corner: CGFloat, cuts: [CGRect], visible: (_ all: CGRect, _ cut: CGPath) -> CGPath) {
        guard let primary = NSScreen.screens.first else { return }
        let outer = window.insetBy(dx: -Ring.outset, dy: -Ring.outset)
        withoutAnimation {
            setFrame(CGRect(x: outer.minX, y: primary.frame.maxY - outer.maxY, width: outer.width, height: outer.height), display: true)
            ring.fit(window.size, corner: corner)
            ring.position = CGPoint(x: outer.width / 2, y: outer.height / 2)
            holder.frame = CGRect(origin: .zero, size: outer.size)
            guard !cuts.isEmpty else { holder.mask = nil; return }
            let cut = CGMutablePath()
            for popover in cuts {
                cut.addRect(CGRect(x: popover.minX - outer.minX, y: outer.maxY - popover.maxY, width: popover.width, height: popover.height))
            }
            let mask = holder.mask as? CAShapeLayer ?? CAShapeLayer()
            mask.path = visible(holder.bounds, cut)
            holder.mask = mask
        }
    }
}
