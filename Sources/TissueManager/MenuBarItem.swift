import AppKit

/// The menu bar icon and its menu.
@MainActor
final class MenuBarItem: NSObject {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private var actions: [() -> Void] = []
    private var updateEntry: NSMenuItem?

    var isVisible: Bool {
        get { item.isVisible }
        set { item.isVisible = newValue }
    }

    init(overview: @escaping () -> Void, terminal: @escaping () -> Void, settings: @escaping () -> Void, tour: @escaping () -> Void,
         update: @escaping () -> Void) {
        super.init()
        item.button?.image = MenuBarItem.icon
        item.button?.setAccessibilityLabel("Tissue Manager")
        let menu = NSMenu()
        add("Overview", "rectangle.grid.1x2", to: menu, overview)
        add("Terminal", "terminal", to: menu, terminal)
        menu.addItem(.separator())
        add("Settings…", "gearshape", key: ",", to: menu, settings)
        add("Show Tour", "hand.wave", to: menu, tour)
        updateEntry = add("Check for Updates…", "arrow.down.circle", to: menu, update)
        menu.addItem(.separator())
        add("Quit Tissue Manager", "power", key: "q", to: menu) { NSApp.terminate(nil) }
        item.menu = menu
    }

    func show(_ state: Updater.State) {
        switch state {
        case let .available(release): updateEntry?.title = "Update to \(release.version)…"
        case .installing: updateEntry?.title = "Updating…"
        default: updateEntry?.title = "Check for Updates…"
        }
    }

    @discardableResult
    private func add(_ title: String, _ symbol: String, key: String = "", to menu: NSMenu, _ action: @escaping () -> Void) -> NSMenuItem {
        let entry = NSMenuItem(title: title, action: #selector(run(_:)), keyEquivalent: key)
        entry.target = self
        entry.tag = actions.count
        entry.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        actions.append(action)
        menu.addItem(entry)
        return entry
    }

    @objc private func run(_ sender: NSMenuItem) { actions[sender.tag]() }

    /// The app icon's three sheets, in one colour so macOS can tint it.
    private static let icon: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            func sheet(_ rect: NSRect, _ radius: CGFloat, _ alpha: CGFloat) {
                NSColor.black.withAlphaComponent(alpha).setFill()
                NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            }
            sheet(NSRect(x: 1, y: 5, width: 4, height: 8), 1.4, 0.55)
            sheet(NSRect(x: 13, y: 5, width: 4, height: 8), 1.4, 0.55)
            sheet(NSRect(x: 6, y: 3, width: 6, height: 12), 1.8, 1)
            return true
        }
        image.isTemplate = true
        return image
    }()
}
