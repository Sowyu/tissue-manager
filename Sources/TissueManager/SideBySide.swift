import AppKit

/// Glides System Settings and the tour into place next to each other, Settings on the left. Settings can only be moved
/// once Accessibility is allowed; before that, the tour comes to it.
@MainActor
final class SideBySide: NSObject {
    private nonisolated static let gap: CGFloat = 16, margin: CGFloat = 10
    private weak var tour: NSWindow?
    private var link: CADisplayLink?
    private var search: Timer?
    private var began: CFTimeInterval = 0
    private var ours: (from: CGPoint, to: CGPoint) = (.zero, .zero)
    private var theirs: (window: AXUIElement, from: CGPoint, to: CGPoint)?

    init(_ tour: NSWindow) { self.tour = tour }

    /// Opens a page of Privacy & Security, and moves the windows as soon as it is on screen.
    func open(_ list: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?\(list)")!)
        search?.invalidate()
        var tries = 0
        search = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                tries += 1
                if self?.arrange() == true || tries > 60 { timer.invalidate() }
            }
        }
    }

    /// False if System Settings has no window yet.
    @discardableResult
    func arrange() -> Bool {
        guard let tour, let (pid, settings) = SideBySide.settingsWindow(), let screen = tour.screen ?? NSScreen.main, let top = NSScreen.screens.first?.frame.maxY else { return false }
        func flip(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: top - r.maxY, width: r.width, height: r.height) }
        let window = AXIsProcessTrusted() ? AXUIElementCreateApplication(pid).element(kAXFocusedWindowAttribute) ?? AXUIElementCreateApplication(pid).element(kAXMainWindowAttribute) : nil
        let places = SideBySide.places(settings: settings, movable: window != nil, tour: tour.frame.size, room: flip(screen.visibleFrame))
        ours = (flip(tour.frame).origin, places.tour)
        theirs = window.map { ($0, settings.origin, places.settings) }
        tour.orderFrontRegardless()
        began = CACurrentMediaTime()
        link?.invalidate()
        link = tour.contentView?.displayLink(target: self, selector: #selector(step(_:)))
        link?.add(to: .main, forMode: .common)
        return true
    }

    @objc private func step(_ link: CADisplayLink) {
        guard let tour else { return link.invalidate() }
        // The same bounceless curve as the windows themselves, slowed down enough to enjoy.
        let t = (link.targetTimestamp - began) * 9, progress = t > 9 ? 1 : 1 - (1 + t) * exp(-t)
        func between(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: mix(a.x, b.x, progress).rounded(), y: mix(a.y, b.y, progress).rounded()) }
        let spot = between(ours.from, ours.to), top = NSScreen.screens.first?.frame.maxY ?? 0
        tour.setFrameOrigin(CGPoint(x: spot.x, y: top - spot.y - tour.frame.height))
        if let theirs { theirs.window.set(between(theirs.from, theirs.to)) }
        guard progress == 1 else { return }
        link.invalidate()
        self.link = nil
    }

    private static func settingsWindow() -> (pid_t, CGRect)? {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.systempreferences").first else { return nil }
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        for window in list where window[kCGWindowOwnerPID as String] as? pid_t == app.processIdentifier && window[kCGWindowLayer as String] as? Int == 0 {
            if let bounds = window[kCGWindowBounds as String] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: bounds), frame.width > 400 { return (app.processIdentifier, frame) }
        }
        return nil
    }

    /// Top-left origin. On a screen too narrow for both, they overlap as little as they can.
    nonisolated static func places(settings: CGRect, movable: Bool, tour: CGSize, room: CGRect) -> (settings: CGPoint, tour: CGPoint) {
        let last = room.maxX - margin - tour.width, first = room.minX + margin
        if movable {
            let x = max(first, room.midX - (settings.width + gap + tour.width) / 2)
            return (CGPoint(x: x, y: max(room.minY + margin, room.midY - settings.height / 2)),
                    CGPoint(x: min(x + settings.width + gap, last), y: room.midY - tour.height / 2))
        }
        let right = settings.maxX + gap, left = settings.minX - gap - tour.width
        let x = right <= last ? right : left >= first ? left : room.maxX - settings.maxX >= settings.minX - room.minX ? last : first
        let y = min(max(settings.midY - tour.height / 2, room.minY + margin), room.maxY - margin - tour.height)
        return (settings.origin, CGPoint(x: x, y: y))
    }
}
