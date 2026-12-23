import AppKit

/// The ring around the focused window. It follows the window server's own move events, so it stays glued on while
/// you drag, and it overlaps the window by half a point so nothing shows between them.
final class Border {
    private let panel: NSPanel
    private let ring = Ring(topDown: false)
    private(set) var target: WindowID?
    private var corner: CGFloat = 0

    init() {
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.ignoresCycle, .fullScreenNone]
        ring.paint(nil)
        let view = NSView()
        view.wantsLayer = true
        view.layer?.addSublayer(ring)
        panel.contentView = view
    }

    /// Moves the ring to a window, or takes it away.
    func show(on id: WindowID?) {
        guard let id else {
            target = nil
            panel.orderOut(nil)
            return
        }
        if id != target {
            target = id
            corner = SkyLight.cornerRadius(id) ?? 0
            SkyLight.watch([id])
        }
        follow()
    }

    func refresh() {
        ring.refresh()
        follow()
    }

    /// Puts the ring where its window is now.
    func follow() {
        guard let target, let frame = SkyLight.bounds(target), let primary = NSScreen.screens.first else { return }
        let outer = frame.insetBy(dx: -Ring.outset, dy: -Ring.outset)
        withoutAnimation {
            panel.setFrame(CGRect(x: outer.minX, y: primary.frame.maxY - outer.maxY, width: outer.width, height: outer.height), display: true)
            ring.fit(frame.size, corner: corner)
            ring.position = CGPoint(x: outer.width / 2, y: outer.height / 2)
        }
        panel.order(.above, relativeTo: Int(target))
    }
}
